#!/bin/bash
# 53b retry: verifier-only push2000 under MemoryMax=3G / MemorySwapMax=0.
# Isolates the MEM-EXT verifier memory behavior from LLVM codegen.
set -u
TREE=/media/vdb/sa_all/asm-exp-work/sci
SA=${1:?usage: run_push2000_check_retry.sh <sa-binary>}
export XDG_RUNTIME_DIR=/run/user/1000
export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
LOG=$TREE/experiments/asm_exp/53b_retry_logs/push2000_check_retry.log
{
  echo "START $(date -Is) SA=$SA"
  find "$TREE" -type d \( -name .sa_cache -o -name .sla-cache \) -prune -exec rm -rf {} + 2>/dev/null
  rm -rf /media/vdb/53b_home/.cache/sa/std-flatten/v1/verdicts
  mkdir -p /media/vdb/53b_home/.cache/sa/std-flatten/v1/verdicts
  systemd-run --user --scope --setenv=HOME=/home/ctyun/cb-perf-home \
    --setenv=XDG_CACHE_HOME=/media/vdb/53b_home/.cache \
    --setenv=TMPDIR=/media/vdb/53b_tmp \
    --setenv=SLA_NO_FRESHNESS_CACHE=1 \
    -p MemoryMax=3G -p MemorySwapMax=0 \
    /bin/bash -c '
      "$@"
      rc=$?
      cg=$(cat /proc/self/cgroup); rel=${cg#0::}
      peak=$(cat /sys/fs/cgroup${rel}/memory.peak 2>/dev/null || echo unknown)
      echo "PUSH2000_CHECK_RC=$rc PUSH2000_CHECK_PEAK_BYTES=$peak"
      exit $rc
    ' _ "$SA" check "$TREE/tests/test_regression_def_buildexe_mem_ext_push2000.sa"
  echo "ACCEPT_RC=$?"
  echo "END $(date -Is)"
} > "$LOG" 2>&1
cat "$LOG"
