# Chapter 17: MTLC — Multicore Execution (`More Threads Less Cores`)

The **MTLC** (`More Threads Less Cores`) subsystem in `steel/` provides deterministic 1:1 SMT user-space worker pools for bare-metal parallel compute across physical cores and hardware threads on Linux x86-64.

Architecture spans three modules:
* **[`steel/data/mtlc.sinc`](../steel/data/mtlc.sinc)**: Cache-line isolated pool header (`MTLC_HDR_WORDS = 48`), per-worker slot lenses (`MTLC_SLOT_WORDS = 32` / `256 B`), L1D-staggered stack geometry, `.safe v2` limits, and error codes.
* **[`steel/sys/mtlc_core.sinc`](../steel/sys/mtlc_core.sinc)**: OS-neutral dispatch (`mtlc_run!`), hybrid `PAUSE`/futex barrier (`mtlc_worker_wait!`), 2-tier L1D pair join (`mtlc_worker_done!`), and reduction (`mtlc_fold_pairs!`) using `mtlc_hal_*` hooks.
* **[`steel/sys/mtlc.sinc`](../steel/sys/mtlc.sinc)**: Linux `/sys/devices/system/cpu` SMT sibling discovery (`mtlc_discover_smt!`), bounded W^X `.safe v2` loader (`mtlc_load_worker!`), `sched_setaffinity` 1:1 pinning (`mtlc_pin!`), and pool lifecycle (`mtlc_create!`, `mtlc_destroy!`).

---

## 1. Core Architectural Choices

### 1.1 Fail-Fast Paired SMT Topology Discovery (`mtlc_discover_smt!`)
1. Saves the calling thread's original CPU mask in `MTLC_SAVED_MASK` before mutating process affinity.
2. Reads `/sys/devices/system/cpu/cpuN/topology/thread_siblings_list` for every CPU in the caller's mask and pairs hardware threads per physical core (`pair_cpus_out`, `phys_cores_out`).
3. Rejects non-SMT, unpaired, or asymmetric CPU masks up front with **`MTLC_ERR_NOT_SMT` (`-3`)**, guaranteeing zero oversubscription (`1:1` pinning).
4. Pins the host thread onto `Worker 0` during execution and restores `MTLC_SAVED_MASK` cleanly on `mtlc_destroy!`.

### 1.2 L1D-Staggered Worker Stacks & Cache-Isolated Slots
* Each worker receives a contiguous stack slice of **`MTLC_STACK_BYTES = 33,792` bytes** (`32 KiB + 1 KiB` stagger) so adjacent threads on shared L1D do not alias onto identical 4K congruence sets.
* Worker control slots occupy **`256` bytes (`MTLC_SLOT_WORDS = 32`)**, keeping epoch dispatch (`MTLC_EPOCH`, `MTLC_ARG0..4`), worker completion flags (`MTLC_SLOT_DONE`, `MTLC_SLOT_RES`), and `CLONE_CHILD_CLEARTID` (`MTLC_SLOT_CTID`) separated cleanly onto distinct 64-byte cache lines.

### 1.3 Bounded W^X `.safe v2` Worker Admission (`mtlc_load_worker!`)
Worker payloads compiled as standalone `.safe v2` modules must satisfy strict static certificate checks before `mmap` + `mprotect(..., PROT_READ | PROT_EXEC)`:
* **Header & size bounds:** Magic `0x53414645` (`MTLC_SAFE_MAGIC`), version `2` (`MTLC_SAFE_VERSION`), alignment `64` (`MTLC_SAFE_ALIGN`), and `0 < code_len <= 16 MiB` (`MTLC_MAX_CODE_BYTES`) with `0 <= main_off < code_len`.
* **Trinity worker capability contract (Word 4):**
  * `has_raw == 0` (no `~` unsafe escapes, `extern` calls, or raw syscalls inside pure compute worker tiles),
  * `fn_eff <= 2` (local memory writes only; syscalls/external effects rejected),
  * `param_cnt == 5` and valid write mask (`(w_mask & -2) == 0` — at most param 0 `out` is writable),
  * Handle capacities (`meta_out@[4..7]`): when param 0 is writable, it must be a disjoint handle (`is_handle == 1`) with non-zero word capacity divisible by `8` (`(cap & 7) == 0`).

### 1.4 Colocated Dispatch & 2-Tier Core-Leader Reduction
* **`mtlc_run!(hdr, out, in0, in1, shared, scalar, n_words)`** validates output alignment (`(out & 63) == 0`), minimum word count (`n_words >= w_cnt * cap`), and disjointness between writable `out` and readable `in0`/`in1`/`shared` (exiting with **`45`** on invalid spans).
* Spins **`MTLC_SPIN_ITERS = 256`** `PAUSE` iterations (`mtlc_worker_wait!`) before falling back to `futex` wait.
* Each worker runs **`mtlc_dispatch_tile!(hdr, tid)`**, slicing `out`, `in0`, and `in1` per `tid * cap`, while sibling thread 1 reports its `MTLC_SLOT_RES` to even core-leader thread 0 via shared 48 KiB L1D (`MTLC_SLOT_PAIR_SUM`).
* **`mtlc_fold_pairs!(hdr)`** reduces the `phys_cores` core-leader totals with half the cross-core bus traffic of a flat `w_cnt` tree.

---

## 2. Concurrency & Safety Contract (Unchecked Shared Memory)

* **`work_ctx` / `shared` Sharing:** SINC does not verify compile-time `Send`/`Sync` or cross-thread alias partitioning on arbitrary shared arguments (`MTLC_ARG3`). Callers must partition writable buffers disjointly by worker `tid` (or keep shared buffers read-only).
* **Single Address Space:** Workers execute inside one `CLONE_VM` address space under `PROT_READ | PROT_EXEC` (trusted W^X compute tiles, not isolated hardware sandboxes) and rely on x86-64 TSO publication ordering (`MTLC_SLOT_RES` / `MTLC_SLOT_PAIR_SUM` written before `MTLC_SLOT_DONE`).
* **Worker Compilation Pattern:** Worker `.sinc` files take the 5-argument tile signature `(out:N@, in0:N@, in1:N@, shared:M@, scalar)` and return a scalar reduction value, compiled via `./bin/sinc worker.sinc worker.safe` and loaded at runtime by `mtlc_create!(arena, "worker.safe")`.

