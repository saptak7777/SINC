# Appendix E: Performance Analysis & Benchmark Scorecard

This appendix documents the performance characteristics of the SINC compiler prototype compared against GCC `-O3`. It provides the empirical benchmark scorecard, analyzes architectural strengths, outlines existing optimization weaknesses, and defines the intentional design boundaries that SINC will not compromise.

---

## 1. Methodology & Test Setup

All measurements are conducted via an automated 1-to-1 benchmark harness (`tools/bench_24_gcc.py`):
* **C Baseline**: GCC 11+ invoked with `-O3 -march=native`.
* **SINC**: Direct machine code emitted by `sinc.elf` and packaged via `packager_bin`.
* **Execution**: Single-core pinning via `taskset`, warm-up passes, and median latency calculated across consecutive runs.

---

## 2. Empirical Benchmark Scorecard

> **Reference Test Environment**:
> - **Processor**: Intel Core i5-11400F @ 2.60 GHz (Rocket Lake, 6 cores / 12 threads)
> - **OS & Kernel**: Linux 6.x x86-64
> - **Affinity**: Single-core pinning via `taskset -c 2`
> - **Compiler Baseline**: GCC invoked with `-O3 -march=native`
> - **Measurement**: Automated harness (`python3 tools/bench_24_gcc.py` on Core 2, dated `2026-12-18` run — `3,484` LOC in `sinc/`, `71,243 B` `bin/sinc.safe`, `bin/sinc.elf` SHA-256 `ed24356f...`). Note that absolute millisecond rows reflect this dated Core 2 run, while `24/24` semantic exit parity holds across runs.

The following table reflects the unified 24-workload suite comparing fresh SINC (`bin/sinc` / `sinc.elf`) against clean GCC (`-O3 -march=native`), verified on isolated CPU Core 2 with bitwise exit code equality (`24/24` semantic agreement) and algorithmically aligned C/SINC loops:

| Benchmark Workload | Exit Code | SINC Latency | GCC -O3 Clean | Ratio (SINC / GCC) | Execution Outcome |
| :--- | :---: | :---: | :---: | :---: | :--- |
| `linear_vector_triad` | 72 | 7.43 ms | 30.66 ms | 0.24x | SINC is 4.13x faster (AVX-512 ZMM) |
| `soa_speed` | 45 | 11.39 ms | 39.76 ms | 0.29x | SINC is 3.49x faster (AVX-512 ZMM) |
| `gemm_dot` | 0 | 45.94 ms | 76.86 ms | 0.60x | SINC is 1.67x faster |
| `multi_loop_pipeline` | 0 | 3.96 ms | 5.77 ms | 0.69x | SINC is 1.46x faster (AVX-512 ZMM) |
| `poly_speed` | 128 | 16.69 ms | 24.12 ms | 0.69x | SINC is 1.45x faster (AVX-512 ZMM) |
| `scalar_runtime` | 193 | 1.37 ms | 1.91 ms | 0.72x | SINC is 1.40x faster |
| `scalar_reference` | 6 | 0.42 ms | 0.56 ms | 0.75x | SINC is 1.33x faster |
| `branch_speed` | 0 | 42.57 ms | 55.53 ms | 0.77x | SINC is 1.30x faster |
| `pure_licm_hoist` | 131 | 10.54 ms | 12.91 ms | 0.82x | SINC is 1.22x faster |
| `magic_bitboard` | 127 | 15.33 ms | 17.21 ms | 0.89x | SINC is 1.12x faster (512-bit ZMM closed-form) |
| `hash_table_probe` | 208 | 13.88 ms | 15.50 ms | 0.90x | SINC is 1.12x faster *(varies near parity across runs)* |
| `bit_extract_speed` | 23 | 120.92 ms | 121.22 ms | 1.00x | Tied (`1.00x` faster) |
| `shift_extract_speed` | 84 | 122.15 ms | 121.85 ms | 1.00x | Tied (`1.00x` slower) |
| `branchless_filter` | 7 | 132.39 ms | 131.07 ms | 1.01x | Tied (`1.01x` slower) |
| `math_speed` | 128 | 26.69 ms | 25.69 ms | 1.04x | Tied (`1.04x` slower) |
| `refinement_bounds_elim` | 192 | 21.51 ms | 20.17 ms | 1.07x | Tied (`1.07x` slower) |
| `pure_calls_speed` | 217 | 30.47 ms | 23.58 ms | 1.29x | GCC is 1.29x faster (Pure Call CSE) |
| `jacobi_stencil` | 177 | 74.72 ms | 50.64 ms | 1.48x | GCC is 1.48x faster (Recurrence Chain Fallback) |
| `tree_traverse` | 248 | 128.36 ms | 76.21 ms | 1.68x | GCC is 1.68x faster (Pointer Chasing) |
| `matrix_transpose_tiled` | 134 | 7.48 ms | 3.11 ms | 2.41x | GCC is 2.41x faster (Strided Access Fallback) |
| `bench_unroll_fir8` | 0 | 1.68 ms | 0.54 ms | 3.10x | GCC is 3.10x faster (Compile-Time SCEV Folding) |
| `deep_call_stack` | 180 | 12.21 ms | 3.84 ms | 3.18x | GCC is 3.18x faster (Tail-Call Coalescing) |
| `dram_stream_triad` | 121 | 13.79 ms | 2.99 ms | 4.61x | GCC is 4.61x faster (Non-Temporal Writes) |
| `bench_unroll_nested` | 0 | 2.49 ms | 0.53 ms | 4.72x | GCC is 4.72x faster (Compile-Time SCEV Folding) |

These figures reflect clean C implementations with all artificial `volatile` handicaps removed and closed-form index expressions (`magic_bitboard`, `poly_speed`) matched identically across C and SINC. Across the 24 workloads, SINC wins in 11 workloads, ties in 5 workloads (within 10%), and GCC wins in 8 workloads (Suite geometric mean ratio: **1.10x** relative to GCC `-O3`, `0.91x` speedup).

---

## 3. Where SINC Wins (Architectural Strengths)

SINC outperforms GCC `-O3` in workloads centered on arithmetic density, tight unrolling, streaming vector pipelines, and predictable branch flow:

1. **Continuous 512-Bit Streaming Vector Pipelines (`linear_vector_triad`, `soa_speed`, & `multi_loop_pipeline`)**:
   SINC's vectorizer converts bounded `:N@` array loops into 8-lane 512-bit EVEX vector memory operations (`vmovdqu64`, `vpaddq`, `vpmullq`, `vpandq`), completing `linear_vector_triad` in **7.43 ms** vs GCC's **30.66 ms** (**4.13x faster than GCC -O3**), `soa_speed` in **11.39 ms** vs GCC's **39.76 ms** (**3.49x faster than GCC -O3**), and `multi_loop_pipeline` in **3.96 ms** vs GCC's **5.77 ms** (**1.46x faster than GCC -O3**).
2. **Scalar Reference & Spill-Free Arithmetic (`scalar_reference`, `scalar_runtime`)**:
   Eliminating legacy 2-address move cruft and redundant scratch register spills beats GCC by **1.33x** (`0.42 ms` vs `0.56 ms`) on references, and **1.40x** (`1.37 ms` vs `1.91 ms`) on runtime scalar iteration.
3. **Predictable Branch Layout (`branch_speed`)**:
   GCC frequently forces branchless instructions (`cmov`, `setcc`) even when branches are highly predictable. On modern x86 hardware, the CPU branch target buffer (BTB) predicts regular patterns with near 100% accuracy. SINC emits direct conditional jumps, outperforming GCC by **1.30x** (`42.57 ms` vs `55.53 ms`).
4. **Dense Matrix & Dot Products (`gemm_dot`)**:
   SINC maps compound arithmetic directly to 512-bit ZMM vectors without emitting redundant move instructions or spills, outperforming GCC by **1.67x** (`45.94 ms` vs `76.86 ms`).
5. **Loop-Invariant Code Motion (`pure_licm_hoist`)**:
   SINC's pure tape-level LICM pass hoists invariant calculations outside hot loop bodies with zero spill overhead, completing in **10.54 ms** compared to GCC's **12.91 ms** (**1.22x faster than GCC -O3**).
6. **Polynomial Evaluation with 512-Bit Vectors (`poly_speed`)**:
   With closed-form `poly(idx + 1)` aligned across C and SINC, SINC executes 8-lane 512-bit AVX-512 operations in **16.69 ms** compared to GCC's **24.12 ms** (**1.45x faster than GCC -O3**).
7. **Closed-Form Vector Indexing (`magic_bitboard`)**:
   On matched closed-form `occ0 + (i * step)` source, SINC emits 8-lane 512-bit AVX-512 `%zmm30` ramp arithmetic in **15.33 ms** compared to GCC's 256-bit AVX2 loop at **17.21 ms** (**1.12x faster than GCC -O3**).
8. **Hash Table Collision Probing (`hash_table_probe`)**:
   With unrolled inner probing and `tape_copy_remap_4!` keeping loop-local temporaries disjoint across iterations, SINC completed in **13.88 ms** vs GCC's **15.50 ms** (**1.12x faster** in this run; note run-to-run variance on Core 2).
9. **Compilation Throughput**:
   SINC compiles at over 1,000,000 lines per second, building entire binaries in 4 to 5 milliseconds. GCC takes hundreds of milliseconds to compile and link equivalent C source files.

---

## 4. Where GCC Wins (Work-in-Progress Optimization Gaps)

GCC decisively outperforms SINC in specific structural patterns:

1. **Compile-Time Closed-Form Loop Elimination (`bench_unroll_fir8`, `bench_unroll_nested` — GCC ~3.1x–4.7x faster)**:
   When loops compute static expressions, GCC's scalar evolution (SCEV) engine evaluates the closed-form arithmetic product at compile time ($O(1)$) and outputs the result immediately, whereas SINC executes the loop at runtime in obedience to developer intent (Appendix E.5.A) (**1.68 ms vs 0.54 ms**, and **2.49 ms vs 0.53 ms**).
2. **Memory Streaming Latency & Prefetching (`dram_stream_triad` — GCC 4.61x faster)**:
   GCC aggressively unrolls non-temporal streaming writes (`vmovntdq`) and software prefetch instructions (`prefetcht0`) to bypass cache pollution on massive 16MB DRAM buffers. SINC executes straight-line 512-bit AVX-512 bounded `:N@` streaming loops directly (**13.79 ms vs 2.99 ms**).
3. **Deep Recursive Call Frames & Frame Coalescing (`deep_call_stack` — GCC 3.18x faster)**:
   GCC performs tail-call elimination and frame coalescing across deep recursive call trees (**3.84 ms vs 12.21 ms**). SINC maintains standard hardware call/ret stack frames.
4. **Strided Matrix Transposition Vectorization Fallback (`matrix_transpose_tiled` — GCC 2.41x faster)**:
   Matrix transposition writes along columns with non-unit stride (`dst_idx = col * 256 + row`, stride 256). SINC's vectorizer currently accepts only unit-stride linear access (`s2 == loop_var`), falling back to scalar execution (**7.48 ms vs 3.11 ms**).
5. **Pointer Chasing in Linked Trees (`tree_traverse` — GCC 1.68x faster)**:
   GCC schedules data prefetch hints and reorders node pointer dereferences across iterations. SINC's direct instruction emitter generates code sequentially from the optimized tape, leaving memory latency hiding primarily to the CPU's out-of-order execution engine (**128.36 ms vs 76.21 ms**).
6. **Pure Call Common Subexpression Elimination (`pure_calls_speed` — GCC 1.29x faster)**:
   When pure functions are called redundantly with identical inputs (`pure_hash(idx & 1023)` called twice per iteration), GCC eliminates the second call via pure-call CSE. SINC executes both calls faithfully (**30.47 ms vs 23.58 ms**).
7. **Circular Recurrence Chain Vectorization Fallback (`jacobi_stencil` — GCC 1.48x faster)**:
   The stencil contains 7 circular cross-iteration recurrence variables (`u`, `d`, `l`, `r`, `f`, `b`, `acc`) rotating each step. SINC's vectorizer detects cross-iteration dependencies (`used_before_def@[reg] == 1`) and falls back to scalar execution (**74.72 ms vs 50.64 ms**).
8. **Arithmetic Expression Scheduling (`math_speed` — Tied / GCC 1.04x)**:
   GCC schedules parallel arithmetic pipes slightly tighter across execution ports on complex mixed logic (**26.69 ms vs 25.69 ms**).

---

## 5. Weaknesses SINC Will NOT Fix (Intentional Design Boundaries)

There are several areas where GCC appears "faster" or where other compilers behave differently, but which SINC **intentionally refuses to implement**:

### A. No Compile-Time Deletion of Developer Work
GCC will sometimes detect an arithmetic loop (such as summing numbers from 0 to N) and replace the entire 10-million-iteration loop with a closed-form Gauss formula ($N(N+1)/2$). In a microbenchmark, GCC outputs `0.000s`, which can create an impression of instant execution. SINC chooses not to do this: if a developer writes an explicit loop to run at runtime, SINC executes that loop faithfully rather than evaluating it away into a closed-form constant.

### B. Developer Obedience Over Unsolicited Transformations
A core principle of SINC is obedience to the developer:
* SINC does exactly what the developer wrote.
* If a developer writes code with redundant calculations, SINC compiles and executes those calculations faithfully.
* The compiler will not silently restructure code or alter program intent under the assumption that it knows better than the developer.
* SINC values mechanical predictability where source statements map directly to emitted assembly.

### C. Static Bare-Metal Objects Over Dynamic Linking
SINC is designed as a bare-metal static tool. It does not implement dynamic linking (`.so`, `dlopen`, PLT/GOT relocations) or bundle a standard C runtime library. Interoperability with external C/C++ code is provided strictly through static ELF relocatable object files (`.o`) emitted by `packager_o`.

### D. Flat Tape Architecture Rather Than Traditional Graph Approaches
Traditional compilers typically construct graph-based Abstract Syntax Trees (ASTs) and Control Flow Graphs (CFGs). SINC is simply built to be different: its 5 sequential optimization passes (`inline`, `unroll`, `loops`/`vectorizer`, `simplify`, `dce`) operate directly on a contiguous flat 64-bit IR word tape in pre-allocated linear memory. SINC chooses not to use graph-based approaches because the flat tape is central to its identity, keeping memory access linear, cache-friendly, and compilation times in the single-digit milliseconds. SINC intentionally prioritizes exploring this alternative architectural path rather than adopting traditional graph-rewriting frameworks.
