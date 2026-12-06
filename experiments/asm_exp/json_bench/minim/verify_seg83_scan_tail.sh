#!/bin/sh
# SEG-83 minim regression: build the tail .sa with the host sa and check the
# five u64 indices (5, 8, 32, 25, 10) byte-for-byte.  Usage:
#   verify_seg83_scan_tail.sh /path/to/sa [workdir]
set -eu
SA=${1:?usage: verify_seg83_scan_tail.sh /path/to/sa [workdir]}
WORK=${2:-/tmp/seg83-scan-tail-minim}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$WORK"
export SLA_NO_FRESHNESS_CACHE=1
"$SA" build-asm "$HERE/seg83_scan_tail.sa" -o "$WORK/seg83_scan_tail" --asm-driver=system >/dev/null 2>&1
got=$("$WORK/seg83_scan_tail" | od -An -tx1 | tr -d ' \n')
want='05000000000000000800000000000000200000000000000019000000000000000a00000000000000'
if [ "$got" != "$want" ]; then
    echo "FAIL: got $got want $want" >&2
    exit 1
fi
echo "OK: seg83_scan_tail minim indices 5,8,32,25,10"
