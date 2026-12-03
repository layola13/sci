#!/usr/bin/env bash
# SA2 segment-25 acceptance: string literal sugar.
#   Positives: basic / escapes / empty / multi-use, plus the paired rewrite of
#   compare/c07_string.sa2. Every expansion must pass `sa check` and `sa run`
#   with the designed exit code; the paired sugar example must expand to the
#   committed c07 shape and run with the same exit code as the handwritten one.
#   Negatives: bad escape, invalid UTF-8, concatenation, call args, format
#   args, unbound receivers, mixed expressions, if condition — all must fail
#   loudly with a named error marker and a source line number.
#   Finally, every existing .sa2 without the new sugar expands byte-for-byte
#   identically under the immediate predecessor (v5) and v6.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v6"
OLD="$OUT/sa2expand_v5"
OLD_SRC="$OUT/expand_v5.zig"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v5 (segment 24, before string sugar) is the byte-for-byte oracle.
BASE_COMMIT=c9023dee
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(basic escape empty multiuse)
expect_rc=(5 9 1 6)
pass=0
fail=0

echo "=== positives: string examples ==="
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/string/$name.sa2"
    expanded="$OUT/e25-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e25-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e25-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e25-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e25-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e25-$name.stdout" 2>"$OUT/e25-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e25-$name.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== c07 paired example: sugar form == committed shape, same exit as handwritten ==="
sugar="$HERE/compare/c07_string.sugar.sa2"
sugar_sa="$HERE/compare/c07_string.sugar.expanded.sa"
hand="$HERE/compare/c07_string.sa2"
if ! "$EXP" "$sugar" "$OUT/e25-c07.sugar.sa" >"$OUT/e25-c07.expand.log" 2>&1; then
    echo "FAIL c07 sugar: expansion failed"; cat "$OUT/e25-c07.expand.log"; fail=$((fail+1))
else
    if ! cmp -s "$OUT/e25-c07.sugar.sa" "$sugar_sa"; then
        echo "FAIL c07 sugar: committed .expanded.sa is stale"
        diff -u "$sugar_sa" "$OUT/e25-c07.sugar.sa" || true
        fail=$((fail+1))
    elif ! "$SA" check "$OUT/e25-c07.sugar.sa" >"$OUT/e25-c07.check" 2>&1; then
        echo "FAIL c07 sugar: sa check failed"; cat "$OUT/e25-c07.check"; fail=$((fail+1))
    else
        set +e
        "$SA" run "$OUT/e25-c07.sugar.sa" >/dev/null 2>"$OUT/e25-c07.stderr"; src_rc=$?
        "$EXP" "$hand" "$OUT/e25-c07.hand.sa" >/dev/null 2>&1
        "$SA" check "$OUT/e25-c07.hand.sa" >/dev/null 2>&1
        "$SA" run "$OUT/e25-c07.hand.sa" >/dev/null 2>"$OUT/e25-c07-hand.stderr"; hand_rc=$?
        set -e
        if [[ "$src_rc" -ne 5 || "$hand_rc" -ne 5 ]]; then
            echo "FAIL c07: sugar exit=$src_rc handwritten exit=$hand_rc (expected 5/5)"
            cat "$OUT/e25-c07.stderr" "$OUT/e25-c07-hand.stderr" || true
            fail=$((fail+1))
        else
            echo "PASS c07: committed shape; check ok; sugar exit=$src_rc = handwritten exit=$hand_rc"
            pass=$((pass+1))
        fi
    fi
fi

echo "=== loud-rejection negatives ==="
negatives=(
    "bad_escape||    s = \"a\\q\"|StringEscapeUnsupported"
    "invalid_utf8||    s = \"\\xFF\"|StringLiteralInvalidUtf8"
    "concat||    s = \"a\" + \"b\"|StringLiteralBadContext"
    "call_arg||    r = call @f(\"abc\")|StringLiteralBadContext"
    "format_arg||    r = call @format(\"abc\")|StringLiteralBadContext"
    "unbound_len||    n = x.len|StringNotLiteralBound"
    "nonliteral_ptr|    x = call @f()|    p = x.ptr|StringNotLiteralBound"
    "mixed_expr|    s = \"abc\"|    n = s.len + 1|StringLiteralBadContext"
    "if_condition||if \"abc\" == x {|StringLiteralBadContext"
    "unterminated||    s = \"abc|StringLiteralBadContext"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name decl body marker <<< "$entry"
    src="$OUT/e25-neg-$name.sa2"
    log="$OUT/e25-neg-$name.log"
    printf '%b\n@main() -> i32:\nL_ENTRY:\n%b\n    return 0\n' "$decl" "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e25-neg-$name.sa" >"$log" 2>&1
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

echo "=== full no-string corpus: v5 vs v6 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/string/*" \
            -not -path "$HERE/compare/c07_string.sugar.sa2" \
            -not -path "$HERE/examples/string_receiver/*" \
            -not -path "$HERE/compare/c07_take.seg29.*" \
            -not -path "$HERE/compare/c07_string.seg29.sugar.sa2" \
            -not -path "$HERE/examples/vec/*" \
            -not -path "$HERE/compare/c06_vec.sugar.sa2" \
            -not -path "$HERE/examples/struct_field/*" \
            -not -path "$HERE/compare/c05_field.sugar.sa2" \
            -not -path "$HERE/examples/call/*" \
            -not -path "$HERE/compare/c07_call.seg31.sugar.sa2" \
            -not -path "$HERE/examples/sa_block/*" \
            -not -path "$HERE/compare/c07_take.seg32.embed.sa2" \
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
    old_out="$OUT/e25-v5.sa"
    new_out="$OUT/e25-v6.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e25-v5.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e25-v6.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v5 rejected but v6 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v5/v6 differ: $src (v5 rc=$orc, v6 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v5-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
