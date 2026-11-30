#!/bin/sh
# DEF-BUILD-THRESHOLD-013 regression (tssla 013 RUNFAIL): `sa build`
# (native backend) miscompiled a short indirect call.
#
# Root cause: main calls the decorator wrapper anon_0 through its vtable
# with 3 arguments, but anon_0 declares 4 parameters (rt, env, self, a0).
# The shim built the call from the call site's carried signature (3
# params) and passed only 3 arguments, leaving the 4th parameter register
# (rcx) unset. anon_0 dispatches on load a0+0; a stale rcx made it fall
# through every branch and return an uninitialized slot, so print_str got
# NULL/garbage (RUNFAIL rc=134). The failure is layout-dependent: it
# fires deterministically once the module crosses the CGU gate
# (function_sigs.len >= 100) or when promotion is off (-g), and is masked
# otherwise by mem2reg. Fix: pad short (in)direct calls to the module's
# uniform arity with zero-fill (see missing_arg_pad_value in
# src/emit_llvm_llvmc_shim.c); a missing pointer argument gets the address
# of a zeroed object, matching the C backend's zero-fill.
#
# Cases (each builds in a fresh temp dir, so no stale .sa_cache can mask
# a compiler change):
#   1. above_threshold.sa, default build   (CGU on: >= 100 functions)
#   2. below_threshold.sa, default build   (single module: < 100 functions)
#   3. below_threshold.sa, SA_CGU_SEQ_SHARDS=2 (CGU forced on the control)
#   4. above_threshold.sa, -g build        (promotion off)
# Every case must build, run with rc=0, and print exactly "deco: hi-tc39".
#
# Run from the sci repo root with `sa` on PATH (or SA_BIN set) and zig
# on PATH. SA_STD_DIR defaults to the repo root.
set -u
cd "$(dirname "$0")/.."

SA_BIN=${SA_BIN:-./zig-out/bin/sa}
if [ ! -x "$SA_BIN" ]; then
    echo "error: sa binary not found at $SA_BIN (set SA_BIN)" >&2
    exit 1
fi
if [ -d /tools/zig ]; then PATH="/tools/zig:$PATH"; export PATH; fi
export SA_STD_DIR=${SA_STD_DIR:-$PWD}
export SLA_NO_FRESHNESS_CACHE=1

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

fail=0
run_case() {
    # $1 = case name, $2 = .sa file, $3... = extra sa build args
    name=$1; src=$2; shift 2
    dir="$TMP/$name"
    mkdir -p "$dir"
    cp "$src" "$dir/case.sa"
    if [ -n "${CGU_SHARDS:-}" ]; then
        SA_CGU_SEQ_SHARDS="$CGU_SHARDS" "$SA_BIN" build "$dir/case.sa" "$@" -o "$dir/out" >"$dir/build.log" 2>&1
    else
        ( unset SA_CGU_SEQ_SHARDS; exec "$SA_BIN" build "$dir/case.sa" "$@" -o "$dir/out" >"$dir/build.log" 2>&1 )
    fi
    brc=$?
    if [ $brc -ne 0 ]; then
        echo "FAIL $name: sa build rc=$brc"; sed 's/^/  /' "$dir/build.log" | head -10; fail=1; return
    fi
    "$dir/out" >"$dir/run.log" 2>&1
    rrc=$?
    out=$(cat "$dir/run.log")
    if [ $rrc -ne 0 ]; then
        echo "FAIL $name: run rc=$rrc"; head -c 200 "$dir/run.log" | head -5; fail=1; return
    fi
    if [ "$out" != "deco: hi-tc39" ]; then
        echo "FAIL $name: wrong output: [$out]"; fail=1; return
    fi
    echo "PASS $name"
}

CGU_SHARDS= run_case default-above tests/build_threshold_013/above_threshold.sa
CGU_SHARDS= run_case default-below tests/build_threshold_013/below_threshold.sa
CGU_SHARDS=2 run_case cgu-forced-below tests/build_threshold_013/below_threshold.sa
CGU_SHARDS= run_case debug-above tests/build_threshold_013/above_threshold.sa -g

if [ $fail -ne 0 ]; then
    echo "DEF-BUILD-THRESHOLD-013: FAIL"
    exit 1
fi
echo "DEF-BUILD-THRESHOLD-013: all 4 cases PASS"
