#!/bin/bash
# 53b retry: push2000 acceptance under MemoryMax=3G / MemorySwapMax=0.
# usage: run_push2000_retry.sh <sa-binary>
set -u
TREE=/media/vdb/sa_all/asm-exp-work/sci
SA=${1:?usage: run_push2000_retry.sh <sa-binary>}
LOG=$TREE/experiments/asm_exp/53b_retry_logs/push2000_retry.log
export XDG_RUNTIME_DIR=/run/user/1000
export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
{
  echo "START $(date -Is) SA=$SA"
  echo "BINARY_MD5=$(md5sum "$SA" | cut -d' ' -f1)"
  export XDG_CACHE_HOME=/media/vdb/53b_home/.cache
  export TMPDIR=/media/vdb/53b_tmp
  find "$TREE" -type d \( -name .sa_cache -o -name .sla-cache \) -prune -exec rm -rf {} + 2>/dev/null
  rm -rf /media/vdb/53b_home/.cache/sa/std-flatten/v1/verdicts
  mkdir -p /media/vdb/53b_home/.cache/sa/std-flatten/v1/verdicts
  bash "$TREE/experiments/asm_exp/accept_memext_push2000.sh" "$SA" /media/vdb/53b_push2000_work
  echo "ACCEPT_RC=$?"
  echo "END $(date -Is)"
} > "$LOG" 2>&1
cat "$LOG"
