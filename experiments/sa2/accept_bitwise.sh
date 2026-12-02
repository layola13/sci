#!/usr/bin/env bash
# SA2 phase-5 acceptance: bitwise / shift expressions.
#   5 pairs: and/or/xor precedence chain, shl/shr chain, bitwise vs
#   additive/comparison precedence, bitwise expression as condition (ne
#   truthiness), bitwise inside a ternary arm (phase-4 integration).
# Each pair: expand .sa2 -> .sa, sa check both, sa run both, compare exit
# code and stdout with the handwritten original. Plus one float boundary
# probe that must be rejected loudly. No full-suite scan.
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

names=(basic shifts precedence condition ternary_arm)
pass=0
fail=0

for name in "${names[@]}"; do
    orig="$HERE/examples/bitwise/$name.sa"
    src="$HERE/examples/bitwise/$name.sa2"
    expanded="$OUT/e5-$name.expanded.sa"
    echo "=== $name ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e5-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e5-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$orig" >"$OUT/e5-$name.orig.check" 2>&1; then
        echo "FAIL $name: sa check failed on handwritten original"; cat "$OUT/e5-$name.orig.check"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e5-$name.exp.check" 2>&1; then
        echo "FAIL $name: sa check failed on expanded"; cat "$OUT/e5-$name.exp.check"; fail=$((fail+1)); continue
    fi
    echo "  check: $(cat "$OUT/e5-$name.exp.check")"

    set +e
    "$SA" run "$orig" >"$OUT/e5-$name.orig.stdout" 2>"$OUT/e5-$name.orig.stderr"; orc=$?
    "$SA" run "$expanded" >"$OUT/e5-$name.exp.stdout" 2>"$OUT/e5-$name.exp.stderr"; erc=$?
    set -e

    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/e5-$name.orig.stdout" "$OUT/e5-$name.exp.stdout"; then
        echo "PASS $name: check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        echo "  orig stderr: $(cat "$OUT/e5-$name.orig.stderr")"
        echo "  exp  stderr: $(cat "$OUT/e5-$name.exp.stderr")"
        fail=$((fail+1))
    fi
done

# Boundary probe: a float operand in a bitwise/shift expression is a hard
# error, never a silently invented instruction.
echo "=== boundaries ==="
for name in neg_float; do
    src="$HERE/examples/bitwise/$name.sa2"
    log="$OUT/e5-$name.expand.log"
    set +e
    "$EXP" "$src" "$OUT/e5-$name.expanded.sa" >"$log" 2>&1
    nrc=$?
    set -e
    if [[ "$nrc" -ne 0 ]] && grep -q "FloatOutOfScope" "$log"; then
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
