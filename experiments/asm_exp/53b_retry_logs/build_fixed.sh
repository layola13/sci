#!/bin/bash
set -u
cd /media/vdb/sa_all/asm-exp-work/sci || exit 1
LOG=$PWD/experiments/asm_exp/53b_retry_logs
{
  echo "START $(date -Is) MODE=fixed HEAD=$(git rev-parse --short HEAD)"
  TMPDIR=/media/vdb/53b_tmp ZIG_GLOBAL_CACHE_DIR=/media/vdb/53b_zig_global_cache PATH=/tools/zig:$PATH /tools/zig/zig build -p experiments/asm_exp/53b_retry_fixed_prefix
  echo "BUILD_RC=$?"
  echo "END $(date -Is)"
} > "$LOG/build_fixed.log" 2>&1
