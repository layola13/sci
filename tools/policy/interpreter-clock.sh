#!/bin/sh
# Run a complete ordinary SA program with the patched Linux CLI.
set -eu
cli=$1;dir=$(mktemp -d "$2/policy-clock.XXXXXXXX");trap 'rm -rf -- "$dir"' EXIT
cat >"$dir/check.sa" <<'SA'
@extern sa_time_unix_s() -> i64
@main() -> i32:
L_ENTRY:
    now = call @sa_time_unix_s()
    denied = eq now, 0
    br denied -> L_DENY, L_ALLOW
L_DENY:
    return 41
L_ALLOW:
    return 42
SA
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
run() {
 expected=$1; label=$2;shift 2
 set +e
 env "$@" "$cli" run "$dir/check.sa" >"$dir/out" 2>&1
 rc=$?
 set -e
 if test "$rc" -ne "$expected";then cat "$dir/out";printf '%s: expected %s got %s\n' "$label" "$expected" "$rc";exit 1;fi
 printf 'PASS interpreter %s (rc=%s)\n' "$label" "$rc"
}
run 41 missing
run 41 deny 'SA_POLICY_JSON={"permissions":{"time":{"mode":"deny"}}}'
run 42 allow 'SA_POLICY_JSON={"permissions":{"time":{"mode":"allow"}}}'
run 42 trusted 'SA_POLICY_ALLOW_ALL=1'
