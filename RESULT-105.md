# RESULT-105 — asm target hardening package (segment 105)

Base: `dc3d3526`, branch `asmharden-105` (no push; landing is main-session).
Standing rules in force: no silent degradation (unsupported backend primitives
must reject with a located diagnostic), six cache surfaces cleared before
trusting compiler-change results, four-part test discipline (rc / output /
failure-name-set / dual-backend), targeted tests only, every new op/intrinsic
gets a minimal corpus case that fails or is rejected on base.

## Verification harness (built once, reused)

```
cd <tree>
zig build-exe asm_emit_cli.zig -femit-bin=/tmp/asm_emit105
/tmp/asm_emit105 <input.sa> <output.asm>
```

`asm_emit_cli.zig` resolves `EXPAND` macro definitions from the `@import`
graph before calling `emit_x86.emitSourceEx`, so the emitted text is the real
backend shape with the default (off) peephole options.

## Phase 1 — Censuses (report only)

Built: `CENSUS-105.md` (committed in this phase). No compiler behaviour changed.

Evidence commands:

- `grep -rn cmov src/` → zero hits (no cmov-based lowering exists in the tree).
- `zig run asm_emit_cli.zig -- tests/control_macros_fixture.sa /tmp/c105_control.s`
  → rc 0; `L_SELECT_T/F/END` excerpt shows `jne`/`jmp` + two `add` arms.
- `EXPAND MATH_MIN_U64` / `MATH_MAX_U64` fixture →
  `/tmp/c105_minmax.s`, `L_MATH_MIN_LHS/RHS/END` and `L_MATH_MAX_*` excerpts
  show `jne`/`jmp` + two `add` arms.
- Std compares: source reads at `sa_std/string/string/string.sa:5650,5711`,
  `sa_std/core/slice/slice.sa:891,984`, `sa_std/core/types/ascii.sa:355`,
  `src/runtime/sa_std/str.zig:20`, `src/runtime/sa_std/string.zig:22`.
- LUT census: `sa_std/encoding/json_dom_sa.sa:28-29`, `json_dom_sa.sla:245,252-255,301,307-322`,
  `src/emit_x86/mod.zig:3597,3611,3752-3764,5174-5214`,
  `src/runtime/sa_crypto.zig:365-392`. `sa_std/crypto/` and `sa_std/hash.sa`
  are clean at SA source level.
- Indirect inventory: emit 121 sampled `tests/**/*.sa` files (120 emitted,
  `tests/k_fixtures/k1_bad_line.sa` intentionally rejected); tally with
  `grep -nE '(call|jmp)[[:space:]]+\*'` → 20 `call *%r10`, 0 `jmp *`.
  Sole emitter source: `emitIndirectCall` at `src/emit_x86/mod.zig:2682-2702`.

Full details and emitted excerpts: `CENSUS-105.md`.

Residual gaps from Phase 1 (carried forward, not fixed here): every
select/min/max lowering is branch-based; every std byte/word compare exits on
first mismatch; JSON/hex/base64 LUTs are indexed by input bytes; indirect calls
all lower to bare `call *%r10`.
