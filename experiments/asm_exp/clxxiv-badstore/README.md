# clxxiv asm BadStore harness

17 probes for DEF-ASM-BADSTORE-SLAREDIS (muse 45293/45313) plus the
STR_PTR follow-up (muse 45652): a variable named like a keyword
(`store = tmp_1`, `br = 1`, ...) must be treated as an assignment, not
claimed by the line-leading keyword branch in `src/emit_x86/mod.zig`,
and `EXPAND SLICE_NEW` / `EXPAND STR_PTR` must resolve even though their
[MACRO] definitions live behind @import (p_str_ptr: asm exit 65 = LLVM;
before the builtin seeding both EXPANDs were dropped and it exited 0).

- `probes/p_*.sa`: 17 probes (12 original + p_store_r11break,
  p_store_imm_r11break, p_br, p_stack_alloc, p_str_ptr). The r11break
  probes insert a `call @noop()` between def and use so the roundtrip
  r11 cache cannot mask a missing slot (G1).
- `run_passafter.sh`: runs every probe through the asm route
  (`sa build-asm --asm-driver=system`) and the LLVM route (`sa build`) and
  requires the exit codes to be equal. Run from the repo root.
- `passafter/`: per-probe run dirs (generated, not committed).

Expected: 17/17 PASS on the fixed tree (ReleaseFast `sa` at
`zig-out/bin/sa`); on the unfixed base the asm route fails with BadStore /
BadWipe / BadOp / BadBranch, p_return_value exits 0 (silent
mistranslation) instead of 5, and p_str_ptr exits 0 instead of 65.
