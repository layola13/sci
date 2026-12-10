#!/bin/sh
# A patched Linux static runtime, an ICU libdir and an owned work directory.
set -eu
archive=$1
libdir=$2
work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
fixture=$(mktemp -d "$work/fd-import.XXXXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
cd -- "$fixture"
export TMPDIR="$PWD"
for suite in fd-generic fd-import; do
    cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/$suite.c" \
        "$archive" -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o "$suite"
done
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
for mode in missing denied managed trusted; do
    mkdir "$mode"
    printf 'fixture\n' > "$mode/owned.txt"
    (
        cd "$mode"
        case "$mode" in
            denied) export SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"},"net":{"mode":"deny"}}}' ;;
            managed) export SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow"},"fs":{"mode":"allow"},"env":{"mode":"allow"},"run":{"mode":"allow"},"time":{"mode":"allow"},"random":{"mode":"allow"}}}' ;;
            trusted) export SA_POLICY_ALLOW_ALL=1 ;;
        esac
        ../fd-generic "$mode" <owned.txt
        ../fd-import "$mode"
    )
done
