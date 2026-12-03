#!/usr/bin/env bash
# SA2 segment-33 acceptance: fixed-length buffer declaration + index read/write.
#   Positives: zero-init and variable-index examples, plus c03/c09 rewrites
#   whose expansions must be byte-identical to the committed hand-written
#   .expanded.sa oracles. Every expansion must pass `sa check` and `sa run`.
#   Negatives: undeclared receiver, non-buffer binding, missing type/length,
#   bad context and malformed index must fail loudly with a named error and a
#   source line number.
#   Finally, every existing .sa2 without the new sugar must expand byte-for-
#   byte identically under the immediate predecessor (v12) and v13.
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
# v12 (segment 32, before buffer/index sugar) is the byte-for-byte oracle.
BASE_COMMIT=dc21ef0f
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(zero_init variable_index)
expect_rc=(4 3)
pass=0
fail=0

echo "=== positives: buffer_index examples ==="
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/buffer_index/$name.sa2"
    expanded="$OUT/e33-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="
    if ! "$EXP" "$src" "$expanded" >"$OUT/e33-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e33-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e33-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e33-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e33-$name.stdout" 2>"$OUT/e33-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e33-$name.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== c03/c09 paired examples: sugar form == hand-written expansion ==="
for pair in "c03_for_sum:15" "c09_memaddr:10"; do
    IFS=':' read -r name want <<< "$pair"
    sugar="$HERE/compare/${name}.seg33.sugar.sa2"
    hand="$HERE/compare/${name}.expanded.sa"
    expanded="$OUT/e33-$name.sugar.sa"
    if ! "$EXP" "$sugar" "$expanded" >"$OUT/e33-$name.sugar.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e33-$name.sugar.expand.log"; fail=$((fail+1)); continue
    fi
    if ! cmp -s "$expanded" "$hand"; then
        echo "FAIL $name: sugar expansion differs from hand-written"
        diff -u "$hand" "$expanded" || true
        fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e33-$name.sugar.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e33-$name.sugar.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >/dev/null 2>"$OUT/e33-$name.sugar.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e33-$name.sugar.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: byte-identical; check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== loud-rejection negatives ==="
negatives=(
    "undeclared_read|x = data[i]|BufUndeclaredReceiver"
    "undeclared_write|data[i] = 1|BufUndeclaredReceiver"
    "nonbuffer_read|data = stack_alloc 40\n    x = data[0]|BufNotBufferBinding"
    "nonbuffer_write|data = stack_alloc 40\n    data[0] = 1|BufNotBufferBinding"
    "missing_type|buf data|BufMissingType"
    "missing_len|buf data i64|BufMissingLen"
    "bad_context|buf data i64 2 raw\n    x = 1 + data[0]|BufIndexBadContext"
    "malformed_index|buf data i64 2 raw\n    x = data[0 + 1]|BufIndexMalformed"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name body marker <<< "$entry"
    src="$OUT/e33-neg-$name.sa2"
    log="$OUT/e33-neg-$name.log"
    printf '@main() -> i32:\nL_ENTRY:\n    i = 0\n%b\n    return 0\n' "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e33-neg-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "$marker" "$log" && grep -q 'line [0-9]' "$log"; then
        echo "PASS neg_$name: rejected loudly (rc=$rc, $marker)"
        pass=$((pass+1))
    else
        echo "FAIL neg_$name: rc=$rc (expected non-zero + $marker + line number)"; cat "$log"
        fail=$((fail+1))
    fi
done

for name in neg_undeclared neg_nonbuffer; do
    src="$HERE/examples/buffer_index/$name.sa2"
    log="$OUT/e33-$name.log"
    set +e
    "$EXP" "$src" "$OUT/e33-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q 'line [0-9]' "$log"; then
        echo "PASS example_$name: rejected loudly (rc=$rc)"
        pass=$((pass+1))
    else
        echo "FAIL example_$name: rc=$rc (expected non-zero + line number)"; cat "$log"
        fail=$((fail+1))
    fi
done

echo "=== full no-buffer corpus: v12 vs v13 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/buffer_index/*" \
            -not -path "$HERE/compare/c03_for_sum.seg33.sugar.sa2" \
            -not -path "$HERE/compare/c09_memaddr.seg33.sugar.sa2" \
            -not -path "$HERE/examples/import_call/*" \
            -not -path "$HERE/examples/fnptr_call/*" \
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
    old_out="$OUT/e33-v12.sa"
    new_out="$OUT/e33-v13.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e33-v12.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e33-v13.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v12 rejected but v13 accepted: $src"
            fail=$((fail+1))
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
