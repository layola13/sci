#!/bin/sh
# B-package gap probe: sa_fs_read_file + sa_fs_write_file, content read/write
# arms on the Linux C ABI. Ordinary acceptance only; every file is created
# fresh in a private directory owned by this run. No operator files, no
# credentials, no vulnerability reproductions, no pressure tests.
#
# Settled rule: the read side IS gated at its callee -- std_fs.readWholeFile
# (std_fs.zig:96) calls fsPathContext (std_fs.zig:86), and fs mode deny is
# .deny for any fs resource (sa_policy.zig:199), so read_file under deny is
# PERMISSION_DENIED, i.e. no gap on the read side; under allow/audit it
# opens directly and reads with readToEndAlloc capped at max_bytes, and a
# file larger than max_bytes is TRUNCATED, not silently cut. The write side
# is UNGATED --
# sa_fs_write_file (fs.zig:228) goes pathBytes -> sio.cwd().createFile
# (truncate) -> writeAll with no fsPathContext anywhere on the path, and
# sa_io.zig forwards createFile straight to std.Io with no policy
# reference; under deny it still returns OK and the bytes land, i.e.
# GAP-CONFIRMED. No gate is added here; the gap is only recorded, and the
# write entry stays unreviewed (ledger line 201). NOT covered here:
# read_file_base64 / write_file_base64 (lines 185/202), read_to_string
# (line 186), cap 0 reads, scoped allow-list semantics for the read gate.
# Usage: fs-file-read-write-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-file-read-write.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
mkdir approved other
printf alpha-beta >approved/note
printf gamma-delta >other/note
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-file-read-write-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer missing-object
SA_POLICY_ALLOW_ALL=1 ./observer trusted
