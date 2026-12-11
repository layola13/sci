#!/bin/bash
# Differential ISA-cap gate for the LLVM shim (muse 48081).
# Env: SA_BASE (pre-fix sa), SA_NEW (patched sa), WORK (scratch dir).
# Run from the repo root so sa_std imports resolve. zig must be on PATH.
set -u
WORK=${WORK:?} SA_BASE=${SA_BASE:?} SA_NEW=${SA_NEW:?}
mkdir -p "$WORK"
PROBE=experiments/llvm-shim-isa-48081/probe.sa
gate() {
  objdump -d "$1" > "$WORK/gate.dump" 2>/dev/null
  local z e k y
  z=$(grep -c "%zmm" "$WORK/gate.dump" || true)
  e=$(grep -cP ":\t62 [0-9a-f]{2} " "$WORK/gate.dump" || true)
  k=$(grep -cE "\{k[0-7]|%k[0-7][,)]" "$WORK/gate.dump" || true)
  y=$(grep -c "%ymm" "$WORK/gate.dump" || true)
  echo "GATE $2 zmm=$z evex=$e kmask=$k ymm=$y"
  [ "$z" = 0 ] && [ "$e" = 0 ] && [ "$k" = 0 ]
}
fail=0
"$SA_BASE" build-obj "$PROBE" --release-fast --no-incremental -o "$WORK/probe-base.o"; echo "BASE_BUILD_RC=$?"
gate "$WORK/probe-base.o" base; echo "BASE_GATE_RC=$? (expect 1 on an AVX512 host)"
"$SA_NEW" build-obj "$PROBE" --release-fast --no-incremental -o "$WORK/probe-new.o"; echo "NEW_BUILD_RC=$?"
gate "$WORK/probe-new.o" new || fail=1; echo "NEW_GATE_RC=$? (expect 0)"
"$SA_NEW" build-obj "$PROBE" --release-fast --no-incremental --target x86_64-linux-gnu -o "$WORK/probe-new-x86_64.o"; echo "NEW_X86_64_BUILD_RC=$?"
gate "$WORK/probe-new-x86_64.o" new-x86_64 || fail=1; echo "NEW_X86_64_GATE_RC=$? (expect 0)"
"$SA_NEW" build-obj "$PROBE" --release-fast --no-incremental --target aarch64-linux-gnu -o "$WORK/probe-new-aarch64.o"; echo "NEW_AARCH64_BUILD_RC=$? (expect 0, no false rejection)"
file "$WORK/probe-new-aarch64.o"
echo "OVERALL_FAIL=$fail"
