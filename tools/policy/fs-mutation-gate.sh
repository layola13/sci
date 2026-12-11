#!/bin/sh
# Acceptance probe: the nine fs mutation/open entrypoints must honour the
# existing central policy gate. Ordinary acceptance only; every file is
# created fresh in a private directory owned by this run. No operator
# files, no credentials, no vulnerability reproductions, no pressure tests.
#
# Usage: fs-mutation-gate.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
# Modes (one process each, fresh fixtures): missing, denied, read-only,
# scoped, managed-all, trusted. The C probe prints one PASS line per
# check and exits nonzero on any failure.
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
fixture=$(mktemp -d "$work/fs-mutation-gate.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
cd "$fixture"
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-mutation-gate.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lgcc -lpthread -ldl -lz -o check
for mode in missing denied read-only scoped managed-all trusted; do
    mkdir "$mode"
    (
        cd "$mode"
        mkdir -p approved other
        printf 'seed-data' > approved/seed
        printf 'orig-data' > approved/orig
        printf 'ORIGINAL' > approved/wf-target
        printf 'keep-data' > other/keep
        unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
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
echo "PASS fs-mutation-gate all modes"
