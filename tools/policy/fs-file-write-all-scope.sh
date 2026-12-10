#!/bin/sh
# B-package fixture: sa_fs_file_write_all positive / negative / missing-object
# arms on the Linux C ABI. Ordinary acceptance only; every file is created
# fresh in a private directory owned by this run. No operator files, no
# credentials, no vulnerability reproductions, no pressure tests.
#
# Settled rule: the entrypoint delegates to sa_io_write_all
# (src/runtime/sa_std/io.zig:82), which collapses every non-OK status to
# SA_STD_ERR_IO; sa_std_write (src/runtime/sa_std/io_plan.zig:171)
# validates the buffer first (constBytes in hub.zig:83: a null data slot
# with len > 0 is INVALID_ARGUMENT, len 0 takes the empty slice) and then
# the handle (writeHandle, io_plan.zig:131: an unregistered or closed
# handle is INVALID_HANDLE; a file handle writes through the file_fd loop
# until all bytes land). Observable through this entrypoint are only OK
# and ERR_IO; a len-0 write is OK on any valid handle, even a read-only
# one. The handle under test comes from the gated sa_std_fs_open_write
# (std_fs.zig:49, RT-01; ledger line 299 unreviewed); ledger line 132
# unreviewed for sa_fs_file_write_all (identical delegation to ledger line
# 131 sa_fs_file_write, covered by the sibling file-write fixture 311ec44f). NOT covered here: scoped
# allow-list semantics for the open gate (unreviewed by design; the open
# entry is recorded unreviewed).
# Usage: fs-file-write-all-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-file-write-all.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
mkdir approved other
printf alpha-beta >approved/note
printf gamma-delta >other/note
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-file-write-all-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer missing-object
SA_POLICY_ALLOW_ALL=1 ./observer trusted
