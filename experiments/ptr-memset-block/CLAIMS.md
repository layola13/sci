# CLAIMS — PTR_MEMSET_BLOCK missing [END_MACRO] (muse 45880)

Defect: in `sa_std/core/ptr/ptr.sa`, `[MACRO] PTR_MEMSET_BLOCK`
(line 266 at base 5d148e5b) had no `[END_MACRO]`; the following
`PTR_MEMMOVE_BLOCK` definition sat inside its body. Sequential
macro scanners therefore never registered PTR_MEMSET_BLOCK
(asm collectMacros: overwritten by PTR_MEMMOVE_BLOCK; flattener:
nested [MACRO] inside a macro body), and the flattener never
registered PTR_MEMMOVE_BLOCK either.

Fix: one `[END_MACRO]` (plus blank line) after the `memset` body
line. No compiler change.

## Claim surface — each claim has a falsifiable probe

| # | Claim | Probe | Truth |
|---|-------|-------|-------|
| C1 | EXPAND PTR_MEMSET_BLOCK fills exactly %n bytes with %val | probes/p_memset_block.sa | exit 65, LLVM + asm legs |
| C2 | PTR_MEMSET_BLOCK does not write past %n | probes/p_memset_partial.sa | exit 64 (= 65+255 truncated), both legs |
| C3 | EXPAND PTR_MEMMOVE_BLOCK is registered again (was swallowed) | probes/p_memmove_block.sa | exit 66, both legs |
| C4 | Neighbour PTR_MEMCPY_BLOCK unchanged (control, passed pre-fix) | probes/p_memcpy_block.sa | exit 67, both legs |
| C5 | No other macro in ptr.sa is unbalanced/nested | run_probes.sh balance scan | [MACRO] count == [END_MACRO] count, no nesting |

Run: `bash experiments/ptr-memset-block/run_probes.sh` from the repo
root, with a `sa` built in this tree at zig-out/bin/sa (the binary
resolves sa_std relative to its build tree). Expected: TOTAL
pass=4 fail=0 and MACRO_BALANCE ok.

## Pre-fix readings (base 5d148e5b, same harness)

- p_memcpy_block: PASS asm=67 llvm=67 (control)
- p_memmove_block: FAIL asm=66 llvm=BUILDFAIL
  (UndefinedMacro trap 1060, EXPAND PTR_MEMMOVE_BLOCK)
- p_memset_block: FAIL asm=0 llvm=BUILDFAIL
  (InvalidMacroDefinitionContext trap 1001; asm silently dropped
  the EXPAND — silent mistranslation, exit 0 instead of 65)
- p_memset_partial: FAIL asm=0 llvm=BUILDFAIL

## Counterexample hunt (Hark self-check)

- Silent acceptance / mistranslation: asm leg p_memset_block
  exited 0 pre-fix (fill never happened, build rc=0). Post-fix 65.
- False rejection: LLVM leg rejected valid EXPAND PTR_MEMSET_BLOCK
  and EXPAND PTR_MEMMOVE_BLOCK pre-fix. Post-fix both build+run.
- Overrun: p_memset_partial checks the byte past %n stays 0xFF.
- Corpus hygiene: expected exits come from the memset/memmove/
  memcpy contracts in the ptr.sa comments, not from current
  behaviour; the memcpy control passed before the fix, so the
  harness itself is not tuned to the defect.
- Out of scope: asm backend @import blindness (EXPAND of an
  imported macro is dropped unless builtin-seeded) is a known
  separate gap; the asm leg therefore uses the flattened shape.
  C/JS/WASM routes not claimed.
