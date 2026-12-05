#!/bin/bash
# 53b retry: run the full sci unit-test gate and record exact failing names.
# usage: run_nameset.sh <mode-label> <tag>
set -u
TREE=/media/vdb/sa_all/asm-exp-work/sci
MODE=${1:?usage: run_nameset.sh MODE TAG}
TAG=${2:?usage: run_nameset.sh MODE TAG}
LOGDIR=$TREE/experiments/asm_exp/53b_retry_logs
cd "$TREE" || exit 1
{
  echo "START $(date -Is) TREE=$TREE MODE=$MODE HEAD=$(git rev-parse --short HEAD)"
  TMPDIR=/media/vdb/53b_tmp XDG_CACHE_HOME=/media/vdb/53b_home/.cache ZIG_GLOBAL_CACHE_DIR=/media/vdb/53b_zig_global_cache PATH=/tools/zig:$PATH /tools/zig/zig build test
  echo "TEST_RC=$?"
  echo "END $(date -Is)"
} > "$LOGDIR/unittests_${TAG}.log" 2>&1
grep -oE "error: '[^']+' failed:" "$LOGDIR/unittests_${TAG}.log" | sed "s/^error: '//; s/' failed:$//" | sort -u > "$LOGDIR/unittests_${TAG}.names"
echo "DONE fail_names=$(wc -l < "$LOGDIR/unittests_${TAG}.names")" >> "$LOGDIR/unittests_${TAG}.log"
