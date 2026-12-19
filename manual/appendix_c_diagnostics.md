# Appendix C: Diagnostics & Exit Codes

SINC follows a **fail-fast architecture**: on any syntactic, purity, alias, bounds, or capacity violation, compilation halts immediately via `sys_exit!(code)`.

```bash
./bin/sinc main.sinc main.safe
echo $?
```

---

## Compiler Exit Code Reference Table (Verified Against `sinc/`)

| Exit Code | Diagnostic Category | Meaning / Constraint Violated | Triggering Source |
| :---: | :--- | :--- | :--- |
| **`1`** | **Const Syntax / Div-by-Zero** | Missing identifier after `const`, or constant division by `0`. | `sinc/sys/parser.sinc`, `sinc/pure/simplify.sinc` |
| **`2`** | **Decl Syntax Error** | Invalid `const`/`extern` token or missing `=` / `)` syntax. | `sinc/sys/parser.sinc` |
| **`3`** | **Block / Brace Error** | Missing closing `]` in block, or missing `;` after `const`/`extern`. | `sinc/sys/parser.sinc` |
| **`4`** | **Parameter / Const Value** | Malformed function parameter list (`)` / identifier missing) or missing const `;`. | `sinc/sys/parser.sinc` |
| **`5`** | **Purity Violation / Missing `ret` / `;`** | Pure `fn` calling `!` (or unknown) fn, `!` on `extern`, missing `;` (including missing `,` before bound `_ [`), or function missing `ret`. | `sinc/pure/parser_pratt.sinc`, `sinc/sys/parser.sinc` |
| **`6`** | **Redefinition / Arity Mismatch** | Duplicate function definition or call argument count mismatch. | `sinc/sys/parser.sinc`, `sinc/pure/parser_pratt.sinc` |
| **`7`** | **Expression / Statement Syntax** | Unexpected token in expression, invalid assignment LHS, malformed `pick` (`pick [ ... ]`, bare `pick _ [ ... ]`, empty value `pick v [ ]`, trailing `,`, arm after `_`), `@scale` missing `[`, or missing lens `const`. | `sinc/sys/parser.sinc`, `sinc/pure/parser_pratt.sinc` |
| **`8`** | **Handle Aliasing / Unbound Read** | Silent `:N@` alias (`b = a`, `b:N@ = a`, `f!(a, a)` without `~`) or reading undefined/out-of-scope variable (including missing `,` before unbound `_ [`). | `sinc/sys/parser.sinc`, `sinc/pure/parser_pratt.sinc`, `sinc/pure/parser_bindings.sinc` |
| **`10`** | **No Functions Defined** | Input program defines zero functions (`func_count < 1`). | `sinc/sys/entry.sinc` |
| **`11`** | **Function Table Overflow** | Program exceeds `1,024` function definitions. | `sinc/sys/entry.sinc` |
| **`12`** | **Code Buffer Overflow** | Compiled machine code exceeds `40 MB` ceiling (`code_len > 40000000`). | `sinc/sys/entry.sinc` |
| **`14`** | **Pure Memory / `~` / Value `pick` Violation** | Pure `fn` writing memory (`@[...] = val`), dereferencing raw pointer, using `~`, or unsafe/trapping override arm inside value `pick base [ val [ cond ] ]` (`eff >= 2`, unproven `/`, `~`, `fn!()`). | `sinc/pure/parser_pratt.sinc`, `sinc/sys/parser.sinc` |
| **`15`** | **Bounds / Handle Type Mismatch** | Out-of-bounds index/offset on `:N@`, capacity shrink/forging `:N@` without `~`, or forward-decl bound mismatch. | `sinc/pure/parser_pratt.sinc`, `sinc/sys/parser.sinc` |
| **`16`** | **Invalid Shift** | Shift amount $\ge 64$ detected during constant propagation. | `sinc/pure/simplify.sinc` |
| **`17`** | **Loop Bound Exceeded** | Loop iteration range exceeds the loop's declared `:N` upper bound. | `sinc/sys/parser.sinc` |
| **`20`** | **TRG Container Rejection** | Direct `sinc.elf` / `staff.elf` rejected invalid/non-TRG input (`Magic != 'T'`, bad flags, or script `!= 1`). | `sinc/sys/entry.sinc` |
| **`21`** | **TRG Encode Byte Error** | `bin/trg_encode` encountered unsupported source byte outside TRG alphabet. | `tools/trg_encode` |
| **`95`–`99`** | **Compiler Capacity Limits** | Allocator pool (`95`), vreg limit `>65534` (`96`), tape limit `>65534` (`97`), call/table cap (`98`), arena OOM (`99`). | `allocator.sinc`, `parser.sinc`, `parser_pratt.sinc` |

*(Note: `staff` returns `1` missing args, `2` file open/read fail, `3` missing artifact, `4` output fail, `5` duplicate/missing dep or tray overflow `>127` files. `packager_bin` returns `1` missing args, `2` bad `.safe`, `3` write open fail, `4` mmap fail, `5` write fail, `6` short read.)*

---

## Common Error Patterns & Fixes

### Error `5`: Purity Violations
```sinc
// FAILS with Exit Code 5:
fn compute(data) [
    sys_write!(1, data, 8); // Error 5: pure fn cannot call '!' function
    ret 0;
]

// FIX: Mark function impure with '!':
fn compute!(data) [
    sys_write!(1, data, 8);
    ret 0;
]
```

### Error `8`: Handle Aliasing (`b = a` or `f!(a, a)`)
```sinc
// FAILS with Exit Code 8:
fn bad_alias!(arena) [
    buf:64@ = arena~;
    alias = buf;        // Error 8: unannotated :N@ alias
    ret alias@[0];
]

// FIX: Keep handles disjoint, or explicitly opt in with '~' (sets has_raw = 1):
fn explicit_alias!(arena) [
    buf:64@ = arena~;
    alias = buf~;       // OK: explicit override
    ret alias@[0];
]
```

### Error `14`: Pure `~` or Raw Pointer Access
```sinc
// FAILS with Exit Code 14:
fn bad_pure(ptr) [
    ret ptr@;           // Error 14: raw unbounded dereference inside pure fn
]

// FIX: Use a bounded ':N@' handle for safe pure reads, or mark '!':
fn safe_read(buf:64@, idx:64) [
    ret buf@[idx];      // OK: pure function reading bounded handle
]
```

### Error `15`: Compile-Time Bounds / Handle Mismatch
```sinc
// FAILS with Exit Code 15:
fn get_entry(index:100, buf:64@) [
    ret buf@[index];    // Error 15: [0..100) exceeds :64@ capacity
]

// FIX: Align index bound with handle capacity:
fn get_entry(index:64, buf:64@) [
    ret buf@[index];    // Proven safe: 0 runtime checks needed
]
```
