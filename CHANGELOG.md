# Changelog

## v0.0.3

### Breaking Changes (`v0.0.2` → `v0.0.3`)
* **Scale-Before-Bracket Indexing (`@1[i]`):** Replaced `ptr@[i * scale]` with prefix scaling (`ptr@1[i]`, `ptr@2[i]`, `ptr@4[i]`, `ptr@[i]`).
  * **Migration Warning:** Writing `ptr@[i * 1]` (`* 2]`, `* 4]`, `* 8]`) in `v0.0.3` treats `*` as ordinary arithmetic inside `[...]` and silently indexes **`(i * 1) * 8` bytes**. Always update byte/sub-word accesses to `@1[...]` / `@2[...]` / `@4[...]`.
* **Removed `raw [...]` & Move-Once Borrowing (`p~:N@`):** Replaced affine move-once ownership and `raw [...]` blocks with **2-rule `:N@` handle disjointness** (`b = a`, `b:N@ = a`, and `f!(a, a)` fail compile-time with Exit `8`) and **Unified postfix `~`** (allowed only in `!` functions; sets `has_raw = 1` in `.safe v2`).
* **Paren-Free `loop` & Immutable Entry Bounds:** Removed outer parentheses from `loop` headers (`loop i:N = start .. end [ ... ]`). Both `start` and `end` bounds are evaluated and frozen once upon loop entry (`ctx@[17]` SSOT).
* **7 Keywords:** Deleted the `raw` keyword (`const`, `extern`, `fn`, `if`, `else`, `loop`, `ret`).

### Improvements & Architecture (`v0.0.3`)
* **Pure `:N@` Reads & Bracket Expressions:** Pure (`non-!`) functions can read proven-safe `:N@` handles and call `EFFECT_READ` (`<= 1`) helpers; arbitrary expressions (`buf@[br * 16 + c]`, `buf@1[i + 1]`) parse directly inside brackets with `+`, `*`, `&` interval propagation.
* **Unified `.safe v2` Certificate Layout:** Aligned `ctx@[7]`, `func_desc@[12]`, and `safe_header@[4]` (`eff` `0..7`, `has_raw` `8`, `alias` `16..23`) with compiler-only bits in `24..25`.
* **Compiler Distillation & Footprint:** Deleted hot-path `LEX_LINE` tracking, unified `ctx@[20]` entry clears, distilled `x86_64.sinc`, and enforced Rule 15 across `sinc/` — shrinking `sinc/` from **`3,705` → `3,538` LOC** (`-167` LOC), `bin/sinc.safe` to **`72,121` bytes**, and `bin/sinc.elf` to **`72,953` bytes**, with all documentation synced (`manual/`, `README.md`, `sinc/README.md`).

## v0.0.2
* Initial `.safe v2` capability certificates, MTLC `1:1` SMT multicore runtime, and Trinity edge hardening (`6d62c29`).

