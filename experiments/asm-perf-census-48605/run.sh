#!/bin/bash
# asm perf census 48605: hosted asm route vs LLVM truth, exit-code differential.
# Run from sci repo root: bash experiments/asm-perf-census-48605/run.sh
# Requires ReleaseFast sa at zig-out/bin/sa.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
P="$ROOT/experiments/asm-perf-census-48605/probes"
OUT="$ROOT/experiments/asm-perf-census-48605/out"
ZIGDIR="/media/vdb/sa-build-exe-matrix/toolchain-zig"
[ -d "$ZIGDIR" ] && export PATH="$ZIGDIR:$PATH"
mkdir -p "$OUT"
export HOME="$OUT/home"; mkdir -p "$HOME"
cd "$P" || exit 1
pass=0; fail=0
for f in p*.sa; do
  n="${f%.sa}"; d="$OUT/$n"; mkdir -p "$d"; cp "$f" "$d/"
  (cd "$d" && timeout 120 "$SA" build-asm --asm-driver=hosted -o "$n.exe" "$n.sa" >build-asm.log 2>&1); brc=$?
  if [ $brc -eq 0 ]; then (cd "$d" && timeout 10 ./"$n.exe" >run-asm.log 2>&1); arc=$?; else arc="BUILDFAIL"; fi
  (cd "$d" && timeout 180 "$SA" build "$n.sa" -o "$n.llvm" >build-llvm.log 2>&1); lbrc=$?
  if [ $lbrc -eq 0 ]; then (cd "$d" && timeout 10 ./"$n.llvm" >run-llvm.log 2>&1); lrc=$?; else lrc="BUILDFAIL"; fi
  if [ "$arc" = "$lrc" ] && [ "$arc" != "BUILDFAIL" ]; then verdict=PASS; pass=$((pass+1)); else verdict=FAIL; fail=$((fail+1)); fi
  echo "$verdict $n asm=$arc llvm=$lrc asmbuild_rc=$brc llvmbuild_rc=$lbrc"
done
echo "TOTAL pass=$pass fail=$fail"
