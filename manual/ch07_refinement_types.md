# Chapter 7: Refinement Types & Index Safety

In traditional programming languages, types only tell the compiler *what kind* of data a variable holds (like an integer or a pointer). 

In SINC, **Refinement Types** allow you to tell the compiler **what range of values** a variable is allowed to hold. By attaching a simple upper bound to a variable, you get **100% compile-time memory safety** with **zero runtime speed penalty**.

---

## 1. Declaring Range Bounds (`:N`)

You can refine the range of any parameter, loop counter, or memory buffer by adding a colon `:` followed by a positive integer limit:

```sinc
// 1. A parameter that is guaranteed to never exceed 10
fn get_item(idx:10) [
    ret idx;
]

// 2. A loop whose counter is proven to stay within 0 .. 64
loop i:64 = 0 .. 64 [
    // The compiler knows 'i' is always in [0..64)
]

// 3. A local memory handle with a fixed capacity of 64 words (forged via '~')
buf:64@ = arena~;

// 4. A function parameter receiving a bounded 64-word disjoint handle
fn process_buffer(buf:64@) [
    ret buf@[0];
]
```

---

## 2. Compile-Time Memory Safety (Zero Crashes)

Most languages enforce memory safety by adding hidden checks that run on every array access while your program executes. If you go out of bounds, your program crashes at runtime.

SINC follows a different philosophy: **Fail Fast, Fail Hard. We Won't Compile Bad Code.**

When you access a bounded buffer (`buf:N`), SINC validates your index **at compile time**:

```sinc
fn process!(arena) [
    buf:64@ = arena~;

    // OK: Constant index is within the 64-word capacity
    buf@[0]  = 42;
    buf@[63] = 100;

    // Error 15: Constant index is out of bounds!
    // buf@[64] = 999; 

    // OK: Loop counter 'i' is proven to stay within [0..64)
    loop i:64 = 0 .. 64 [
        buf@[i] = i * 2;
    ]

    // OK: Refinement is copied across variable assignment
    idx = i;
    buf@[idx] = 42;

    // OK: '+', '*', and '&' propagate exact [lo..hi) intervals directly inside @[...]!
    // e.g. with br:4 and c:16, (br * 16 + c) has exact interval [0..64) -> valid!
    // buf@[(i + 1) & 63] = 7;

    // Error 15: Unbounded addition overflows [0..64) -> rejected without '~'
    // buf@[i + 1] = 999;

    // Error 15: Negative constants are unrefined
    // neg = -1;
    // buf@[neg] = 0; // Rejected at compile time!

    ret 0;
]
```

### Indexing Rules for Bounded Handles (`buf:N@`):
1. **Arbitrary Expressions & Exact `[lo..hi)` Intervals**: Index brackets accept full expressions (`buf@[br * 16 + c]`, `buf@1[i + 1]`) with no extra parentheses required. Addition (`+`), multiplication (`*`), and bitwise mask (`&`) propagate exact half-open `[lo..hi)` intervals into `emit_mem_op!`.
2. **Bounds Propagate Across Assignments**: Assigning a bounded integer to a new local (`idx = i;`) copies its proven interval cleanly (whereas handles `:N@` require `~` to alias).
3. **Negative or Over-Range Indices Require `~` (`has_raw = 1`)**: If the compiler cannot statically prove `0 <= idx < N`, compilation fails fast with **Error `15`** unless explicitly overridden via `buf@[idx~]`.

If an index cannot be proven safe, compilation halts immediately with **Compile Error `15`**. Your code will not build until memory safety is guaranteed.

---

## 3. Why Refinement Types Make Your Code Faster

Traditional runtime bounds checks emit comparison and jump instructions on every access:

```asm
; Traditional runtime check emitted on every index:
cmp rsi, 64
jae .panic_out_of_bounds    ; Extra CPU branch check
mov rax, [rdi + rsi*8]
```

Because SINC proves bounds safety **at compile time**, all runtime checks are eliminated. SINC emits direct, single-cycle hardware instructions:

```asm
; SINC emitted machine code (bounds proven at compile time):
mov rax, [rdi + rsi*8]     ; 1 CPU cycle, 0 branch penalties
```

You get complete memory safety with **zero runtime overhead**.

---

## 4. Automatic Optimizations

When you provide refinement bounds, SINC uses that knowledge to optimize your code automatically:

* **AVX-512 SIMD Vectorization**: When the compiler knows a loop iterates over a bounded array, it can automatically convert your scalar loop into 8-lane 512-bit vector instructions without needing scalar cleanup tails.
* **Loop Unrolling**: Constant trip loops with known limits are automatically unrolled into straight-line instructions for maximum CPU throughput.
* **Branch Elimination**: Conditional checks inside bounded loops can be flattened into single-cycle conditional move (`CMOV`) instructions.

---

## 5. Summary

Refinement Types are the third pillar of SINC's safety system:

1. **`!` (Effects)**: Ensures pure functions never mutate memory, use `~`, or trigger side effects (while allowing safe reads of `:N@` handles).
2. **`:N@` + `~` (Disjoint Handles & Escape Hatch)**: Guarantees `:N@` buffers are non-aliasing unless explicitly forged or overridden with `~` (`has_raw = 1`).
3. **`:` (Refinement)**: Ensures memory buffers are never indexed out of bounds.

By combining these three rules, SINC programs eliminate memory leaks, out-of-bounds errors, and unintended side effects at compile time, running directly at physical CPU speed.

