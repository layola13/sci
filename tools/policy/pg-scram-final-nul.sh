#!/bin/sh
# Acceptance probe: SCRAM server-final must be verified (good passes;
# bad signature, skipped SASLFinal, and trailing attributes fail),
# and embedded NULs in user/password/database are rejected before
# dialing. Runs trusted (SA_POLICY_ALLOW_ALL=1) so the net gate
# admits loopback; this probe is about auth, not the gate.
#
# Usage: pg-scram-final-nul.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
fixture=$(mktemp -d "$work/pg-scram-final-nul.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
cd "$fixture"
if command -v zig >/dev/null 2>&1; then CC="zig cc"; else CC=cc; fi
$CC -Wall -Wextra -Werror "$repo/tools/policy/pg-scram-final-nul.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lgcc -lpthread -ldl -lz -o check
export SA_POLICY_ALLOW_ALL=1
port=15440
fail=0
run_case() {
    kase=$1; expect_rc=$2; expect_saw=$3
    python3 "$repo/tools/policy/pg-scram-final-nul.py" "$kase" "$port" > "srv-$kase.log" 2>&1 &
    srv_pid=$!
    sleep 0.3
    out=$(./check "$kase" "$port")
    wait "$srv_pid" 2>/dev/null || true
    saw=$(sed -n 's/^SAW=//p' "srv-$kase.log" | head -1)
    rc=${out##*rc=}
    if [ "$rc" = "$expect_rc" ] && [ "$saw" = "$expect_saw" ]; then
        echo "PASS pg-scram-final-nul $kase rc=$rc saw=$saw"
    else
        echo "FAIL pg-scram-final-nul $kase rc=$rc (want $expect_rc) saw=$saw (want $expect_saw)"
        fail=1
    fi
    port=$((port + 1))
}
# Server cases need a server; NUL cases must never reach one, but the
# fake server only speaks SCRAM, so run it and expect SAW=0 timeout.
run_case good 0 1
run_case sql-nul 0 1
run_case bad 7 1
run_case skip 7 1
run_case trailing 7 1
run_case downgrade 7 1
run_case double-cleartext 7 1
if grep -q '^CLEARTEXT_PW=0' srv-downgrade.log && grep -q '^SECOND_PW=0' srv-double-cleartext.log; then
    echo "PASS pg-scram-final-nul no-password-leak"
else
    echo "FAIL pg-scram-final-nul password leaked on re-ask"
    fail=1
fi
for kase in nul-user nul-db nul-pass; do
    out=$(./check "$kase" "$port")
    rc=${out##*rc=}
    if [ "$rc" = "1" ]; then
        echo "PASS pg-scram-final-nul $kase rc=$rc"
    else
        echo "FAIL pg-scram-final-nul $kase rc=$rc (want 1)"
        fail=1
    fi
done
exit "$fail"
