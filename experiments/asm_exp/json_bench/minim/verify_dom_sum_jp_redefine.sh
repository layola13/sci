#!/bin/sh
# TRAP-1006 minim regression: the flat dom_sum loop must build on BOTH
# backends and print the node sum 660 as 8 little-endian bytes.
# Before the fix `sa build` (LLVM route) rejected the loop-carried
# `jp = ptr_add jp, 40` with trap 1006 RegisterRedefinition.
# Usage: verify_dom_sum_jp_redefine.sh /path/to/sa [workdir]
set -eu
SA=${1:?usage: verify_dom_sum_jp_redefine.sh /path/to/sa [workdir]}
WORK=${2:-/tmp/dom-sum-jp-redefine-minim}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$WORK"
export SLA_NO_FRESHNESS_CACHE=1
export PATH="/media/vdb/sa-build-exe-matrix/toolchain-zig:$PATH"
"$SA" build "$HERE/dom_sum_jp_redefine.sa" -o "$WORK/minim_llvm" >/dev/null 2>&1
got=$("$WORK/minim_llvm" | od -An -tx1 | tr -d ' \n')
want='9402000000000000'
if [ "$got" != "$want" ]; then
    echo "FAIL llvm: got $got want $want" >&2
    exit 1
fi
echo "OK llvm: dom_sum_jp_redefine minim sum 660"
"$SA" build-asm "$HERE/dom_sum_jp_redefine.sa" -o "$WORK/minim_asm" --asm-driver=system >/dev/null 2>&1
got=$("$WORK/minim_asm" | od -An -tx1 | tr -d ' \n')
if [ "$got" != "$want" ]; then
    echo "FAIL asm: got $got want $want" >&2
    exit 1
fi
echo "OK asm: dom_sum_jp_redefine minim sum 660"
