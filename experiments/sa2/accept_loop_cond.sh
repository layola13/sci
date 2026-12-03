#!/usr/bin/env bash
# SA2 segment-34 acceptance: inline condition expressions in while / for headers.
#   Positives: five paired examples (c03/c04/c09 + while_count/for_sum) whose
#   inline-condition source expands byte-identically to a handwritten SA
#   oracle, passes `sa check`, and keeps the original run exit code.
#   Negatives: a condition form the `if` header rejects must be rejected in a
#   `while` (and `for`) header with a named error and a source line number.
#   Finally, every pre-existing .sa2 without the new sugar must expand
#   byte-for-byte identically under the immediate predecessor (v12) and v13.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v13"
OLD="$OUT/sa2expand_v12"
OLD_SRC="$OUT/expand_v12.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v12 (segment 32) is the byte-for-byte oracle for every pre-existing form.
BASE_COMMIT=dc21ef0f
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(
    "c03_for_sum.seg34.sugar|compare/c03_for_sum.seg34.hand.sa|15"
    "c04_while_gcd.seg34.sugar|compare/c04_while_gcd.seg34.hand.sa|6"
    "c09_memaddr.seg34.sugar|compare/c09_memaddr.seg34.hand.sa|10"
    "while_count|examples/loop_cond/while_count.sa|5"
    "for_sum|examples/loop_cond/for_sum.sa|15"
)
pass=0
fail=0

echo "=== positives: inline header == handwritten oracle ==="
for entry in "${names[@]}"; do
    IFS='|' read -r name hand want <<< "$entry"
    if [[ "$name" == *".sugar" ]]; then
        src="$HERE/compare/$name.sa2"
    else
        src="$HERE/examples/loop_cond/$name.sa2"
    fi
    hand="$HERE/$hand"
    expanded="$OUT/e34-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="
    if ! "$EXP" "$src" "$expanded" >"$OUT/e34-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e34-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! cmp -s "$expanded" "$hand"; then
        echo "FAIL $name: sugar expansion differs from handwritten oracle"
        diff -u "$hand" "$expanded" || true
        fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e34-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e34-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e34-$name.stdout" 2>"$OUT/e34-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e34-$name.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: byte-identical; check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== legacy single-identifier condition stays byte-identical to committed oracles ==="
for pair in "c03_for_sum:15" "c04_while_gcd:6" "c09_memaddr:10"; do
    IFS=':' read -r name want <<< "$pair"
    src="$HERE/compare/$name.sa2"
    hand="$HERE/compare/$name.expanded.sa"
    expanded="$OUT/e34-$name.legacy.sa"
    if ! "$EXP" "$src" "$expanded" >"$OUT/e34-$name.legacy.log" 2>&1; then
        echo "FAIL legacy $name: expansion failed"; cat "$OUT/e34-$name.legacy.log"; fail=$((fail+1)); continue
    fi
    if ! cmp -s "$expanded" "$hand"; then
        echo "FAIL legacy $name: differs from committed oracle"; diff -u "$hand" "$expanded" || true; fail=$((fail+1)); continue
    fi
    echo "PASS legacy $name: byte-identical to committed oracle"
    pass=$((pass+1))
done

echo "=== loud-rejection parity with the if header ==="
neg="$HERE/examples/loop_cond/neg_if_rejected.sa2"
log="$OUT/e34-neg-if-rejected.log"
set +e
"$EXP" "$neg" "$OUT/e34-neg-if-rejected.sa" >"$log" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] && grep -q 'BadCondition' "$log" && grep -q 'line [0-9]' "$log"; then
    echo "PASS neg_if_rejected: rejected loudly (rc=$rc, BadCondition, source line)"
    pass=$((pass+1))
else
    echo "FAIL neg_if_rejected: rc=$rc (expected non-zero + BadCondition + line number)"; cat "$log"; fail=$((fail+1))
fi

echo "=== full no-new-form corpus: v12 vs v13 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/loop_cond/*" \
            -not -path "$HERE/compare/*.seg34.sugar.sa2" \
            -not -path "$HERE/examples/buffer_index/*" \
            -not -path "$HERE/compare/c03_for_sum.seg33.sugar.sa2" \
            -not -path "$HERE/compare/c09_memaddr.seg33.sugar.sa2" \
            -not -path "$HERE/examples/import_call/*" \
            -not -path "$HERE/examples/fnptr_call/*" \
            -not -path "$HERE/examples/call/*" \
            -not -path "$HERE/compare/c07_call.seg31.sugar.sa2" \
            -not -path "$HERE/examples/sa_block/*" \
            -not -path "$HERE/compare/c07_take.seg32.embed.sa2" \
            -not -path "$HERE/examples/enum/*" \
            -not -path "$HERE/examples/match/*" \
            -not -path "$HERE/examples/result/*" \
            -not -path "$HERE/examples/struct_method/*" \
            -not -path "$HERE/compare/c10_method.sugar.sa2" \
            -not -path "$HERE/examples/trait/*" \
            -not -path "$HERE/out/*"
        if [[ -d /home/ctyun/sa2-probe ]]; then
            find /home/ctyun/sa2-probe -maxdepth 1 -type f -name '*.sa2'
        fi
    } | sort -u
)
compared=0
skipped=0
for src in "${corpus[@]}"; do
    old_out="$OUT/e34-v12.sa"
    new_out="$OUT/e34-v13.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e34-v12.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e34-v13.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v12 rejected but v13 accepted: $src"; fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v12/v13 differ: $src (v12 rc=$orc, v13 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v12-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
