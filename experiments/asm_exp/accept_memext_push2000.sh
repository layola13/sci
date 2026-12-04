#!/bin/bash
# MEM-EXT minimal regression: push2000 (2000 unrolled vector pushes in one
# function) must build under MemoryMax=3G / MemorySwapMax=0.
# Before the verifier snapshot-eviction fix (51519e9e) this shape is killed
# by the cgroup OOM killer; after it, rc=0 with a flat ~700 MiB peak.
#
# usage: accept_memext_push2000.sh <sa-binary> [workdir]
set -u
SA=${1:?usage: accept_memext_push2000.sh <sa-binary> [workdir]}
REPO=$(cd "$(dirname "$0")/../.." && pwd)
WORK=${2:-/tmp/mexext-accept-push2000}
mkdir -p "$WORK"
rm -rf "$WORK/.sa_cache"
export XDG_RUNTIME_DIR=/run/user/1000
export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
exec systemd-run --user --scope \
  --setenv=HOME=/home/ctyun/cb-perf-home \
  --setenv=SLA_NO_FRESHNESS_CACHE=1 \
  -p MemoryMax=3G -p MemorySwapMax=0 \
  /bin/bash -c '
    "$@"
    rc=$?
    cg=$(cat /proc/self/cgroup); rel=${cg#0::}
    peak=$(cat /sys/fs/cgroup${rel}/memory.peak 2>/dev/null || echo unknown)
    echo "MEMEXT_ACCEPT_RC=$rc MEMEXT_ACCEPT_PEAK_BYTES=$peak"
    exit $rc
  ' _ "$SA" build-exe "$REPO/tests/test_regression_def_buildexe_mem_ext_push2000.sa" \
      -o "$WORK/push2000" --no-incremental
