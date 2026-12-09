#!/bin/bash
# Matrix part 2: rerun the steps that failed only because zig was not on
# PATH (zigcc/lld drivers + LLVM route). Same no-env-var conditions.
# run-matrix.sh already fixes PATH itself; this script stays as the
# cheap rerun of just the PATH-sensitive subset.
set -u
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
V="$ROOT/experiments/asm_exp/964-multipart-verify"
OUT="$V/out"
SA="$ROOT/zig-out/bin/sa"
MINIM="$ROOT/experiments/asm_exp/programs/minim_964_multipart_parse.sa"
FULL="$ROOT/demos/rosetta/964_multipart_checksum/main.sa"
command -v zig >/dev/null 2>&1 || export PATH="/tools/zig:$PATH"
WORK_HOME="$(mktemp -d)"
export HOME="$WORK_HOME"
unset SA_ASM_STD_ARCHIVE
mkdir -p "$OUT"
trap 'rm -rf "$WORK_HOME"' EXIT
echo "which zig: $(which zig)"
echo "SA_ASM_STD_ARCHIVE=${SA_ASM_STD_ARCHIVE-<unset>}"

build_asm() {
  echo "### asm $2 driver=$3"
  $SA build-asm "$1" --asm-driver="$3" -o "$OUT/$2.exe" > "$OUT/$2.build.log" 2>&1
  echo "build rc=$?"
  if [ -x "$OUT/$2.exe" ]; then
    "$OUT/$2.exe" > "$OUT/$2.run" 2>&1
    echo "run rc=$? out=[$(cat "$OUT/$2.run")]"
  else
    echo "run skipped: no exe"
  fi
}
build_llvm() {
  echo "### llvm $2"
  $SA build-exe "$1" -o "$OUT/$2.exe" --no-incremental > "$OUT/$2.build.log" 2>&1
  echo "build rc=$?"
  if [ -x "$OUT/$2.exe" ]; then
    "$OUT/$2.exe" > "$OUT/$2.run" 2>&1
    echo "run rc=$? out=[$(cat "$OUT/$2.run")]"
  else
    echo "run skipped: no exe"
  fi
}

for d in zigcc lld; do build_asm "$MINIM" "minim-$d" "$d"; done
for d in zigcc lld; do build_asm "$FULL" "full964-$d" "$d"; done
build_llvm "$MINIM" minim-llvm
build_llvm "$FULL" full964-llvm
build_llvm "$V/probe-badct.sa" probe-badct-llvm
build_llvm "$V/probe-trunc.sa" probe-trunc-llvm
echo "### MATRIX2 DONE"
