# Chapter 3: Control Flow

Control flow in SINC consists of unified conditional `pick` branches/value selects and bounded `loop` blocks:

```sinc
fn main!() [
    counter = 0;
    pick counter < 10 [
        counter = counter + 1;
    ]
    ret counter;
]
```

Branching and loops in SINC follow a strict format designed to keep parsing simple and single-pass.

---

## Conditionals (`pick`)

SINC replaces `if`, `else`, `else if`, and ternary `?:` with one keyword: `pick`. Every block construct in SINC (`fn`, `loop`, statement `pick`, and value `pick`) uses a single `[ ... ]` block pair.

### 1. Statement Action `pick` (Control Flow / `JCC`)
Action `pick` supports 1-arm guards or comma-chained flat dispatch with an optional `_` fallback:

```sinc
fn classify(x) [
    pick x < 0 [
        ret -1;
    ], x == 0 [
        ret 0;
    ], _ [
        ret 1;
    ]
]
```

### 2. Value Expression `pick` (Guaranteed Branchless `CMOV`)
Inside an expression, Option A value `pick` starts with an unconditional `base` value followed by one or more `val [ cond ]` override arms (unlimited arms, no 8-arm cap, zero scratch buffer). Arms stream forward in silicon order (`base` $\to$ `val` $\to$ `CMP` $\to$ `IR_OP_SELECT`), so the **last true arm wins** (sequential overrides from `base`) and `CMP + CMOV` fuses automatically. `base` executes unconditionally, while all override arms statically enforce purity (`eff < 2`, zero trapping `/` or `~` / `fn!()` calls — failing compile with Exit `14` otherwise):

```sinc
fn clamp(v) [
    ret pick v [ 100 [ v > 100 ] 0 [ v < 0 ] ];
]
```

---

## Loops

SINC provides bounded `loop` constructs in two forms:

### 1. Constant Bounds
When the upper limit is a constant integer:

```sinc
fn sum_ten!() [
    sum = 0;
    loop i = 0 .. 10 [
        sum = sum + i;
    ]
    ret sum;
]
```

### 2. Variable Bounds with Maximum Refinement Limit
When the upper limit is a variable (`n`), provide a maximum bound `:LIMIT` so the compiler can prove termination and verify bounds safety at compile time:

```sinc
fn sum_n!(n) [
    sum = 0;
    loop i:1000 = 0 .. n [
        sum = sum + i;
    ]
    ret sum;
]
```

In both forms, both `start` and `end` bounds are evaluated and frozen once upon loop entry (so mutating `n` inside the body cannot corrupt the loop bound), and loops compile directly to `cmp` + `jl` without runtime checks. Compile-time `[lo..hi)` interval information stays active inside the loop body for zero-check array indexing.
