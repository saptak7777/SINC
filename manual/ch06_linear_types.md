# Chapter 6: Disjoint Handles & The (`~`) Escape Hatch

> **v0.0.3 Note:** SINC `v0.0.3` replaced move-once linear borrowing (`~` borrow) with **2-rule `:N@` handle disjointness** and the explicit **`~` unsafe escape override** (stamping `has_raw = 1` in `.safe v2`). The filename `ch06_linear_types.md` is preserved for stable manual links.

In SINC, plain scalars copy freely (`b = a;`), while bounded memory handles (`:N@`) are statically guaranteed **non-aliasing (disjoint)** with zero move-once boilerplate or borrow ceremonies:

```sinc
fn clear_first!(buf:64@) [
    buf@[0] = 0;
    ret 0;
]

fn process!(buf:64@) [
    clear_first!(buf); // Passed normally without '~'; stays valid below
    clear_first!(buf); // Can reuse buf cleanly across sequential calls
    ret buf@[0];
]
```

Because `buf` is a typed `:64@` handle and cannot silently share an alias with any other parameter or local, the optimizer marks every load/store with `FLAG_LINEAR_NO_ALIAS` for fearless LICM and AVX-512 vectorization.

---

## 1. Two-Rule Handle Disjointness (Compile Error `8`)

To keep two `:N@` handles from silently aliasing the same memory region, the compiler rejects unannotated aliasing at compile time with **Exit Code `8`**:

1. **No Unannotated Handle Assignment Alias (`b = a` or `b:N@ = a`):**
   ```sinc
   fn bad_assign!(a:64@) [
       b = a; // Compile Error 8: silent handle alias rejected
       ret b@[0];
   ]
   ```
2. **No Duplicate Handle Call Arguments (`f!(a, a)`):**
   ```sinc
   fn swap_first!(x:64@, y:64@) [
       tmp = x@[0];
       x@[0] = y@[0];
       y@[0] = tmp;
       ret 0;
   ]

   fn caller!(buf:64@) [
       swap_first!(buf, buf); // Compile Error 8: same handle passed twice
       ret 0;
   ]
   ```

*(Polymorphic untyped dispatchers like `mtlc_run!(hdr, out, in0)` also enforce this duplicate-handle Exit `8` check cleanly when passed `(p, p)`.)*

---

## 2. Unified `~` Override (`has_raw = 1`)

When systems code legitimately needs to forge a typed handle from raw memory, create a deliberate alias, or bypass a static bounds check, suffix the expression with **`~`** inside an impure (`!`) function:

* **Allowed only in `!` functions:** Using `~` inside a pure `fn` is rejected with **Compile Error `14`**.
* **Sets `has_raw = 1`:** Any function using `~` stamps `has_raw = 1` in its `.safe v2` capability certificate (disallowing pure-worker certifiers like `mtlc`).

### The 4 Uses of `~`

| Pattern | Meaning | Notes |
| :--- | :--- | :--- |
| `buf:64@ = arena~;` | **Forge `:N@` handle** from raw int/arena/mmap | Required (`Exit 15` without `~`) |
| `b = a~;` / `b:64@ = a~;` | **Explicit handle alias** | Clears the `Exit 8` alias error intentionally |
| `swap_first!(buf~, buf~);` | **Explicit duplicate handle arg** | Bypasses call-site duplicate check (`Exit 8`) |
| `arr@[idx~]` / `buf~.FIELD` | **Unchecked index / offset override** | Skips `Exit 15` check and clears `FLAG_SAFE_SPEC` |

```sinc
fn run_disjoint!(arena) [
    // Forge two disjoint bounded slabs from a host-provided arena pointer
    a:64@ = arena~;
    b:64@ = (arena + 512)~;

    loop i:64 = 0 .. 64 [
        a@[i] = i;
        b@[i] = i * 2;
    ]

    swap_first!(a, b); // Disjoint handles: passes cleanly without '~'
    ret a@[0] + b@[0];
]
```
