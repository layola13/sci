#!/usr/bin/env bash
# SA2 phase-4 acceptance: ternary expressions (`cond ? a : b`).
#   5 pairs: basic, nested, arm-with-call, compound comparison condition,
#   ternary as part of a loop condition.
# Each pair: expand .sa2 -> .sa, sa check both, sa run both, compare exit code
# and stdout with the handwritten original. Plus 3 boundary probes that must
# be rejected by the expander. No full-suite scan.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"

mkdir -p "$OUT"
if [[ ! -x "$EXP" ]]; then
    zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
fi

names=(basic nested call_arm compound_cond loop_cond)
pass=0
fail=0

for name in "${names[@]}"; do
    orig="$HERE/examples/ternary/$name.sa"
    src="$HERE/examples/ternary/$name.sa2"
    expanded="$OUT/e4-$name.expanded.sa"
    echo "=== $name ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e4-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e4-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$orig" >"$OUT/e4-$name.orig.check" 2>&1; then
        echo "FAIL $name: sa check failed on handwritten original"; cat "$OUT/e4-$name.orig.check"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e4-$name.exp.check" 2>&1; then
        echo "FAIL $name: sa check failed on expanded"; cat "$OUT/e4-$name.exp.check"; fail=$((fail+1)); continue
    fi
    echo "  check: $(cat "$OUT/e4-$name.exp.check")"

    set +e
    "$SA" run "$orig" >"$OUT/e4-$name.orig.stdout" 2>"$OUT/e4-$name.orig.stderr"; orc=$?
    "$SA" run "$expanded" >"$OUT/e4-$name.exp.stdout" 2>"$OUT/e4-$name.exp.stderr"; erc=$?
    set -e

    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/e4-$name.orig.stdout" "$OUT/e4-$name.exp.stdout"; then
        echo "PASS $name: check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        echo "  orig stderr: $(cat "$OUT/e4-$name.orig.stderr")"
        echo "  exp  stderr: $(cat "$OUT/e4-$name.exp.stderr")"
        fail=$((fail+1))
    fi
done

# Boundary probes: these shapes must be rejected loudly by the expander.
echo "=== boundaries ==="
neg_names=(neg_stmt neg_cond neg_interference)
for name in "${neg_names[@]}"; do
    src="$HERE/examples/ternary/$name.sa2"
    log="$OUT/e4-$name.expand.log"
    set +e
    "$EXP" "$src" "$OUT/e4-$name.expanded.sa" >"$log" 2>&1
    nrc=$?
    set -e
    if [[ "$nrc" -ne 0 ]] && grep -q "ternary boundary\|TernarySlotAutoBangConflict\|BadTernary" "$log"; then
        echo "PASS $name: rejected loudly (rc=$nrc)"
        pass=$((pass+1))
    else
        echo "FAIL $name: expected loud rejection, got rc=$nrc"
        cat "$log"
        fail=$((fail+1))
    fi
done

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
