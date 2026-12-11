#!/bin/sh
# Build libsa_std.a + probe, run fake-server cases. Run from repo root.
set -e
export PATH="$HOME/tools/zig-x86_64-linux-0.17.1:$PATH"
zig build -Doptimize=ReleaseFast
CC="zig cc"
command -v zig >/dev/null 2>&1 || CC=cc
$CC -o /tmp/mysql-nul-gate tools/policy/mysql-nul-gate.c zig-out/lib/libsa_std.a -lpthread -ldl -lm -licuuc -licudata
python3 tools/policy/mysql-nul-gate.py /tmp/mysql-nul-gate
