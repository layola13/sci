# CENSUS-105 — asm target hardening, Phase 1 (report only)

Base: `dc3d3526`, branch `asmharden-105`. Method: emit GNU-as with
`asm_emit_cli.zig` (the tree-local emitter driver; imports are resolved by
`collectImportedMacros`) built as `/tmp/asm_emit105`. No behaviour changed in
this phase. Corpus for section 4: `tests/**/*.sa` (724 files under 200 kB; a
deterministic 1-in-6 sample = 121 files, 120 emitted, 1 rejected) plus the
three named indirect-dispatch fixtures.

---

## 1. select / ternary / min / max lowering in the x86 emitter

**Finding: none of these constructs uses `cmov`. All value-selection shapes in
this emitter are branches (`jcc` + `jmp` + a merge slot).** `grep -rn "cmov"
src/` returns zero hits in the entire compiler tree.

The *comparison* itself is branchless: `emitBinary` (`src/emit_x86/mod.zig:2425`,
comparison arm at `:2514-2526`) emits `cmpq …; setcc %al; movzbq %al, %rax`.
The *selection on* that boolean is a branch: `emitFunctionBody`
(`src/emit_x86/mod.zig:4252-4270`, `isBranch(line)` arm) emits
`testq/cmpq $0; jne T; jmp F`. A `c = cmp a,b; br c -> T,F` pair is fused
(SEG94) into `cmpq; jcc T; jmp F` at `src/emit_x86/mod.zig:4754-4796`, still a
branch. There is no cmov-based lowering path anywhere.

| Construct | Definition site | Shape | Emitted evidence |
|---|---|---|---|
| ternary `cond ? a : b` | `[MACRO] SELECT` in `sa_std/control.sal:27-36` and the mirror `sa_std/core/control/control.sal:27-36`; defined as `br cond -> L_SELECT_T, L_SELECT_F`, each arm `%out = add a/b, 0`, merge label | **branch** (`jne`/`jmp` + two `add` arms + merge store) | `tests/control_macros_fixture.sa` `EXPAND SELECT s1, cs, 100, 200` → `src/emit_x86/mod.zig:4252` arm. Excerpt below. |
| `min` (unsigned u64) | `[MACRO] MATH_MIN_U64` / alias `MATH_MIN` in `sa_std/core/num/math.sa:33-45`; `br take_lhs -> L_MATH_MIN_LHS, L_MATH_MIN_RHS` | **branch** | `/tmp/c105_minmax.sa` `EXPAND MATH_MIN_U64 mn, a, b`. Excerpt below. |
| `max` (unsigned u64) | `[MACRO] MATH_MAX_U64` / alias `MATH_MAX` in `sa_std/core/num/math.sa:53-65`; same `br` shape | **branch** | same file. Excerpt below. |
| signed/other `min`/`max` | `sa_std/core/num/num.sa:475-483, 543-551, 611-619, 679-687, 747-755, 799-807, …` (`NONZERO_*_MIN/MAX`) all expand to `MATH_MIN_U64` / `MATH_MAX_U64` | **branch** (inherited) | — |
| atomic `min`/`max` | `atomic_rmw_{min,max,umin,umax}` in `src/emit_x86/mod.zig:4464-4500` (`emitFunctionBody`, `atomic_rmw_` arm) — `cmpq; jle/jge/jbe/jae; lock cmpxchgq; jne retry; jmp done` | **branch** (retry loop) | `src/emit_x86/mod.zig:5760` test `emits atomic min/max as a locked cmpxchg retry loop`. |

Emitted examples (verbatim from the emitter CLI, default options so no peephole
folding; `L_…_%i` is the SLA-frontend hygiene token which `sa build-exe`
renumbers, the `%i` literal here comes from expanding the macro without the SLA
frontend):

```
# SELECT, from tests/control_macros_fixture.sa
    cmpq $0, %rax
    jne main_SELECT_2_L_SELECT_T_s1
    jmp main_SELECT_2_L_SELECT_F_s1
main_SELECT_2_L_SELECT_T_s1:
    movq $100, %rax
    movq $0, %rcx
    addq %rcx, %rax
    movq %rax, -64(%rbp)
    jmp main_SELECT_2_L_SELECT_END_s1
main_SELECT_2_L_SELECT_F_s1:
    movq $200, %rax
    movq $0, %rcx
    addq %rcx, %rax
    movq %rax, -64(%rbp)
main_SELECT_2_L_SELECT_END_s1:
```

```
# MATH_MIN_U64, from /tmp/c105_minmax.sa
    jne main_MATH_MIN_U64_0_L_MATH_MIN_LHS_%i
    jmp main_MATH_MIN_U64_0_L_MATH_MIN_RHS_%i
main_MATH_MIN_U64_0_L_MATH_MIN_LHS_%i:
    movq -8(%rbp), %rax       # lhs
    movq $0, %rcx
    addq %rcx, %rax
    movq %rax, -32(%rbp)
    jmp main_MATH_MIN_U64_0_L_MATH_MIN_END_%i
main_MATH_MIN_U64_0_L_MATH_MIN_RHS_%i:
    movq -16(%rbp), %rax      # rhs
    movq $0, %rcx
    addq %rcx, %rax
    movq %rax, -32(%rbp)
main_MATH_MIN_U64_0_L_MATH_MIN_END_%i:
```

`MATH_MAX_U64` emits the identical shape with `L_MATH_MAX_LHS/RHS/END` labels.
Note for the hardening package: these selection branches are on public values
in current std callers; they are the shape to avoid if a secret ever drives a
SELECT/MIN/MAX. `ct_select` (Phase 2) therefore gets a **new** cmov-based
lowering rather than reusing SELECT.

---

## 2. Standard-library compare functions: early exit on first differing byte/element

All of the following **exit early** — the loop branches out on the first
mismatch; none is constant-time. There is no SA-level `memcmp` that accumulates
a difference over the full length.

| Function | File / shape | Early-exit shape |
|---|---|---|
| `STR_EQ` | `sa_std/string/string/string.sa:5650-5709` — byte-at-a-time loop over two slices | `bytes_eq = eq left_byte, right_byte; … br bytes_eq -> L_STR_EQ_NEXT, L_STR_EQ_FALSE` (`:5670-5675`). Length mismatch also exits at `:5658`. |
| `STR_CMP` | `sa_std/string/string/string.sa:5711-5790` — byte-at-a-time ordered compare | `ult` → `br less -> L_STR_CMP_LESS_LOOP` and `ugt` → `br greater -> L_STR_CMP_GREATER_LOOP` (`:5734-5740`) at the first differing byte. |
| `STRING_BUF_EQ_STR`, `STR_EQ_STRING_BUF`, `STRING_BUF_EQ_STRING` | `sa_std/string/string/string.sa:813,825,833` — thin wrappers over `STR_EQ` | inherit `STR_EQ` early exit. |
| `STRING_BUF_CMP_STR`, `STR_CMP_STRING_BUF`, `STRING_BUF_CMP_STRING` | `sa_std/string/string/string.sa:881,887,893` — wrappers over `STR_CMP` | inherit `STR_CMP` early exit. |
| `STR_EQ_IGNORE_ASCII_CASE` | `sa_std/string/string/string.sa:11257-11267` → `@sa_str_eq_ignore_ascii_case` in `src/runtime/sa_std/str.zig:20-24`, which calls `std.ascii.eqlIgnoreCase` | Zig runtime `eqlIgnoreCase` exits at first non-equal pair after `if (left.len != right.len) return 0`. |
| `STRING_EQ` / `STRING_NEQ` | `sa_std/string/string/string.sa:12225-12240` → `@sa_string_index_of` in `src/runtime/sa_std/string.zig:22-32`, which uses `std.mem.eql` per candidate and `return i` on the first hit | position-dependent early exit (both on needle-location and on first mismatching byte). |
| `SLICE_EQ_U64` | `sa_std/core/slice/slice.sa:891-967` — 8-byte word loop | `values_match = eq left_value, right_value; br values_match -> L_SLICE_EQ_NEXT, L_SLICE_EQ_FALSE_LOOP` (`:912-913`). |
| `SLICE_EQ` / `SLICE_NE` | `sa_std/core/slice/slice.sa:969,975` — aliases over `SLICE_EQ_U64` | inherit early exit. |
| `SLICE_CMP_U64` / `SLICE_CMP` | `sa_std/core/slice/slice.sa:984,1105` — word loop | `br` out at first differing word (same pattern as `STR_CMP`). |
| `ASCII_SLICE_EQ_IGNORE_CASE` | `sa_std/core/types/ascii.sa:355-425` — byte loop | `br __ascii_eq -> L_ASCII_SLICE_EQ_NEXT, L_ASCII_SLICE_EQ_FALSE_BYTE` (`:381`). |
| `ITER_EQ*` / `ITER_CMP*` | `sa_std/core/iter/iter.sa:2402-2761` | loop over elements, `br` out on first mismatch (early exit by construction). |

Exception worth recording (already constant-time, but **not reachable as an SA
intrinsic** — it is an extern runtime export): `sa_crypto_timing_safe_equal` in
`src/runtime/sa_crypto.zig:349-357` uses `diff |= x ^ y` over all bytes and one
final `diff == 0` test. Phase 2 adds the SA-level `ct_eq` spelling.

---

## 3. Secret-indexed table lookups in sa_std

Candidate directories (a byte/value from input data selects a table entry; if
that input is a secret in crypto use, the load address is secret-dependent):

- **`sa_std/encoding/json_dom_sa.sa` / `json_dom_sa.sla` — NOT clean.**
  - `JSON_ESC_LUT` (256-byte) declared `sa_std/encoding/json_dom_sa.sa:28`,
    indexed by an input byte via `EXPAND PTR_BYTE_AT` then `JSON_ESC_LUT[e]`
    at `sa_std/encoding/json_dom_sa.sla:301` (escape classification).
  - `JSON_HEX_LUT` (256-byte) declared `sa_std/encoding/json_dom_sa.sa:29`,
    indexed by input bytes at `json_dom_sa.sla:245`, `:252-255` (4-hex decode)
    and `:307-310`, `:319-322` (inside `\u` escapes).
  - SA-side index sites: `json_dom_sa.sa:122-185` (`hex_lut = &JSON_HEX_LUT`,
    `PTR_BYTE_AT d8, hex_lut, c64` etc.). These are parsing input bytes; a
    secret-bearing JSON string would make the LUT index secret-dependent.
- **x86 emitter's built-in JSON LUTs — NOT clean.** `src/emit_x86/mod.zig:5174-5214`
  emits `__sa_json_esc_lut`, `__sa_json_hex_lut`, `__sa_json_low_lut`,
  `__sa_json_high_lut`, `__sa_json_tag_lut`; indexed by scanned input bytes in
  `PTR_SCAN_JSON_STR` (`:3597`, `:3611`, `:3752-3764`). The AVX2 scanner indexes
  nibble LUTs with `vpshufb` on input bytes (`:3694`). Relevant when a secret is
  embedded in JSON text; not used by crypto code paths today.
- **`std.base64` via `src/runtime/sa_crypto.zig:365-392` — candidate.** Zig's
  `url_safe_no_pad` Decoder uses a 256-entry decode table indexed by each input
  byte. `sa_base64url_decode` is applied to key blobs / tokens in
  `sa_std/crypto/*` use (e.g. `sa_std/crypto/ssh.sai:27`), so this is the most
  likely real secret-indexed lookup in the crypto stack. Out of scope for this
  package (SA2 / runtime hardening), recorded for the follow-up.

Clean directories, stated plainly:

- **`sa_std/crypto/` is clean at the SA source level** — no SA-array or LUT is
  indexed by a data byte; primitives are `@extern` into the Zig runtime
  (`sa_std/crypto/prelude.sa`, `crypto.sai`, `ssh.sai`).
- **`sa_std/hash.sa` is clean** — no table lookups (grep for `load`/`table`/
  `lut` returns no lookup body).
- **`sa_std/encoding/base64.sai` is clean at the SA level** — declarations
  only; the table lives in the Zig runtime (see candidate above).

---

## 4. Indirect call and jump inventory

Emitter inventory first: **the only indirect-branch emission site in the whole
x86 backend is `emitIndirectCall` at `src/emit_x86/mod.zig:2682-2702`, which
always emits `call *%r10`. There is no `jmp_indirect` construct and no `jmp *`
emission path.**

Corpus sample: 121 `tests/**/*.sa` files, 120 emitted (the one rejection is
`tests/k_fixtures/k1_bad_line.sa`, a deliberate bad-line fixture); **20
`call *%r10` sites and 0 `jmp *` sites** across the sample. All
sites come from SA `call_indirect <target>(…)` instructions:

| File | Sites | Source classification |
|---|---|---|
| `tests/build_threshold_013/above_threshold.sa` | 6 | vtable-style dispatch — `call_indirect r10(rt, r8, self, r7)` where `r10` = `load (load self+8)` (trait-object fat pointer + vtable slot). |
| `tests/rust_core_unit.sa` | 3 | vtable-style dispatch from `vtable { … }` consts `TEST_TRAIT_OBJECT_VT` / `TEST_WAKER_VT` (`:13-14`); emitted `movq -8(%rbp),%r10; addq $8,%r10; movq (%r10),%rax; movq (%rax),%r10; call *%r10`. |
| `tests/unit_framework/support/index.sa` | 11 | mixed: vtable dispatch (`draw_fn`, `a_fn`/`b_fn`, `wake_fn`), plain function-pointer/callback invocation (`invoke(value)`, `call_slot(1)`, `fn(5)`, `fn(value)`). |

Targeted additions: `demos/rosetta/07_trait_vtable/main.sa` 1 site (`call_indirect
draw_fn`, vtable load); `demos/rosetta/08_closures/main.sa` 0;
`tests/task_spawn_vtable_entry_unit.sa` 0. `jmp *`: 0 in every emitted file
sampled.

**Phase 3 consequences:** retpoline has exactly one emission point to rewrite
(`call *%r10` in `emitIndirectCall`); there are no indirect jumps to cover. CET
`endbr64` needs to be placed at the function entries that these sites target —
the vtable const declarations (`vtable { call = @name }` / `vtable { draw = @name }`
/ `vtable { clone = …, wake = …, drop = … }`) are the authoritative indirectly
reachable set in the corpus; `@export`ed functions are treated as indirectly
reachable conservatively.
