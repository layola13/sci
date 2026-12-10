#!/bin/sh
# B-package fixture: sa_fs_file_sync_data positive / negative / missing-object
# arms on the Linux C ABI. Ordinary acceptance only; every file is created
# fresh in a private directory owned by this run. No operator files, no
# credentials, no vulnerability reproductions, no pressure tests.
#
# Settled rule: the entrypoint is a registry lookup followed by a data-only
# sync (src/runtime/sa_std/fs.zig:139): a never-issued handle (including 0)
# and the stdio handles 1/2/3 are INVALID_HANDLE, a valid file handle
# fdatasyncs to SA_STD_OK and stays usable (a second sync_data is still
# OK), and sync_data after close is INVALID_HANDLE because the resource
# is already taken out of the registry. The handle under test comes from
# the gated sa_std_fs_open_write (std_fs.zig:49, RT-01; ledger line 299
# unreviewed) or sa_std_fs_open_read; ledger line 129 unreviewed for
# sa_fs_file_sync_data. NOT covered here: scoped allow-list semantics for
# the open gate (unreviewed by design; the open entry is recorded
# unreviewed); sync_data of non-file resources; durability beyond the
# return code (no power-loss probe).
# Usage: fs-file-sync-data-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-file-sync-data.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
mkdir approved other
printf alpha-beta >approved/note
printf gamma-delta >other/note
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-file-sync-data-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer missing-object
SA_POLICY_ALLOW_ALL=1 ./observer trusted
