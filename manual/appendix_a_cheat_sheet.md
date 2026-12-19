# Appendix A: SINC Cheat Sheet

Quick reference for SINC `v0.0.4` syntax, sigils, flags, and STAFF workspace conventions.

---

## The Sigils Table

`!`, `:N`, and `:N@` pack directly into identifier token flags in [lexer.sinc](file:///home/saptak/Projects/SINC/sinc/data/lexer.sinc), while `@` (`126`), `~` (`124`), and `.` (`253`) are parsed as postfix operators in [parser_pratt.sinc](file:///home/saptak/Projects/SINC/sinc/pure/parser_pratt.sinc).

| Sigil / Syntax | Example Usage | Compiler Representation | Description |
| :--- | :--- | :--- | :--- |
| **`!`** (Ident Suffix) | `fn print!(msg)` | Clears `FLAG_PURE` (`bit 1`) | Marks a function as impure (allowed to write memory, call `!` / `extern` functions, or use `~`). |
| **`~`** (Postfix Op) | `a:64@ = arena~;`, `arr@[i~]` | Stamps `has_raw = 1` (`ctx@[7] \| 256`) | Explicit unsafe escape (`!` functions only): forges `:N@` handles, authorizes handle aliasing, or skips static bounds checks. |
| **`@`** (Postfix / Handle) | `p@`, `p@[i + 1]`, `p@1[i]`, `p:64@` | `T_AT` (`126`) / `FLAG_HANDLE` (`bit 2`) | Postfix word/scaled dereference (`@` scale `8`, `@1/@2/@4` scale) or `:N@` disjoint capacity handle annotation. |
| **`:`** (Ident Bound) | `idx:16`, `buf:64@` | Packed bound (`bits 32..63`) | Attaches half-open `[0..N)` interval refinement (`idx:16`) or handle capacity (`buf:64@`). |

*(Loop vectorization into 8-lane 512-bit AVX-512 ZMM instructions is automatic in `vectorizer.sinc` on bounded loops; no explicit vector sigil is used.)*

---

## Single Source of Truth (SSOT) Token Flag Packing (`TOK_FLAGS`)

When [lexer.sinc](file:///home/saptak/Projects/SINC/sinc/data/lexer.sinc) reads an identifier, it packs flags and bounds into `TOK_FLAGS`:

```text
  Bits 63..32                               Bits 31..4     Bit 3       Bit 2        Bit 1     Bit 0
+-----------------------------------------+--------------+-----------+------------+---------+---------+
|             REFINEMENT BOUND            |   (Unused)   | FLAG_WILD | FLAG_HANDLE|  PURE   | (Unused)|
+-----------------------------------------+--------------+-----------+------------+---------+---------+
```

* **`FLAG_PURE` (`1 << 1`)**: Set by default; cleared if identifier ends with `!`.
* **`FLAG_HANDLE` (`1 << 2`)**: Set when `:N` is followed immediately by `@` (e.g. `buf:64@`).
* **`FLAG_WILD` (`1 << 3`)**: Set on single-byte identifier `_` for fallback arms inside `pick` (`_` remains an `IDENT` so `_ = expr;` discards stay valid).
* **`BOUND` (Bits `32..63`)**: Integer limit `N` from `:N` or `:N@`.

---

## Refinement Constraints

Refinement constraints prove index bounds statically via half-open `[lo..hi)` intervals:

```sinc
fn process(index:16, buf:16@) [
    // buf has capacity 16 (indices 0..15).
    // index has interval [0..16), proven < 16 at compile time.
    ret buf@[index]; // ZERO runtime bounds checks!
]
```

### Compiler Rules for `[lo..hi)` Intervals:
1. **Non-Negative Constants**: Integer literals `0 <= k < 268435455` carry exact singleton `[k..k+1)`. Negative literals carry unrefined `0`.
2. **Refined Params**: `x:N` carries `[0..N)`; `buf:N@` carries capacity `N` with `META_HANDLE`.
3. **Loop Indices**: `loop i = start .. end` refines `i` inside the body to `[start..end)` (or `[0..N)` when capped with `loop i:N = ...`), freezing both `start` and `end` on loop entry.
4. **Interval Arithmetic**: `+`, `*`, and `&` propagate exact half-open `[lo..hi)` ranges directly inside `@[...]`.
5. **Out-of-Bounds / Unproven Rejection**: Unproven or out-of-bounds access on `:N@` fails fast with Exit `15` unless explicitly overridden via `~` in a `!` function.

---

## STAFF CLI & Triad Quick Reference

### The Universal Triad Layout
```text
project/
├── build.staff         # Project manifest
├── data/               # Constants, lenses, data structures
├── pure/               # Pure / read-only functions (fn)
└── sys/                # Impure effects (fn ...!), entry.sinc (fn main!())
```

### Project Manifest (`build.staff`)
```text
artifact app_name []

deps [
    steel/sys/sys.sinc;
    steel/sys/arena.sinc;
]
```

### STAFF CLI Workflow
* `./bin/staff <manifest.staff> <output.safe>` — Compiles manifest sources directly into a standalone `.safe` machine code payload.
* `./bin/packager_bin <output.safe> <output.elf>` — Packages `.safe` into a zero-dependency Linux ELF executable.
