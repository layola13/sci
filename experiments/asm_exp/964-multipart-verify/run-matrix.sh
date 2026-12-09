#!/bin/bash
# 964 multipart fix verification matrix. No SA_ASM_STD_ARCHIVE anywhere
# unless a step says so. Run from anywhere: every path resolves from
# this script's repo root. Requires a prior `zig build` (builds
# zig-out/bin/sa and the baked artifacts/sa_std/libsa_std_asm.a).
set -u
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
V="$ROOT/experiments/asm_exp/964-multipart-verify"
OUT="$V/out"
SA="$ROOT/zig-out/bin/sa"
MINIM="$ROOT/experiments/asm_exp/programs/minim_964_multipart_parse.sa"
FULL="$ROOT/demos/rosetta/964_multipart_checksum/main.sa"
ARCHIVE="$ROOT/artifacts/sa_std/libsa_std_asm.a"
# The zigcc/lld drivers and the LLVM route need zig on PATH.
command -v zig >/dev/null 2>&1 || export PATH="/tools/zig:$PATH"
# Isolated HOME so the run never touches the user's real one.
WORK_HOME="$(mktemp -d)"
export HOME="$WORK_HOME"
unset SA_ASM_STD_ARCHIVE
mkdir -p "$OUT"
# If the run dies mid negative-control, the baked archive still comes back.
trap 'rm -rf "$WORK_HOME"; [ -f "$V/archive.aside" ] && mv "$V/archive.aside" "$ARCHIVE"' EXIT
echo "SA_ASM_STD_ARCHIVE=${SA_ASM_STD_ARCHIVE-<unset>}"
echo "sa: $($SA version)"
echo "baked archive: $(sha256sum "$ARCHIVE" | cut -c1-16)"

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

for d in system zigcc lld; do build_asm "$MINIM" "minim-$d" "$d"; done
for d in system zigcc lld; do build_asm "$FULL" "full964-$d" "$d"; done
build_llvm "$MINIM" minim-llvm
build_llvm "$FULL" full964-llvm

echo "### negative control: baked archive aside"
mv "$ARCHIVE" "$V/archive.aside"
$SA build-asm "$MINIM" --asm-driver=system -o "$OUT/minim-noarch2.exe" > "$OUT/minim-noarch2.build.log" 2>&1
echo "build rc=$? expect nonzero"
grep -o "undefined reference to .[^']*." "$OUT/minim-noarch2.build.log" | sort -u
mv "$V/archive.aside" "$ARCHIVE"
echo "archive restored:"
ls -la "$ARCHIVE"
build_asm "$MINIM" "minim-sys-after-restore" system

# Probes are regenerated from the minim each run so they always match
# the current program; the committed probe-*.sa copies are the same
# content, kept for inspection without running the matrix.
sed 's/boundary=X"/boundary=Y"/' "$MINIM" > "$V/probe-badct.sa"
sed 's/#def BODY_LEN = 59/#def BODY_LEN = 52/' "$MINIM" > "$V/probe-trunc.sa"
grep -n 'boundary\|BODY_LEN' "$V/probe-badct.sa" "$V/probe-trunc.sa"
build_asm "$V/probe-badct.sa" probe-badct-asm system
build_llvm "$V/probe-badct.sa" probe-badct-llvm
build_asm "$V/probe-trunc.sa" probe-trunc-asm system
build_llvm "$V/probe-trunc.sa" probe-trunc-llvm
echo "### MATRIX DONE"
