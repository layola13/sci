# SEG105 gate verification record (independent verification)

Per the amended contract (AMEND-105.md), changing a gate assertion requires an
independent verification record. This is the initial record for the two SEG105
gate scripts. A future edit to any assertion in either script MUST append a new
entry below, verified by a party that did not make the assertion change.

## Assertions pinned by `tools/seg105_shape_gate.py`

1. Disassembler and readelf are pinned by **name and version**: GNU objdump
   2.42, GNU readelf 2.42. Mismatch is a hard failure.
2. Flag matrix is all-off / retpoline-only / CET-only; retpoline and CET are
   never combined.
3. `tests/seg105_wipe_probe.sa`: emitted asm contains `SA_WIPE_STORE` and
   `SA_WIPE_NONELIDABLE` under every matrix tier.
4. `tests/seg105_security_primitives.sa`: the ct_eq byte-dependent region
   (between `L_CT_EQ_*_BODY` and `L_CT_EQ_*_END`) has no conditional jump and
   contains `xorq`/`orq`; ct_select emits `cmovne ... # SA_CT_SELECT`.
5. For each of five representative indirect-dispatch files, retpoline-on
   output has zero `call *`/`jmp *` in both asm text and pinned `objdump -d`.
6. CET-on output carries `.note.gnu.property` with IBT.
7. User-target output has no deny-listed privileged instruction: swapgs,
   control/debug-register moves, rdmsr, wrmsr, vmx family, invlpg, hlt,
   lgdt, lidt, lldt, ltr.

## Assertions pinned by `tools/seg105_ct_timing.py` / `.c`

8. 1e6 samples per class after 10k warm-up; Welch t-test acceptance bound
   `|t| <= 4.5` for ct_eq (equal vs differing-first-byte) and for both
   ct_select shapes. Container result is reported, never a bare-metal verdict.
9. If cmov's `|t| > 4.5`, the script recommends the mask-arithmetic fallback
   (`CT_SELECT_MASK` / `x = ctsel_mask cond, a, b`).

## Initial verification (2026-12-09)

- Method: ran both scripts against the Phase-3-built `sa` at
  `/tmp/c105_install/bin/sa`; shape gate PASS, timing script rc=0 with the
  measured numbers recorded in RESULT-105.md. No assertion was changed after
  this verification.
- Hashes at verification time:
  - `tools/seg105_shape_gate.py` `sha256:9661f618f793d8298b5da8b5e2b4dde0c62396188587bfde78d11d320087ac30`
  - `tools/seg105_ct_timing.py` `sha256:7382a217e5b26d77647adde415d0240f498f763af5e0865fe30294655f38ab50`
  - `tools/seg105_ct_timing.c` `sha256:b651ea2fd6a6277a9e190322cf26ac980a4a31efb27d49bb0545e2d18e8d4653`
- Known skips: `tests/build_threshold_013/above_threshold.sa` does not assemble
  with `as` (pre-existing duplicate `TS_C0`/`TS_C1` symbols), so the objdump
  sub-check is skipped for that file; the asm-text indirect check still runs.

## Append-only change log

(None yet.)
