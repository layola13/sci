#!/bin/sh
# B-package fixture: sa_fs_file_create positive / negative / missing-object
# arms on the Linux C ABI. Ordinary acceptance only; every file is created
# fresh in a private directory owned by this run. No operator files, no
# credentials, no vulnerability reproductions, no pressure tests.
#
# Settled rule: docs/host-authority.md RT-01 (missing/denied policy denies
# with the permission error; managed allow and explicit trust create);
# ledger line 122 unreviewed for sa_fs_file_create. The entrypoint is
# status-only by construction (W1-DEF-FS-CREATE): it delegates to the gated
# sa_std_fs_open_write(truncate=1) and closes the handle.
# NOT covered here: scoped allow-list semantics for create (unreviewed by
# design; the sibling open_read is recorded policy-only, not object-bound).
# Usage: fs-file-create-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-file-create.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
mkdir approved other
printf alpha >approved/note
printf beta >other/note
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-file-create-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer missing-object
SA_POLICY_ALLOW_ALL=1 ./observer trusted
