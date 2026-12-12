#!/bin/bash
# asm EXPAND silent-mistranslation 49029. Shape: macro definitions live in an
# imported .sai (sagrep platform.sai), the .sa keeps only EXPAND lines.
# --lib mode neither ran the compileSource gate nor expanded imports, and
# emit_x86 silently skipped unknown EXPAND lines (expandDest continue), so
# sagrep built rc=0 with 22 EXPANDs dropped and segfaulted/wrong-answered.
# Fix contract: imported [MACRO] definitions are visible to the asm emitter
# in every mode, and an EXPAND that still cannot resolve fails with a named
# UnknownExpand diagnostic instead of building silently.
# Ground truth: LLVM route exit codes for the same .sa.
# Usage: bash experiments/asm-expand-49029/run.sh [sa-binary]
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SA="${1:-$ROOT/zig-out/bin/sa}"
OUT="$ROOT/experiments/asm-expand-49029/out"
mkdir -p "$OUT/home"
export HOME="$OUT/home"
export PATH="/media/vdb/sa-build-exe-matrix/toolchain-zig:$PATH"
pass=0; fail=0
# check_good <name> <expected>: --lib asm (cc-linked) exit == hosted exit
# == LLVM exit == expected. No false rejection, no silent mistranslation.
check_good() {
  n="$1"; want="$2"; d="$OUT/$n"; mkdir -p "$d"
  cp "$ROOT/experiments/asm-expand-49029/probes/$n.sa" "$ROOT/experiments/asm-expand-49029/probes/macros.sai" "$d/"
  (cd "$d" && timeout 120 "$SA" build-asm --lib --asm-opt=off -o "$n.s" "$n.sa" >asm-lib.log 2>&1); lrc=$?
  if [ $lrc -eq 0 ] && (cd "$d" && cc -no-pie -Wl,-z,noexecstack "$n.s" -o "$n.libexe" >cc.log 2>&1); then
    (cd "$d" && timeout 10 "./$n.libexe"); arc=$?
  else arc="BUILDFAIL"; fi
  (cd "$d" && timeout 120 "$SA" build-asm --asm-driver=hosted -o "$n.exe" "$n.sa" >asm-hosted.log 2>&1); hrc=$?
  if [ $hrc -eq 0 ]; then (cd "$d" && timeout 10 "./$n.exe"); hxc=$?; else hxc="BUILDFAIL"; fi
  (cd "$d" && timeout 180 "$SA" build "$n.sa" -o "$n.llvm" >llvm.log 2>&1); lbrc=$?
  if [ $lbrc -eq 0 ]; then (cd "$d" && timeout 10 "./$n.llvm"); lxc=$?; else lxc="BUILDFAIL"; fi
  if [ "$arc" = "$want" ] && [ "$hxc" = "$want" ] && [ "$lxc" = "$want" ]; then
    echo "PASS $n lib_exit=$arc hosted_exit=$hxc llvm_exit=$lxc"; pass=$((pass+1))
  else
    echo "FAIL $n want=$want lib_exit=$arc hosted_exit=$hxc llvm_exit=$lxc lib_rc=$lrc hosted_rc=$hrc llvmbuild_rc=$lbrc"; fail=$((fail+1))
  fi
}
# check_unknown: --lib must reject with named UnknownExpand diagnostic;
# hosted already rejects via the compileSource UndefinedMacro gate.
check_unknown() {
  n="$1"; d="$OUT/$n"; mkdir -p "$d"
  cp "$ROOT/experiments/asm-expand-49029/probes/$n.sa" "$d/"
  (cd "$d" && timeout 120 "$SA" build-asm --lib --asm-opt=off -o "$n.s" "$n.sa" >asm-lib.log 2>&1); lrc=$?
  (cd "$d" && timeout 120 "$SA" build-asm --asm-driver=hosted -o "$n.exe" "$n.sa" >asm-hosted.log 2>&1); hrc=$?
  ok=1
  [ $lrc -ne 0 ] && grep -q "UnknownExpand" "$d/asm-lib.log" || ok=0
  [ $hrc -ne 0 ] || ok=0
  if [ $ok -eq 1 ]; then echo "PASS $n lib_rc=$lrc diagnostic=UnknownExpand hosted_rc=$hrc"; pass=$((pass+1));
  else echo "FAIL $n lib_rc=$lrc hosted_rc=$hrc (silent accept or unnamed)"; fail=$((fail+1)); fi
}
check_good p1_at_offset 66
check_good p2_set_byte 65
check_good p3_distance 3
check_unknown p4_unknown
check_good p5_control 42
check_good p6_src_macro 42
echo "TOTAL pass=$pass fail=$fail"
[ $fail -eq 0 ]
