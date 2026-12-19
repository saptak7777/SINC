# SINC

> [!NOTE]
> **Branch Notice (`main`)**: This branch includes experimental design and live-runtime prototyping for a custom OS (SOLOS / SHARK exokernel substrate) and TRG container pipeline.

**SINC** is an experimental, self-hosted systems language and compiler that compiles directly to x86-64 machine code with zero external dependencies (no libc, no LLVM, no external assembler or linker).

Built to explore **Speed, Safety, and Simplicity (SSS)**—checking side effects, disjoint handles, and buffer bounds at compile time while keeping the entire compiler small enough (`3,484` lines of SINC, **`72,075 B`** / **`~70 KB`** `sinc.elf` binary, `~4 ms` self-build) for one person to understand end to end.

*(Release `v0.0.4`: Unified Option A & comma-chained `pick` + `erls.sinc` removed + `tape_copy_remap_4!` + Trinity safety + Pratt parser with `[lo..hi)` interval arithmetic + Unified `~` override + `@1[i]` prefix scaling + unified `.safe v2` capability certificates + MTLC 1:1 SMT multicore runtime — see [Chapter 17](manual/ch17_mtlc_multicore.md).)*

---

## A Sample of SINC

```sinc
extern fn mmap!();

const BASE_OFFSET = 16;

// Pure function: math only, zero side effects; can safely read bounded :64@ handles
fn read_scaled(buf:64@, idx:64) [
    ret buf@[idx] * 8 + BASE_OFFSET;
]

// Impure function: writes to a bounded 64-word disjoint handle
fn fill_buffer!(buf:64@, count:64) [
    loop i:64 = 0 .. count [
        buf@[i] = i * 8 + BASE_OFFSET;
    ]
    ret 0;
]

fn main!() [
    raw = mmap!(0, 4096, 3, 34, -1, 0);
    pick raw < 1 [
        ret 1;
    ]
    // Forge a bounded :64@ handle from raw mmap memory using '~' (sets has_raw = 1)
    work_buf:64@ = raw~;
    fill_buffer!(work_buf, 32);
    ret read_scaled(work_buf, 0); // Exits with 144 (16 * 8 + 16)
]
```

* **`!` (Effects):** Marks functions that write to memory, invoke OS/extern syscalls, or use `~`; pure `fn` functions cannot mutate memory or call `!` functions (though they may read bounded `:N@` handles and call read-only helpers).
* **`:N@` & `~` (Disjoint Handles & Escape Override):** `:N@` handles are passed without `~` and statically guaranteed disjoint (`b = a`, `b:N@ = a`, `f!(a, a)` fail compile-time with Exit `8`). Trailing `~` (allowed only in `!` functions, stamping `has_raw = 1` in `.safe v2`) explicitly unlocks forging `:N@` handles from raw pointers, unchecked indexing (`arr@[idx~]`), and aliasing.
* **`:N` (Bounds):** Proves scalar ranges and loop limits (`loop i:N = lo .. hi`) via half-open `[lo..hi)` intervals at compile time (Exit `15` on out-of-bounds) so the CPU runs raw loads and stores with zero runtime checks.
* **`@`, `@1/@2/@4`, and constant lenses (Memory):** `ptr@`, `ptr@[i]`, `ptr@1[i]`, and `ptr.LENS` provide direct 8-byte word, scaled byte/short/int, and constant-offset addressing without struct or type-system bloat.

---

## Quick Start

SINC runs natively on Linux x86-64. The repository includes pre-built bootstrap binaries in `bin/` so no external toolchains or compilers are required.

### 1. Compile and Run a Single File

SINC uses a two-step toolchain: `bin/sinc` compiles source (`.sinc` or `.trg`) into a raw x86-64 machine code payload (`.safe`), and `packager_bin` wraps it into an executable Linux ELF.

```bash
# 1. Write a minimal systems routine
echo "fn main() [ ret 42; ]" > target.sinc

# 2. Compile to a .safe machine code payload via the user-facing compiler
./bin/sinc target.sinc target.safe

# 3. Package into a standalone executable and run
./bin/packager_bin target.safe ./target
chmod +x ./target
./target
echo "Exit: $?" # prints 42
```

> **Compiler Architecture & Interface Split:**
> * **`bin/sinc` (User-Facing Compiler Driver)**: Accepts standard UTF-8 `.sinc` and `.trg` files. For `.sinc` source files, it encodes them to TRG on the fly via `bin/trg_encode`, then invokes `bin/sinc.elf`.
> * **`bin/sinc.elf` (TRG Compiler Core)**: Validates the 64-byte TRG container header (`Magic == 'T'`, `Flags == 0`, `Script A == 1`) and enforces extent boundary checks with zero UTF-8 code inside. Rejects raw UTF-8 `.sinc` with `Exit 20`.
> * **`bin/trg_encode` (TRG Encoder)**: Standalone tool that compiles UTF-8 into validated TRG containers with fail-fast comment and character bounds verification (`Exit 21`).

> **Disassembly Note:** `packager_bin` emits lean, stripped headerless ELF binaries (`e_shnum = 0`) where the entrypoint is located at file offset `0x78` (`_start`). When inspecting compiled binaries with GNU `objdump`, pass `--start-address=0x78` (e.g. `objdump -d --start-address=0x78 ./target`) or use raw binary mode (`objdump -D -b binary -m i386:x86-64 target`).

> **C/C++ FFI:** SINC also emits standard `.o` object files for direct linking into C/C++ projects via `bin/packager_o` (see [Chapter 12](manual/ch12_steel_sys.md)).

### 2. Build Projects with STAFF

```bash
# Build multi-file projects using their declarative manifest
./bin/staff build.staff target.safe
```

### 3. Self-Host & Verify Fixed Point

```bash
# Rebuild the SINC compiler using itself via STAFF
./build.sh

# Verify bitwise deterministic self-hosting (Stage 2 == Stage 3)
bash tests/staff/test_staff.sh
```

---

## Repository Map

| Directory | Role & Description |
| :--- | :--- |
| **[`sinc/`](sinc/README.md)** | The self-hosted flat-tape compiler core (lexer, Pratt parser, LICM/vectorizer/simplify/DCE passes, register allocator, and x86-64 emitter). |
| **[`steel/`](steel/README.md)** | The standard library (bump arenas, string slices, FNV-1a hash, symbol tables, Linux syscalls, `.safe` to ELF/`.o` packagers). |
| **[`staff/`](staff/README.md)** | The in-memory multi-file build tool (`build.staff`). |
| **[`slim/`](slim/README.md)** | *(Experimental Prototype — not yet fit for general use)* S.L.I.M. linter & inspection module (AST-free architectural constraints, mutation testing, and trace/benchmark gates). |
| **[`hound/`](hound/README.md)** | *(Experimental Prototype — not yet fit for general use)* HOUND runtime telemetry and terminal register monitor. |
| **[`manual/`](manual/SUMMARY.md)** | The complete SINC book & language manual, including the [Manifesto](manual/manifesto.md), FFI guide, and [FAQ](manual/appendix_d_faq.md). |

---

## Key Numbers

| Metric | Measurement (Intel Core i5-11400F) |
| :--- | :--- |
| **Self-Hosting Bootstrap Time** | **~4–5.5 ms** wall-clock / **~3.4 ms** CPU user time (full compiler self-compilation) |
| **Compiler Binary Size** | **~70 KB** (`72,075 B` standalone `bin/sinc.elf`, `71,243 B` `bin/sinc.safe`, **3,484 LOC** in `sinc/`) |
| **Compile Throughput** | **~1,000,000 LOC/s** (CPU user time) / **~780,000 LOC/s** (wall-clock) |
| **Runtime & Build Dependencies** | **0** (Linux x86-64 kernel only — zero libc, zero LLVM, zero external assembler/linker) |
| **Bootstrap Verification** | **100% Deterministic (`stage2 == stage3` bitwise identical)** |

---

## Project Status & Scope

* SINC is an experimental prototype targeting **Linux x86-64** (with AVX-512 support for loop vectorization).
* It is built to explore flat-tape compilation, zero-overhead compile-time safety, and self-hosting simplicity—not as a drop-in replacement for general-purpose production toolchains.
* All compiler passes operate directly over linear memory tapes without graph ASTs, heap allocators, or external runtime libraries.
