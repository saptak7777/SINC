# Chapter 8: Pointers & The `@` Sigil

A pointer in SINC is a 64-bit memory address. The `@` operator reads or writes bytes and 8-byte words at that address:

```sinc
fn exchange!(ptr, value) [
    // Read the current 64-bit integer from the pointer address
    current = ptr@;
    
    // Write the new value to the pointer address
    ptr@ = value;
    
    // Return the original value
    ret current;
]
```

Every value in SINC is a 64-bit word, so pointers are not special types. The postfix `@` sigil tells the compiler to treat the value as an address and emit a load or store instruction.

---

## The `@` Sigil and Postfix Dereferencing

The `@` sigil can be attached to any variable or expression:
*   **Base dereference (`ptr@`)**: Reads or writes the 8-byte word at the address in `ptr`.
*   **Word indexing (`ptr@[i]`)**: Reads or writes the `i`-th 8-byte word. SINC scales `i` by 8 automatically (`[ptr + i * 8]`).
*   **Scaled / Byte indexing (`ptr@1[i]`, `ptr@2[i]`, `ptr@4[i]`)**: Reads or writes 1-, 2-, or 4-byte strides using explicit scale prefix before `[` (`*` inside `[...]` is always normal multiplication!).
*   **Expression dereference (`(base + 8)@`)**: Dereferences a parenthesized address calculation.

When reading from a dereference (`val = ptr@;` or `val = ptr@[i];`), the compiler generates a load instruction. When assigning to it (`ptr@ = val;` or `ptr@[i] = val;`), the compiler generates a store instruction.

In function signatures, parameters holding base memory addresses are declared plainly (e.g. `fn process!(ptr, count)`). You dereference the pointer inside the function body using postfix `@` (`ptr@`), subscript indexing (`ptr@[i]`), or constant lenses (`ptr.LENS`).

### Expression Indexing Without Extra Parentheses

In `v0.0.3`, scale lives **before** the bracket (`@1[...]`, `@[...]` defaults to scale `8`), so full expressions work cleanly inside brackets with no outer `(...)` needed:

```sinc
// Expressions parse directly inside index brackets ('*' is always normal multiply):
val     = arr@[i + 1];
byte_v  = buf@1[row * 16 + col];
```

---

## Pointer Tiers: Refined `:N@` Handles vs. Raw Unbounded Pointers

Memory access in SINC operates in two distinct architectural tiers:

### Tier 1: Refined `:N@` Handles (Statically Bounds-Checked & Disjoint)
When a pointer is declared as a typed handle (`buf:64@`) and paired with a bounded index (`i:64`, `loop i:64 = 0 .. 64`, or interval arithmetic like `br:4 * 16 + c:16`), SINC activates static range refinement:
* Every load and store (`buf@[idx]`) is proven in `[0..N)` at compile time.
* If an index exceeds or cannot be proven to fit within `0 .. N - 1` (without `~`), the compiler rejects the program immediately with **Exit Code 15** (`Index Out Of Bounds`).
* `:N@` handles are non-aliasing (`FLAG_LINEAR_NO_ALIAS`): aliasing (`b = a;` or `f!(a, a)`) is rejected with **Exit Code 8** unless overridden with `~`.

### Tier 2: Raw Unbounded Pointers (Unchecked by Design, `!`-Only)
When memory is allocated dynamically via bump arenas (`arena_alloc_words!`) or OS `sys_mmap!` without a `:N@` annotation:
* Raw pointers represent low-level buffers (`tapes`, hash tables, machine code emitters) inside `!` functions.
* They permit arbitrary offset arithmetic and forging into `:N@` handles via `~` (`buf:64@ = arena~;`), setting `has_raw = 1` in `.safe v2`.
* Pure (`non-!`) functions cannot read or write raw pointers (**Exit Code 14**).
