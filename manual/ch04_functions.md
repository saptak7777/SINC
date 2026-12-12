# Chapter 4: Functions

Functions in SINC accept up to 14 SPINE register arguments, compute a result, and return a 64-bit value in register `rax`:


```sinc
fn add(x, y) [
    ret x + y;
]

fn main!() [
    res = add(10, 20);
    ret res;
]
```

Functions are the primary abstraction block in SINC. By default, they are pure and cannot cause side effects or modify global state.

---

## Function Parameters & Return Types

Functions define parameters inside parentheses `()`, separated by commas. While every value is a 64-bit word at runtime, parameters can carry compile-time Trinity contracts (`idx:64` for `[0..64)` bounded scalars and `buf:64@` for bounded disjoint handles). Impure functions suffix their name with `!`.

The function return value is specified by the `ret` keyword followed by an expression. Every function must end with `ret <expr>;` (use `ret 0;` when there is no meaningful return value). The compiler only emits the function exit epilogue on an explicit `ret` statement; omitting `ret` is rejected at compile time (Exit `5`).

---

## Hardware Calling Convention

Under the native SPINE ABI, up to 14 register arguments are passed directly in hardware registers in order: `rcx`, `rdx`, `rbx`, `rsi`, `rdi`, `r8`, `r9`, `r13`, `r14`, `r15`, `rax`, `r10`, `r11`, and `r12` (zero stack pushes).

Pure or read-only leaf functions (no branches, loops, stores, or calls) are automatically inlined into their callers by `ir_inline!`, removing `call`/`ret` overhead completely.
