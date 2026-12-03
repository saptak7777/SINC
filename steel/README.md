# S.T.E.E.L. — SINC Typeless Ergonomic Extension Library

S.T.E.E.L. (**S**INC **T**ypeless **E**rgonomic **E**xtension **L**ibrary) is the minimal standard library prototype for SINC, providing simple memory arenas, byte streams, string slices, and raw Linux syscall thunks with zero dependencies on libc.

```text
steel/
├── steel.sinc              # Standard library prelude index
│
├── data/                   # Data structures & fat pointers
│   ├── mtlc.sinc           # MTLC (More Threads Less Cores) ABI, L1D-staggered stack stride & lenses
│   └── slice.sinc          # 2-word fat pointer string slice engine
│
├── pure/                   # Pure TEXT: Math & Algorithms (Zero '!', Zero OS)
│   ├── bitset.sinc         # 64-bit word bitset operations
│   ├── ctype.sinc          # Character classification lookup tables
│   ├── fast_math.sinc      # Fast bare-metal math & square root helpers
│   ├── hash.sinc           # FNV-1a non-cryptographic 64-bit hash engine
│   ├── sym_table.sinc      # Arena-backed linear-probing symbol table
│   └── vec.sinc            # Dynamic 64-bit word vector operations
│
└── sys/                    # Impure TEXT: Memory, Streams & OS Subsystems
    ├── arena.sinc          # Zero-fragmentation linear bump allocator
    ├── stream.sinc         # Linear byte stream reader & writer
    ├── sys.sinc            # Low-level OS syscall wrappers
    ├── thunk_emitter.sinc  # 23-slot (736-byte) reverse Linux syscall thunk table generator
    ├── mtlc_core.sinc      # OS-neutral MTLC dispatch, PAUSE/wait & 2-tier L1D join core (SOLOS-ready)
    ├── mtlc.sinc           # Linux MTLC topology discovery, bounded .safe W^X loader, 1:1 pinning & lifecycle
    ├── os_linux.sinc       # Modular Linux hardware & telemetry control
    ├── driver_linux.sinc   # SINC Linux CLI executable driver
    ├── elf_packager.sinc       # Bare-metal .safe to ELF64 executable packager engine
    ├── packager_entry.sinc     # Standalone ELF executable packager CLI entrypoint
    ├── obj_packager.sinc       # Bare-metal .safe to ELF64 relocatable object (.o) packager engine
    ├── packager_obj_entry.sinc # Standalone ELF object packager CLI entrypoint
    └── bridge_linux.s          # System V AMD64 ABI assembly translation thunks
```

---

## Architecture & Conventions

### 1. SINC Spine ABI Calling Convention
Parameters are mapped to incoming physical registers in the following order:
1. `rcx` (Arg 0)
2. `rdx` (Arg 1)
3. `rbx` (Arg 2)
4. `rsi` (Arg 3)
5. `rdi` (Arg 4)
6. `r8`  (Arg 5)
7. `r9`  (Arg 6)
8. `r13` (Arg 7)
9. `r14` (Arg 8)
10. `r15` (Arg 9)
11. `rax` (Arg 10, return value register)
12. `r10` (Arg 11)
13. `r11` (Arg 12)
14. `r12` (Arg 13)

### 2. System V AMD64 ABI (Linux Bridge)
Under Linux, external C library and kernel syscalls map to `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`.
Register translation thunks reside under [`steel/sys/bridge_linux.s`](sys/bridge_linux.s).

---

## Standard Library Modules

### 1. Memory Arena (`steel/sys/arena.sinc`)
A zero-fragmentation, zero-garbage-collector Linear Bump Allocator managing memory strictly in 8-byte aligned boundaries using constant lenses (`ARENA_START`, `ARENA_NEXT`, `ARENA_LIMIT`).

### 2. Byte Streams (`steel/sys/stream.sinc`)
Contiguous byte stream reader and writer for high-speed binary parsing.

### 3. String Slices (`steel/data/slice.sinc`)
Zero-copy string representation using a 2-word fat pointer layout (`SLICE_PTR` and `SLICE_LEN`).

### 4. FNV-1a Hash Engine (`steel/data/hash.sinc`)
Deterministic 64-bit non-cryptographic hash grinder using wrapping multiplication.

### 5. Symbol Table (`steel/data/sym_table.sinc`)
Open-addressed, linear-probing Symbol Table with an 80% load-factor safety guard.

### 6. OS, Syscalls & Terminal Engine (`steel/sys/sys.sinc` & `steel/sys/os_linux.sinc`)
Low-level Linux kernel wrappers for file operations, process termination (`sys_exit!`, `sys_exit_group!`), memory mapping (`sys_mmap!`), threading/synchronization (`sys_clone_thread!`, `sys_futex_wait!`, `sys_futex_wait_priv!`, `sys_futex_wake_priv!`), CPU affinity & monotonic timing (`sys_sched_setaffinity!`, `sys_sched_getaffinity!`, `sys_clock_gettime!`, `sys_clock_ns!`), kernel `ioctl` (`sys_ioctl!`), and ptrace single-stepping. Includes a standalone, zero-dependency **Terminal Engine** (`steel_tty_raw!`, `steel_tty_nonblocking!`, `steel_tty_cooked!`, `steel_tty_winsize!`) enabling instant single-keypress capture, sub-microsecond non-blocking keyboard polling, and terminal window dimension queries directly without external C runtime.

### 7. ELF Packaging & C Object Emission (`steel/sys/elf_packager.sinc` & `steel/sys/obj_packager.sinc`)
Dual packaging subsystem transforming raw `.safe` machine code payloads into either:
* **Standalone Executables (`packager_bin`)**: Zero-dependency Linux ELF binaries with an embedded 23-slot (736-byte) reverse kernel syscall thunk table (`emit_reverse_thunk_table!`).
* **Relocatable Object Files (`packager_o`)**: Standard 64-bit ELF `ET_REL` (`.o`) files with `.text`, `.strtab`, and `.symtab` sections for direct static linking with C/C++ projects via GCC, Clang, or GNU ld.

### 8. `MTLC` — More Threads Less Cores (`steel/data/mtlc.sinc`, `steel/sys/mtlc_core.sinc`, `steel/sys/mtlc.sinc`)
*(Experimental Unsafe / Trusted-Worker SPMD Runtime)* — Deterministic `1:1` SMT-paired worker runtime enforcing strict physical-core sibling pairing from `/sys/devices/system/cpu/cpu*/topology/thread_siblings_list` (`core = tid >> 1`, `lane = tid & 1`, `sibling = tid ^ 1`), with direct Constant Lenses (`0` wrapper getters) and an isolated OS-neutral core for SOLOS reuse:
* **Fail-Fast Paired Discovery & Mask Restore (`mtlc_discover_smt!`, `mtlc_create!`)**: Reads the caller's CPU mask once into `MTLC_SAVED_MASK`, rejects unpaired/asymmetric masks immediately (`MTLC_ERR_NOT_SMT`), temporarily pins the host as `Worker 0` (`1:1` zero-oversubscription), and restores `MTLC_SAVED_MASK` on `mtlc_destroy!`.
* **Contiguous Slots + L1D-Staggered Stacks & Bounded `.safe` Loader (`mtlc_load_worker!`)**: Validates `.safe` magic, version, alignment, `0 < code_len <= 16 MiB`, and `main_off < code_len` before issuing `sys_mmap_dyn!` and a single `sys_read!`; maps `PROT_RX` with the 23-slot thunk header and allocates `256`-byte cache-isolated slots plus `(W - 1) × 33,792 B` (`32 KiB + 1 KiB` L1D set stagger) contiguous stacks.
* **Colocated Dispatch & 2-Tier L1D Core-Leader Join (`mtlc_run!`, `mtlc_worker_wait!`, `mtlc_worker_done!`, `mtlc_fold_pairs`)**: Publishes `MTLC_ARG0` on `MTLC_EPOCH`'s `64`-byte cache line, spins `256` `PAUSE` cycles before `futex` wait, folds SMT pairs (`lane 1 -> lane 0`) inside shared core `48 KiB` L1D (`MTLC_SLOT_PAIR_SUM`), and tears down via `CLONE_CHILD_CLEARTID` (`FUTEX_WAIT`).
* **Concurrency & Safety Contract (Unchecked Shared Memory)**: `mtlc_run!` shares `MTLC_ARG0` (`work_ctx`) without compile-time `Send`/`Sync`, slice partitioning, or cross-thread alias checks. Callers must manually partition writable slices per `tid` (or keep shared inputs read-only); `.safe` workers share one `CLONE_VM` address space (`W^X` trusted code, not sandboxed) and rely on x86-64 TSO publication order (`SLOT_RES`/`SLOT_PAIR_SUM` before `SLOT_DONE`).
