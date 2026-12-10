#!/bin/sh
# B-package probe: deny-arm falsification for three fs open entrypoints
# that bypass the RT-01 policy gate (sa_std_fs_open_create_excl,
# sa_std_fs_open_options, sa_fs_file_open), on the Linux C ABI. Ordinary
# acceptance only; every file is created fresh in a private directory
# owned by this run. No operator files, no credentials, no vulnerability
# reproductions, no pressure tests.
#
# Settled rule: muse ruling 46156 — do NOT add the gate (a new permission
# rule goes back to dot via the textbook); record the gap with a probe.
# Expected outcome: under no policy and under explicit fs deny, all three
# calls still succeed and create the file (the deny arm fails to deny);
# the probe prints GAP-CONFIRMED and exits 0. If any call is denied, the
# probe fails: the gap is closed. Managed/trusted arms are controls.
# Usage: fs-open-ungated-probe.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work/tmp" "$work/receipts"
export TMPDIR="$work/tmp" PYTHONDONTWRITEBYTECODE=1
dir=$(mktemp -d "$work/fs-open-ungated-probe.XXXXXXXX"); trap 'rm -rf -- "$dir"' EXIT; cd "$dir"
cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/fs-open-ungated-probe.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./observer managed
SA_POLICY_ALLOW_ALL=1 ./observer trusted
