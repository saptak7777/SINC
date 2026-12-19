# Manifesto: Simple & Efficient by Design

```sinc
// a taste of SINC: zero garbage collection, zero runtime overhead.
fn compute!(buf:64@) [ ret buf@[0] * 2; ]

fn run_arena!(arena) [
    buf:64@ = arena~; // '~' explicitly forges a :64@ handle from host memory (stamps has_raw = 1)
    ret compute!(buf);
]
```

Honestly, I really hate Garbage Collectors. But I also absolutely detest writing code that randomly segmentation faults because I mismanaged a pointer. So SINC is basically my compromise.

If you look at modern systems languages, they have become incredibly complex. They have giant compilers, complex abstract syntax trees (ASTs), and runtime safety mechanisms that eat up CPU cycles.

SINC is an experimental exploration: a **prototype with no guarantees**, built around a single main objective—to explore a completely different type of compiler built for **SSS: Speed, Safety, Simplicity**. We reject unnecessary complexity.

I threw out user-defined structs, garbage collection, and hidden control flow. I want SINC to be simple, but simple doesn't mean it generates unoptimized binary that is slow in runtime. Every single line of SINC compiles down to raw x86-64 machine instructions without any middleman. And the whole compiler core—lexing, parsing, register allocation, optimization, and code generation—is implemented in **`3,484` lines of SINC code**, and it compiles itself in about **4 to 5.5 milliseconds wall-clock / ~3.4 ms CPU user time**.


---

## The Core Philosophy

### 1. The Principle of Eliminating Structs
Designing a complex type checker for structures and classes is a massive headache. So I didn't build one. The goal was to build an optimizing compiler that one person can understand, upgrade, and maintain—achieving fast compile times and clean machine code without AST, CFG, or SSA complexity.

SINC does not have structs. Instead, we use **Constant Lenses** (global constant offsets mapped directly to raw memory addresses). It sounds a bit sketchy at first, but it compiles straight into hardware SIB (Scale-Index-Base) pointer arithmetic. No memory copying, no pointer aliasing issues, and zero runtime cost.

### 2. Two-Rule Handle Disjointness & Explicit `~` Escape
In SINC `v0.0.3`, bounded memory buffers use typed `:N@` handles that are passed normally without ceremony and guaranteed **disjoint** at compile time (`b = a;`, `b:N@ = a;`, and duplicate handle args `f!(a, a)` are rejected immediately with Compile Error `8`).

When low-level systems code genuinely needs to forge a `:N@` handle from a raw pointer (`a:N@ = arena~`), bypass bounds checks (`arr@[idx~]`), or create an explicit alias (`b = a~`), you suffix the expression with `~` inside a `!` function — which explicitly stamps `has_raw = 1` in the `.safe v2` certificate. You get alias-free optimization and zero-leak clarity without affine move-once boilerplate or lifetime annotations.

### 3. Explicit Effects (`!`)
If a function mutates memory, triggers OS/extern calls, or invokes the `~` escape hatch, it must carry an exclamation mark `!` suffix. Pure `fn` functions can still perform read-only reads on bounded `:N@` handles and call read-only helpers, while writes and `~` remain isolated inside `!`.

### 4. The Law of Bounded Space: Refinement Types (`:`)
Most "safe" modern languages prevent buffer overflows by spraying your compiled binary with hidden comparison branches (`cmp` + `jae .panic`) on every single array access. If your index goes out of bounds, your program crashes at runtime.

SINC rejects runtime crashes. We use **Refinement Types (`:N`)** to prove bounds statically at compile time:

```sinc
// buf is proven to hold 64 words; loop index 'i' is proven to stay within 0 .. 64
buf:64@ = arena~;
loop i:64 = 0 .. 64 [
    buf@[i] = i * 2; // 0 runtime bounds checks. 1 single-cycle CPU instruction.
]
```

If you try to index a bounded buffer with an unproven, subexpression, or out-of-bounds variable without `~`, SINC doesn't build a binary that panics in production—**the compiler halts compilation immediately** (Compile Error `15`). Because bounds are mathematically proven before code emission, SINC completely eliminates runtime bounds checking. You get raw, single-cycle machine memory access (`mov rax, [rdi + rsi*8]`), and the compiler can auto-vectorize your loops directly into 512-bit AVX-512 instructions with zero scalar cleanup tails.

### 5. Architectural Trade-offs (To Get Something, You Lose Something)
SINC is intentionally strict. It refuses to let you alias `:N@` handles silently, it refuses to let you index a bounded handle without proving its bound (or opting into `~` with `has_raw = 1`), it refuses unbounded while-loops, and it outright bans memory writes inside pure code.

Together, these form **The Chosen Trinity of SINC**:
1. **`!` (Effects)**: Pure code can never mutate memory, use `~`, or trigger side effects.
2. **`:N@` + `~` (Disjoint Handles & Escape Hatch)**: `:N@` handles are non-aliasing by default; trailing `~` explicitly unlocks raw forging/aliasing/unchecked indexing inside `!` functions (`has_raw = 1`).
3. **`:` (Refinement)**: Memory indices are proven in-bounds—zero buffer overflows, zero runtime branch checks.

**To get something, you trade away something**. You trade away automatic garbage collection overhead and dynamic type flexibility to get mathematically provable safety, zero runtime checks, and a compiler that builds in milliseconds.

---

So, welcome to SINC. It is simple, it is direct, and it is built for **SSS: Speed, Safety, Simplicity**. Let's get started.

