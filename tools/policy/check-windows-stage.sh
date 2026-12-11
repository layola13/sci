#!/bin/sh
# Windows analysis gate. The COFF archive retains no symbols, so a plain
# windows build never analyzed the w01-w14 runtime split and 33 errors
# hid behind a clean build (2026-12-11). The retention block at the end
# of src/runtime/sa_std_windows.zig forces full analysis; this script
# cross-compiles that root for x86_64-windows-gnu and fails on any
# error. Analysis only: no execution witness (needs wine/Windows host).
# zig must be on PATH (0.17.1).
set -eu
if [ "$#" -ne 1 ]; then
    echo 'usage: check-windows-stage.sh ABS_WORKDIR' >&2
    exit 64
fi
work=$1
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
export TMPDIR="$work"
cd "$repo"
{
    printf 'checkout_commit '; git rev-parse HEAD
    echo 'working state (empty below means clean):'
    git status --porcelain -- src tools/policy
    zig version
} >"$work/windows-inputs.txt"
cat "$work/windows-inputs.txt"
zig build-lib -target x86_64-windows-gnu -OReleaseSafe -lc \
    --dep sio --dep sa_net_primitives --dep sa_ws_stream \
    -Mroot=src/runtime/sa_std_windows.zig \
    -Msio=src/sa_io.zig \
    -Msa_net_primitives=src/runtime/sa_net_primitives.zig \
    -Msa_ws_stream=src/runtime/sa_ws_stream.zig \
    -femit-bin="$work/libsa_std_windows.a"
ls -l "$work/libsa_std_windows.a"
echo 'windows closure analysis: PASS'
