#!/bin/sh
# B-package fixture: sa_fs_file_read positive / negative / missing-object
# arms on the Linux C ABI. Ordinary acceptance only; every file is created
# fresh in a private directory owned by this run. No operator files, no
# credentials, no vulnerability reproductions, no pressure tests.
#
# Settled rule: the entrypoint delegates to sa_std_read
# (src/runtime/sa_std/io_plan.zig:179): buffer validated before handle
# (null out with cap > 0 is INVALID_ARGUMENT, cap 0 takes the empty
# slice); an unregistered or closed handle is INVALID_HANDLE; a file
# handle reads sequentially and returns OK with zero bytes at EOF. The
# handle under test comes from the gated sa_std_fs_open_read
# (docs/host-authority.md RT-01; ledger line 298
# policy-only-not-object-bound); ledger line 125 unreviewed for
# sa_fs_file_read. NOT covered here: sa_fs_file_read_exact (ledger line
# 126); scoped allow-list semantics for the open gate (unreviewed by
# design; the open entry is recorded policy-only, not object-bound).
# Usage: fs-file-read-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-file-read.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
mkdir approved other
printf alpha-beta >approved/note
printf gamma-delta >other/note
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-file-read-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer missing-object
SA_POLICY_ALLOW_ALL=1 ./observer trusted
