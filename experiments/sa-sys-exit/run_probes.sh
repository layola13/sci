#!/bin/bash
# sa_sys_exit harness (muse 46980 + cb-asm-exit asm symbol surface).
# Run with a ReleaseFast `sa` at zig-out/bin/sa:
#   bash experiments/sa-sys-exit/run_probes.sh
#
# Two gated legs:
#   LLVM -- `sa build`, links native libsa_std.a (muse 46980).
#   asm  -- run_asm_probes.sh, all three link drivers (system/zigcc/lld)
#           link libsa_std_asm.a. Before cb-asm-exit that archive had no
#           sa_sys_exit, so every exit probe died at link time.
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
  exp="${EXP[$n]}"
  if [ "$lrc" = "$exp" ]; then verdict=PASS; pass=$((pass+1)); else verdict=FAIL; fail=$((fail+1)); fi
  echo "$verdict $n expect=$exp llvm=$lrc (build $lbrc)"
done

echo "== asm arm (3 drivers) =="
if bash "$ROOT/experiments/sa-sys-exit/run_asm_probes.sh"; then
  pass=$((pass + 15))
else
  echo "FAIL asm arm"
  fail=$((fail + 1))
fi
echo "TOTAL pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
