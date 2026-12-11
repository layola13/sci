#!/bin/bash
# asm ownership gate 48662: program-mode build-asm must reject the same
# ownership traps as the LLVM route (ground truth: demos/support cases
# pinned in tests/golden/trap_baseline.zig), and still accept a good
# program. Run from sci repo root with zig-out/bin/sa built.
# Usage: bash experiments/asm-ownership-48662/run.sh [sa-binary]
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SA="${1:-$ROOT/zig-out/bin/sa}"
OUT="$ROOT/experiments/asm-ownership-48662/out"
mkdir -p "$OUT/home"
export HOME="$OUT/home"
pass=0; fail=0
check_bad() {
  n="$1"; trap="$2"; src="$ROOT/demos/support/$n.sa"; d="$OUT/$n"; mkdir -p "$d"
  (cd "$d" && timeout 120 "$SA" build "$src" -o "$n.llvm" >llvm.log 2>&1); lrc=$?
  (cd "$d" && timeout 120 "$SA" build-asm --asm-driver=hosted -o "$n.exe" "$src" >asm-hosted.log 2>&1); hrc=$?
  (cd "$d" && timeout 120 "$SA" build-asm -o "$n.s" "$src" >asm-plain.log 2>&1); prc=$?
  ok=1
  [ $lrc -ne 0 ] || ok=0
  [ $hrc -ne 0 ] && grep -q "$trap" "$d/asm-hosted.log" || ok=0
  [ $prc -ne 0 ] && grep -q "$trap" "$d/asm-plain.log" || ok=0
  if [ $ok -eq 1 ]; then echo "PASS $n trap=$trap llvm_rc=$lrc hosted_rc=$hrc plain_rc=$prc"; pass=$((pass+1));
  else echo "FAIL $n trap=$trap llvm_rc=$lrc hosted_rc=$hrc plain_rc=$prc"; fail=$((fail+1)); fi
}
check_bad memory_leak MemoryLeak
check_bad use_after_move UseAfterMove
check_bad borrow_conflict BorrowConflict
check_bad mut_borrow_conflict BorrowConflict
# good program: no false rejection, hosted exit code = LLVM exit code
g="$OUT/good"; mkdir -p "$g"
cp "$ROOT/experiments/asm-perf-census-48605/probes/p18_fresh_basic.sa" "$g/good.sa"
(cd "$g" && timeout 120 "$SA" build-asm --asm-driver=hosted -o good.exe good.sa >asm-hosted.log 2>&1); hrc=$?
if [ $hrc -eq 0 ]; then (cd "$g" && timeout 10 ./good.exe); arc=$?; else arc="BUILDFAIL"; fi
(cd "$g" && timeout 180 "$SA" build good.sa -o good.llvm >llvm.log 2>&1); lbrc=$?
if [ $lbrc -eq 0 ]; then (cd "$g" && timeout 10 ./good.llvm); lrc=$?; else lrc="BUILDFAIL"; fi
if [ "$arc" = "7" ] && [ "$lrc" = "7" ]; then echo "PASS good asm_exit=$arc llvm_exit=$lrc"; pass=$((pass+1));
else echo "FAIL good asm_exit=$arc llvm_exit=$lrc hosted_rc=$hrc llvmbuild_rc=$lbrc"; fail=$((fail+1)); fi
echo "TOTAL pass=$pass fail=$fail"
[ $fail -eq 0 ]
