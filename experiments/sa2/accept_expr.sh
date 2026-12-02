#!/usr/bin/env bash
# SA2 phase-3 acceptance: integer expressions (arithmetic + comparison).
#   8 pairs: precedence, parentheses, loop condition with mixed arithmetic,
#   if/else comparison chain, compound assignment, nested call expression,
#   comparison-as-rvalue, arithmetic-only condition truthiness.
# Each pair: expand .sa2 -> .sa, sa check expanded, sa run both, compare
# exit code and stdout with the handwritten original. No full-suite scan.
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

names=(precedence parens loop_cond if_chain compound call_nested compare_rvalue truthiness)
pass=0
fail=0

for name in "${names[@]}"; do
    orig="$HERE/examples/expr/$name.sa"
    src="$HERE/examples/expr/$name.sa2"
    expanded="$OUT/e3-$name.expanded.sa"
    echo "=== $name ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e3-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e3-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$orig" >"$OUT/e3-$name.orig.check" 2>&1; then
        echo "FAIL $name: sa check failed on handwritten original"; cat "$OUT/e3-$name.orig.check"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e3-$name.exp.check" 2>&1; then
        echo "FAIL $name: sa check failed on expanded"; cat "$OUT/e3-$name.exp.check"; fail=$((fail+1)); continue
    fi
    echo "  check: $(cat "$OUT/e3-$name.exp.check")"

    set +e
    "$SA" run "$orig" >"$OUT/e3-$name.orig.stdout" 2>"$OUT/e3-$name.orig.stderr"; orc=$?
    "$SA" run "$expanded" >"$OUT/e3-$name.exp.stdout" 2>"$OUT/e3-$name.exp.stderr"; erc=$?
    set -e

    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/e3-$name.orig.stdout" "$OUT/e3-$name.exp.stdout"; then
        echo "PASS $name: check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        echo "  orig stderr: $(cat "$OUT/e3-$name.orig.stderr")"
        echo "  exp  stderr: $(cat "$OUT/e3-$name.exp.stderr")"
        fail=$((fail+1))
    fi
done

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
