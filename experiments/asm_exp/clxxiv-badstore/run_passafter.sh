#!/bin/bash
# clxxiv pass-after harness: 16 probes, asm route vs LLVM truth.
# Run from the sci repo root: bash experiments/asm_exp/clxxiv-badstore/run_passafter.sh
# Requires a ReleaseFast `sa` at zig-out/bin/sa (build first: zig build -Doptimize=ReleaseFast).
set -u
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
P="$ROOT/experiments/asm_exp/clxxiv-badstore/probes"
OUT="$ROOT/experiments/asm_exp/clxxiv-badstore/passafter"
ZIGDIR="$(ls -d /media/vdb/sa-build-exe-matrix/toolchain-zig 2>/dev/null)"
[ -n "$ZIGDIR" ] && export PATH="$ZIGDIR:$PATH"
mkdir -p "$OUT"
export HOME="$OUT/home"
mkdir -p "$HOME"
cd "$P" || exit 1
pass=0; fail=0
for f in p_*.sa; do
  n="${f%.sa}"
  d="$OUT/$n"
  mkdir -p "$d"
  cp "$f" "$d/"
  (cd "$d" && "$SA" build-asm --asm-driver=system -o "$n.exe" "$n.sa" >build-asm.log 2>&1)
  brc=$?
  if [ $brc -eq 0 ]; then
    (cd "$d" && ./"$n.exe" >run-asm.log 2>&1); arc=$?
  else
    arc="BUILDFAIL"
  fi
  (cd "$d" && "$SA" build "$n.sa" -o "$n.llvm" >build-llvm.log 2>&1)
  lbrc=$?
  if [ $lbrc -eq 0 ]; then
    (cd "$d" && ./"$n.llvm" >run-llvm.log 2>&1); lrc=$?
  else
    lrc="BUILDFAIL"
  fi
  if [ "$arc" = "$lrc" ]; then verdict=PASS; pass=$((pass+1)); else verdict=FAIL; fail=$((fail+1)); fi
  echo "$verdict $n asm=$arc llvm=$lrc asmbuild_rc=$brc llvmbuild_rc=$lbrc"
done
echo "TOTAL pass=$pass fail=$fail"
