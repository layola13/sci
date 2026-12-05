#!/usr/bin/env bash
# 51d acceptance: three-tier single-function size guard.
# 51d2: default error tier widened 5000 -> 10000; info/warn unchanged.
# Serial only; no parallel corpus scans. Run from the sci tree root.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
D=experiments/asm_exp/fnsize
SA="$ROOT/zig-out/bin/sa"
BASE="${FNSIZE_BASE_SA:-/media/vdb/sa_all/asm-exp-work/sci-fnsize-base/zig-out/bin/sa}"
export HOME=/home/ctyun/cb-perf-home
export SA_PLUGIN_DEV=1
export SLA_NO_FRESHNESS_CACHE=1

pass=0
fail=0
note() { printf '%s\n' "$*"; }
ok() { note "PASS $1"; pass=$((pass + 1)); }
bad() { note "FAIL $1"; fail=$((fail + 1)); }

gen() { python3 "$D/gen_minim.py" "$@" >/dev/null; }
gen --count 2100 --out "$D/minim_info.sa"
gen --count 3100 --out "$D/minim_warn.sa"
gen --count 9995 --out "$D/minim_pass.sa" --name fnsize_pass
gen --count 9997 --out "$D/minim_error.sa" --name fnsize_huge
gen --count 150 --out "$D/minim_custom.sa" --name fnsize_custom

run() { "$SA" check "$@" 2>&1; }

# 0) fail-before / pass-after pair: the pre-guard binary accepts 10001.
if [ -x "$BASE" ]; then
    if "$BASE" check "$D/minim_error.sa" >"$D/base_10k.log" 2>&1; then
        ok "fail-before: pre-guard binary accepts 10001-instruction function"
    else
        bad "fail-before: pre-guard binary rejected 10001-instruction function"
    fi
else
    note "SKIP fail-before: baseline binary not at $BASE"
fi

# 1) 2104 instructions -> info, compiles through.
if run "$D/minim_info.sa" >"$D/minim_info.log" 2>&1; then
    if grep -q "fn-size-guard: info: function 'fnsize_minim' has 2104 instructions (limit 2000" "$D/minim_info.log"; then
        ok "2104 -> info diagnostic with name/size/limit, compile passes"
    else
        bad "2104 -> missing/incorrect info diagnostic"
    fi
else
    bad "2104 -> compile failed"
fi

# 2) 3104 instructions -> warning, compiles through.
if run "$D/minim_warn.sa" >"$D/minim_warn.log" 2>&1; then
    if grep -q "fn-size-guard: warning: function 'fnsize_minim' has 3104 instructions (limit 3000" "$D/minim_warn.log"; then
        ok "3104 -> warning diagnostic with name/size/limit, compile passes"
    else
        bad "3104 -> missing/incorrect warning diagnostic"
    fi
else
    bad "3104 -> compile failed"
fi

# 3) new default-error boundary pair: 9999 stays below 10000 and compiles
#    (warning tier only); 10001 is rejected loudly with a structured report.
boundary_ok=1
if run "$D/minim_pass.sa" >"$D/minim_pass.log" 2>&1; then
    if ! grep -q "fn-size-guard: warning: function 'fnsize_pass' has 9999 instructions (limit 3000" "$D/minim_pass.log" ||
       grep -q "FnSizeLimitExceeded" "$D/minim_pass.log"; then
        boundary_ok=0
    fi
else
    boundary_ok=0
fi
if run "$D/minim_error.sa" >"$D/minim_error.log" 2>&1; then
    boundary_ok=0
else
    if ! grep -q "FnSizeLimitExceeded" "$D/minim_error.log" ||
       ! grep -q "function 'fnsize_huge' has 10001 instructions (limit 10000" "$D/minim_error.log" ||
       ! grep -q "split the function" "$D/minim_error.log"; then
        boundary_ok=0
    fi
fi
if [ "$boundary_ok" -eq 1 ]; then
    ok "9999 compiles (warning tier) / 10001 rejected with name/size/10000-limit/repair hint"
else
    bad "10000 boundary pair (9999 pass / 10001 reject) incomplete"
fi

# 4) custom thresholds: error=100 rejects a 154-instruction function and
#    the effective triple is printed (no silent backdoor).
if run "$D/minim_custom.sa" --fn-size-info=10 --fn-size-warn=50 --fn-size-error=100 >"$D/minim_custom.log" 2>&1; then
    bad "custom 100/154 -> compile unexpectedly passed"
else
    if grep -q "effective thresholds info=10/warn=50/error=100" "$D/minim_custom.log" &&
       grep -q "function 'fnsize_custom' has 154 instructions (limit 100" "$D/minim_custom.log"; then
        ok "custom 100/154 -> rejected, effective thresholds traced"
    else
        bad "custom 100/154 -> trace or diagnostic incomplete"
    fi
fi

# 5) illegal specs must fail loudly, never fall back to defaults.
for spec in "--fn-size-error=0" "--fn-size-error=100 --fn-size-warn=200" "--fn-size-error"; do
    # shellcheck disable=SC2086
    if run "$D/minim_custom.sa" $spec >"$D/invalid.log" 2>&1; then
        bad "invalid spec '$spec' was silently accepted"
    elif grep -q 'SA-CLI-02[456]' "$D/invalid.log"; then
        ok "invalid spec '$spec' -> loud SA-CLI-02x error"
    else
        bad "invalid spec '$spec' -> no structured error"
    fi
done

# 6) environment variables must not bypass the guard.
if FN_SIZE_ERROR=1 FN_SIZE_WARN=1 FN_SIZE_INFO=1 run "$D/minim_custom.sa" >"$D/env.log" 2>&1; then
    ok "environment variables do not bypass the guard (154 < 10000 compiles)"
else
    bad "environment variables unexpectedly changed guard behavior"
fi

note "acceptance: $pass pass, $fail fail"
[ "$fail" -eq 0 ]
