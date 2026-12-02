#!/usr/bin/env bash
# SA2 phase-6 acceptance: unsigned comparison / unsigned div-mod expressions.
#   5 pairs: ult/ule/ugt/uge rvalues, udiv/urem, precedence, unsigned
#   comparison as a br condition (no ne truthiness), unsigned ops inside a
#   ternary arm (phase-4 integration).
# Each pair: expand .sa2 -> .sa, sa check both, sa run both, compare exit
# code and stdout with the handwritten original. Plus two boundary probes:
# a float operand must be rejected by the expander, and an unmapped unsigned
# form must never be invented as an instruction (pass-through -> sa check
# rejects loudly). No full-suite scan.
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

names=(cmp divmod precedence condition ternary_arm)
pass=0
fail=0

for name in "${names[@]}"; do
    orig="$HERE/examples/unsigned/$name.sa"
    src="$HERE/examples/unsigned/$name.sa2"
    expanded="$OUT/e6-$name.expanded.sa"
    echo "=== $name ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e6-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e6-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$orig" >"$OUT/e6-$name.orig.check" 2>&1; then
        echo "FAIL $name: sa check failed on handwritten original"; cat "$OUT/e6-$name.orig.check"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e6-$name.exp.check" 2>&1; then
        echo "FAIL $name: sa check failed on expanded"; cat "$OUT/e6-$name.exp.check"; fail=$((fail+1)); continue
    fi
    echo "  check: $(cat "$OUT/e6-$name.exp.check")"

    set +e
    "$SA" run "$orig" >"$OUT/e6-$name.orig.stdout" 2>"$OUT/e6-$name.orig.stderr"; orc=$?
    "$SA" run "$expanded" >"$OUT/e6-$name.exp.stdout" 2>"$OUT/e6-$name.exp.stderr"; erc=$?
    set -e

    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/e6-$name.orig.stdout" "$OUT/e6-$name.exp.stdout"; then
        echo "PASS $name: check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        echo "  orig stderr: $(cat "$OUT/e6-$name.orig.stderr")"
        echo "  exp  stderr: $(cat "$OUT/e6-$name.exp.stderr")"
        fail=$((fail+1))
    fi
done

echo "=== boundaries ==="
# Probe 1: a float operand is a hard expander error, never a silent instruction.
name=neg_float
src="$HERE/examples/unsigned/$name.sa2"
log="$OUT/e6-$name.expand.log"
set +e
"$EXP" "$src" "$OUT/e6-$name.expanded.sa" >"$log" 2>&1
nrc=$?
set -e
if [[ "$nrc" -ne 0 ]] && grep -q "FloatOutOfScope" "$log"; then
    echo "PASS $name: rejected loudly by expander (rc=$nrc)"
    pass=$((pass+1))
else
    echo "FAIL $name: expected loud expander rejection, got rc=$nrc"
    cat "$log"
    fail=$((fail+1))
fi

# Probe 2: an unmapped unsigned form (u<<) is passed through verbatim --
# no instruction name is invented -- and sa check rejects it loudly.
name=neg_unmapped
src="$HERE/examples/unsigned/$name.sa2"
expanded="$OUT/e6-$name.expanded.sa"
set +e
"$EXP" "$src" "$expanded" >"$OUT/e6-$name.expand.log" 2>&1
erc=$?
"$SA" check "$expanded" >"$OUT/e6-$name.check" 2>&1
crc=$?
set -e
if [[ "$erc" -eq 0 ]] && [[ "$crc" -ne 0 ]] && ! grep -qE '= (ushl|ushr) +' "$expanded"; then
    echo "PASS $name: no instruction invented; sa check rejected loudly (rc=$crc)"
    pass=$((pass+1))
else
    echo "FAIL $name: expand rc=$erc check rc=$crc (expected pass-through + loud check rejection)"
    cat "$OUT/e6-$name.expand.log" "$OUT/e6-$name.check" "$expanded"
    fail=$((fail+1))
fi

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
