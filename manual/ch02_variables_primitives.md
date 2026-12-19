# Chapter 2: Variables & Primitives

Variables in SINC store 64-bit numbers in hardware registers and are scoped to the function or block where they are declared:

```sinc
fn main!() [
    count = 10;
    rate = 2;
    result = count * rate;
    ret result;
]
```

There are no type annotations. Every local variable is assigned by name and scoped to its function or block.

---

## The 64-Bit Word: SINC's Basic Value

SINC has **one basic value: the 64-bit integer word**.

Because SINC compiles directly to x86-64 machine code without a virtual machine or heavy runtime, every variable maps directly to:
1. One of the **10 general-purpose CPU registers** (`rcx`, `rdx`, `rbx`, `rsi`, `rdi`, `r8`, `r9`, `r13`, `r14`, `r15`), or
2. An 8-byte stack slot when all 10 registers are busy (keeping `rax` for return/scratch, `r10` and `r11` as scratch registers, `rsp`, `rbp`, and `r12` reserved, and **28** vector registers `zmm2..zmm29` available for loops — `zmm0`, `zmm1`, `zmm30`, and `zmm31` reserved).

All arithmetic operations (`+`, `-`, `*`, `/`) and bitwise operators (`&`, `|`, `^`, `<<`, `>>`) operate natively on 64-bit words using direct physical CPU instructions (`add`, `sub`, `imul`, `idiv`, `and`, `or`, `xor`, `shl`/`shlx`, `sar`/`sarx`).

---

## Constants (`const`)

SINC supports top-level global constants:

```sinc
const BUFFER_SIZE = 4096;
const TIMEOUT_SECS = 30;

fn get_buffer_limit() [
    ret BUFFER_SIZE;
]
```

Constants are defined at the top level of the file using the `const` keyword. They hold positive or negative 64-bit integer values resolved at compile time. SINC bakes constants directly into machine instructions as immediate numbers, eliminating memory lookups.

---

## Bounds, Disjoint Handles, and the `~` Override

In SINC `v0.0.3`, scalars are copied freely (`b = a;`), bounded scalars carry `[0..N)` interval refinements (`idx:64`), and bounded memory slices carry `:N@` handle capacity (`buf:64@`):
1. **Disjoint Handles (`:N@`)**: Passing or assigning a bounded handle normally guarantees alias-freedom (`b = a;` or `f!(a, a)` is rejected at compile time with Error `8`).
2. **Explicit Escape (`~`)**: Appending `~` inside a `!` function (`buf:64@ = arena~;`, `b = a~;`, `arr@[idx~]`) explicitly grants raw forging, aliasing, or unchecked indexing while setting `has_raw = 1` in the `.safe v2` certificate.
