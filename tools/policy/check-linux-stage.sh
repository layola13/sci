#!/bin/sh
# Strict by default. Point to the actual rebuilt Linux archive *and* CLI.
set -eu
if [ "$#" -ne 4 ]; then
    echo 'usage: check-linux-stage.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_SA_CLI ABS_WORKDIR' >&2
    exit 64
fi
archive=$1; libdir=$2; cli=$3; work=$4
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
export TMPDIR="$work"
export PYTHONDONTWRITEBYTECODE=1
unset SA_POLICY_READ_FDS
cd "$repo"
receipts=$(mktemp -d "$work/receipt.XXXXXXXX")
echo "Receipts: $receipts"
run() {
    name=$1; shift
    if "$@" >"$receipts/$name.log" 2>&1; then
        cat "$receipts/$name.log"
    else
        rc=$?
        cat "$receipts/$name.log"
        return "$rc"
    fi
}
{
    uname -srmo
    printf 'checkout_commit '; git rev-parse HEAD
    printf 'checkout_tree '; git rev-parse 'HEAD^{tree}'
    # A development run may include work not represented by HEAD.
    echo 'working state (empty below means clean):'
    git status --porcelain -- src tools/policy
    sha256sum tools/policy/surface-ledger.tsv
    sha256sum "$archive" "$cli"
} >"$receipts/inputs.txt"
run ledger-tests python3 tools/policy/surface-ledger-test.py -v
# The full catalog lists the 14 pre-existing additional exports individually;
# a lost declared name or any additional/new unheaded symbol still fails.
run inventory python3 tools/policy/surface_ledger.py --allow-known-linux-unheaded --archive "$archive"
run core zig test src/runtime/sa_policy.zig -lc -OReleaseSafe
run js python3 tools/policy/js-gate.py
run interpreter tools/policy/interpreter-clock.sh "$cli" "$work"
run authority tools/policy/normal-authorization.sh "$archive" "$libdir" "$work"
run metadata tools/policy/metadata-scope.sh "$archive" "$libdir" "$work"
run ambient python3 tools/policy/ambient-abi.py "$archive" "$libdir" "$work"
run content python3 tools/policy/content-scope.py "$archive" "$libdir" "$work"
run removal tools/policy/remove-scope.sh "$archive" "$libdir" "$work"
run descriptor tools/policy/fd-import.sh "$archive" "$libdir" "$work"
if [ "${FD_ALLOW_UNAVAILABLE:-0}" = 1 ]; then
    run named python3 tools/policy/verify_receipts.py --allow-unavailable "$receipts"
else
    run named python3 tools/policy/verify_receipts.py "$receipts"
fi
