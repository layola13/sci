#!/bin/sh
# Ordinary acceptance only. All entries live in a freshly owned directory.
set -eu
umask 077
archive=$1
libdir=$2
work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
fixture=$(mktemp -d "$work/removal-scope.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
cd "$fixture"
export TMPDIR="$PWD"
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/remove-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o check
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
for mode in missing denied read-only scoped managed-all trusted; do
    mkdir "$mode"
    (
        cd "$mode"
        mkdir -p approved/child approved/empty approved/tree-a approved/tree-b other
        for file in approved/first approved/child/second approved/tree-a/keep approved/tree-b/keep other/keep single; do
            printf 'private fixture\n' > "$file"
        done
        case "$mode" in
            denied) export SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ;;
            read-only) export SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow-list","read":["approved","single"]}}}' ;;
            scoped) export SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow-list","write":["approved","single"]}}}' ;;
            managed-all) export SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ;;
            trusted) export SA_POLICY_ALLOW_ALL=1 ;;
        esac
        ../check "$mode"
    )
done
