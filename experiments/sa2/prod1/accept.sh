#!/usr/bin/env bash
# SA2 segment 18 productization acceptance: .sa2 imported by main.sa.
#  1. expander output of mod.sa2 == checked-in manual/mod.sa (byte for byte)
#  2. sa build-exe + run of the import version == manual version (stdout+exit)
#  3. second compile is a cache HIT: log says HIT and the cache file mtime is
#     unchanged (no re-expansion write)
#  4. an unmappable .sa2 fails loudly and is not cached
# No full-suite scan.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
EXP="$ROOT/experiments/sa2/out/sa2expand"
OUT="$HERE/out"
CACHE="$OUT/sa2-cache"
LOG="$OUT/accept.log"

mkdir -p "$OUT"
rm -rf "$CACHE"
mkdir -p "$CACHE"
: > "$LOG"
pass=0
fail=0
ok() { echo "PASS $1"; pass=$((pass + 1)); }
bad() { echo "FAIL $1: $2"; fail=$((fail + 1)); }

export SA2_CACHE_DIR="$CACHE"
export SA2_TRACE_IMPORTS=1

# 0. formal-component CLI binary (built from src/sa2/expand.zig, not the shim)
if [[ ! -x "$EXP" ]]; then
    zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP" >>"$LOG" 2>&1
fi

# 1. the checked-in manual expansion really is the expander output
"$EXP" "$HERE/mod.sa2" "$OUT/mod.expanded.sa" >>"$LOG" 2>&1
if cmp -s "$OUT/mod.expanded.sa" "$HERE/manual/mod.sa"; then
    ok "manual/mod.sa == expand(mod.sa2) byte-for-byte"
else
    bad "manual expansion" "differs from expander output"
    diff -u "$HERE/manual/mod.sa" "$OUT/mod.expanded.sa" | head -20 || true
fi

# 2. compile + run both roots and compare output byte-for-byte
set +e
"$SA" build-exe "$HERE/main.sa" -o "$OUT/auto" --no-incremental >>"$LOG" 2>&1
auto_rc=$?
"$SA" build-exe "$HERE/manual/main.sa" -o "$OUT/manual" --no-incremental >>"$LOG" 2>&1
manual_rc=$?
"$OUT/auto"    >"$OUT/auto.stdout"    2>"$OUT/auto.stderr";    ar=$?
"$OUT/manual"  >"$OUT/manual.stdout"  2>"$OUT/manual.stderr";  mr=$?
set -e
if [[ "$auto_rc" -eq 0 && "$manual_rc" -eq 0 && "$ar" -eq "$mr" ]] && cmp -s "$OUT/auto.stdout" "$OUT/manual.stdout"; then
    ok "sa build-exe + run: exit=$ar stdout identical ($(cat "$OUT/auto.stdout"))"
else
    bad "build-exe/run equivalence" "compile rc auto=$auto_rc manual=$manual_rc, run rc auto=$ar manual=$mr"
fi

# 3. cache hit on the second compile: trace line + unchanged mtime
key="$(grep -o 'key=[0-9a-f]\{64\}' "$LOG" | head -1 | cut -d= -f2 || true)"
if [[ -z "$key" || ! -f "$CACHE/$key" ]]; then
    bad "cache file" "no cache file for key '$key'"
else
    before="$(stat -c '%y' "$CACHE/$key")"
    : > "$OUT/cache-hit.log"
    "$SA" build-exe "$HERE/main.sa" -o "$OUT/auto-hit" --no-incremental >>"$OUT/cache-hit.log" 2>&1
    after="$(stat -c '%y' "$CACHE/$key")"
    if grep -q '\[SA2\] cache HIT' "$OUT/cache-hit.log" && [[ "$before" == "$after" ]]; then
        ok "second compile is cache HIT; cache mtime unchanged ($before)"
    else
        bad "cache hit evidence" "hit=$(grep -c 'cache HIT' "$OUT/cache-hit.log" || true) before=$before after=$after"
        cat "$OUT/cache-hit.log" | head -20 || true
    fi
    if grep -q 'cache MISS' "$OUT/cache-hit.log"; then
        bad "cache hit purity" "second compile logged a MISS"
    fi
fi

# 4. loud failure for an unmappable .sa2, and no cache entry for the failure
: > "$OUT/bad.log"
set +e
SA2_CACHE_DIR="$CACHE" SA2_TRACE_IMPORTS=1 "$SA" build-exe "$HERE/bad/main.sa" -o "$OUT/bad" --no-incremental >"$OUT/bad.log" 2>&1
brc=$?
set -e
if [[ "$brc" -ne 0 ]] && grep -q '\[SA2\] expansion FAILED .*bad\.sa2:6: .*FloatOutOfScope' "$OUT/bad.log"; then
    ok "bad .sa2 rejected loudly with module:line:reason (rc=$brc)"
else
    bad "loud failure" "rc=$brc log=$(head -3 "$OUT/bad.log")"
fi
if [[ "$(find "$CACHE" -type f | wc -l)" -eq 1 ]]; then
    ok "failed expansion wrote no cache entry"
else
    bad "failure cache" "unexpected extra cache files"
fi

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
