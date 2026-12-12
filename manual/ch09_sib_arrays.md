# Chapter 9: Hardware SIB Arrays

SINC compiles buffer indexing directly into x86-64 Scale-Index-Base (SIB) memory operands:

```sinc
fn get_word(arr:16@, index:16) [
    // Read the index-th 8-byte word directly from memory
    value = arr@[index];
    ret value;
]
```

When you write `arr@[index]`, SINC lowers it straight to a single x86-64 assembly instruction:

```assembly
mov rax, [rax + rcx * 8]
```

Because SINC values are 64-bit words, subscript indexing scales by 8 bytes automatically. The CPU executes the base address addition, index scaling, and memory load in a single hardware cycle.

---

## The Syntax of SINC Subscripts

SINC places explicit scale **before** `[`, keeping `*` inside brackets purely for normal multiplication:

```sinc
base@[expr]         // Default: 8-byte word indexing ([base + (expr) * 8])
base@scale[expr]    // Explicit scale prefix: @1[...], @2[...], @4[...], @8[...]
```

*   **`base@[expr]`**: Standard word indexing (8-byte stride). Expressions like `base@[row * 16 + col]` work directly with no extra parentheses.
*   **`base@1[expr]`**: Single-byte indexing. Emits `movzx` / `mov byte` at byte offset `expr`.
*   **`scale`**: Supports `1`, `2`, `4`, or `8`.

> **v0.0.2 $\to$ v0.0.3 Migration Warning:** Pre-v0.0.3 syntax wrote `ptr@[i * 1]` (`* 2]`, `* 4]`, `* 8]`). In `v0.0.3`, `*` inside `[...]` is standard multiplication—so **`ptr@[i * 1]` silently indexes `(i * 1) * 8` bytes!** Always write `ptr@1[i]` (or `ptr@2[i]`, `ptr@4[i]`, `ptr@[i]`).

Always align data structures to power-of-two boundaries to address memory in a single cycle.

---

## Combining Refinements with SIB for Zero-Overhead Safety

In SINC, refinement types guarantee bounds safety at compile time. By defining `index:16` (`[0..16)`), when accessing a `:16@` handle the compiler proves bounds statically and emits the raw SIB instruction with zero runtime comparisons or jumps.

