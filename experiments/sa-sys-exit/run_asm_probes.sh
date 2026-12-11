#!/bin/bash
# Gated asm arm of the sa_sys_exit harness (cb-asm-exit).
#
# Run from anywhere with a ReleaseFast `sa` at zig-out/bin/sa and the asm
# std archive built by `zig build`:
#   bash experiments/sa-sys-exit/run_asm_probes.sh
#
# The asm route's three link drivers (system / zigcc / lld) all link
# libsa_std_asm.a. Before cb-asm-exit that archive had no sa_sys_exit, so
# every exit probe died at link time with a bare `undefined reference`.
# This arm gates all three drivers on the probes, including the required
# 0 / 7 / 300-truncates-to-44 cases, and verifies the symbol surface.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
P="$ROOT/experiments/sa-sys-exit/probes"
OUT="$ROOT/experiments/sa-sys-exit/out/asm"
ZIGDIR="$(ls -d /media/vdb/sa-build-exe-matrix/toolchain-zig 2>/dev/null)"
[ -n "$ZIGDIR" ] && export PATH="$ZIGDIR:$PATH"
export PATH="/home/ctyun/.local/zig-0.17.1:$PATH"
mkdir -p "$OUT/home"
export HOME="$OUT/home"

echo "== asm symbol surface =="
arc="$ROOT/artifacts/sa_std/libsa_std_asm.a"
if [ -f "$arc" ]; then
    if nm "$arc" 2>/dev/null | grep -qw sa_sys_exit; then
        echo "PASS libsa_std_asm.a exports T sa_sys_exit"
    else
        echo "FAIL libsa_std_asm.a has no sa_sys_exit (run: zig build)"
        exit 1
    fi
else
    echo "FAIL libsa_std_asm.a missing (run: zig build)"
    exit 1
fi

declare -A EXP=( [p_exit0]=0 [p_noexit]=7 [p_exit300]=44 [p_exit42]=42 [p_exit_neg1]=255 )
pass=0; fail=0
for n in p_exit0 p_noexit p_exit300 p_exit42 p_exit_neg1; do
    d="$OUT/$n"; mkdir -p "$d"; cp "$P/$n.sa" "$d/"
    exp="${EXP[$n]}"
    for drv in system zigcc lld; do
        (cd "$d" && "$SA" build-asm --asm-driver="$drv" -o "$n.$drv.exe" "$n.sa" >"build-$drv.log" 2>&1)
        brc=$?
        if [ "$brc" -eq 0 ]; then
            (cd "$d" && ./"$n.$drv.exe" >"run-$drv.log" 2>&1); rc=$?
        else
            rc=BUILDFAIL
        fi
        if [ "$rc" = "$exp" ]; then
            verdict=PASS; pass=$((pass + 1))
        else
            verdict=FAIL; fail=$((fail + 1))
        fi
        echo "$verdict $n expect=$exp asm/$drv=$rc (build $brc)"
    done
done
echo "ASM TOTAL pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
