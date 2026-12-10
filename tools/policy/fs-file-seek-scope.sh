#!/bin/sh
# B-package fixture: sa_fs_file_seek positive / negative / missing-object
# arms on the Linux C ABI. Ordinary acceptance only; every file is created
# fresh in a private directory owned by this run. No operator files, no
# credentials, no vulnerability reproductions, no pressure tests.
#
# Settled rule: the entrypoint is a registry lookup followed by a
# whence-dispatched seek (src/runtime/sa_std/fs.zig:184): a never-issued
# handle (including 0) and the stdio handles 1/2/3 are INVALID_HANDLE;
# whence 0 seeks to the absolute offset, whence 1 seeks relative to the
# current position (negative result is INVALID_ARGUMENT), whence 2 seeks
# relative to the end (negative result is INVALID_ARGUMENT), any other
# whence is INVALID_ARGUMENT; a valid file handle seeks to SA_STD_OK
# and stays usable, and seek after close is INVALID_HANDLE because the
# resource is already taken out of the registry. The position is
# observed through sa_std_read on the same O_RDWR handle from the gated
# sa_std_fs_open_write (std_fs.zig:49, RT-01; ledger line 299
# unreviewed); ledger line 127 unreviewed for sa_fs_file_seek. NOT
# covered here: whence 0 with a negative offset (@intCast wrap/trap
# unverified in this ReleaseFast build); seek of non-file resources;
# scoped allow-list semantics for the open gate (unreviewed by design;
# the open entry is recorded unreviewed).
# Usage: fs-file-seek-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-file-seek.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
mkdir approved other
printf alpha-beta >approved/note
printf gamma-delta >other/note
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-file-seek-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer missing-object
SA_POLICY_ALLOW_ALL=1 ./observer trusted
