#!/bin/bash
# sa_sys_exit implementation harness (muse 46980).
# Run from the sci repo root with a ReleaseFast sa at zig-out/bin/sa:
#   bash experiments/sa-sys-exit/run_probes.sh
# Gated leg: LLVM (sa build, links native libsa_std.a). System asm is
# reported only: asm drivers link libsa_std_asm.a, which has no
# sa_sys_exit (separate stub surface); main has no hosted asm driver
# (invalid --asm-driver on 6dfd0a86, hosted lives in the dot stack).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
P="$ROOT/experiments/sa-sys-exit/probes"
OUT="$ROOT/experiments/sa-sys-exit/out"
ZIGDIR="$(ls -d /media/vdb/sa-build-exe-matrix/toolchain-zig 2>/dev/null)"
[ -n "$ZIGDIR" ] && export PATH="$ZIGDIR:$PATH"
export PATH="/home/ctyun/.local/zig-0.17.1:$PATH"
mkdir -p "$OUT/home"
export HOME="$OUT/home"
echo "== symbol surface =="
for a in "$ROOT/artifacts/sa_std/libsa_std.a" "$ROOT/zig-out/lib/libsa_std.a"; do
  if [ -f "$a" ]; then echo "-- $a"; nm "$a" 2>/dev/null | grep -w "sa_sys_exit" || echo "sa_sys_exit ABSENT"; fi
done
declare -A EXP=( [p_exit42]=42 [p_exit300]=44 [p_exit_neg1]=255 [p_exit0]=0 [p_noexit]=7 )
pass=0; fail=0
for n in p_exit42 p_exit300 p_exit_neg1 p_exit0 p_noexit; do
  d="$OUT/$n"; mkdir -p "$d"; cp "$P/$n.sa" "$d/"
  (cd "$d" && "$SA" build "$n.sa" -o "$n.llvm" >build-llvm.log 2>&1); lbrc=$?
  if [ $lbrc -eq 0 ]; then (cd "$d" && ./"$n.llvm" >run-llvm.log 2>&1); lrc=$?; else lrc="BUILDFAIL"; fi
  (cd "$d" && "$SA" build-asm --asm-driver=system -o "$n.system.exe" "$n.sa" >build-system.log 2>&1); sbrc=$?
  if [ $sbrc -eq 0 ]; then (cd "$d" && ./"$n.system.exe" >run-system.log 2>&1); src=$?; else src="BUILDFAIL"; fi
  exp="${EXP[$n]}"
  if [ "$lrc" = "$exp" ]; then verdict=PASS; pass=$((pass+1)); else verdict=FAIL; fail=$((fail+1)); fi
  echo "$verdict $n expect=$exp llvm=$lrc (build $lbrc) system=$src (build $sbrc, report-only)"
done
echo "TOTAL pass=$pass fail=$fail"
