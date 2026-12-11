#!/bin/sh
# Acceptance probe: sa_pg_connect honours the host-authority net gate
# (cleartext/md5/SCRAM credentials only to a policy-admitted
# host:port; deny happens before dialing).
#
# Usage: pg-net-gate.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
# Modes (one process each): missing, scoped, trusted.
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
fixture=$(mktemp -d "$work/pg-net-gate.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
cd "$fixture"
# zig cc supplies compiler-rt (__cmptf2) that a plain cc link misses.
if command -v zig >/dev/null 2>&1; then CC="zig cc"; else CC=cc; fi
$CC -Wall -Wextra -Werror "$repo/tools/policy/pg-net-gate.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lgcc -lpthread -ldl -lz -o check
port=15439
for mode in missing scoped trusted; do
    unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
    case "$mode" in
        scoped) export SA_POLICY_JSON="{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"connect:127.0.0.1:$port\"]}}}" ;;
        trusted) export SA_POLICY_ALLOW_ALL=1 ;;
    esac
    PG_GATE_PORT=$port ./check "$mode"
done
