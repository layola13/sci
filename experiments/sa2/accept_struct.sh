#!/usr/bin/env bash
# SA2 segment-24 acceptance: struct declaration + literal sugar.
#   Positives: c05 rewritten with the literal (byte-identical to the
#   handwritten c05 expansion), nested literal, expression/call field values,
#   omitted-field zero fill. Every expansion must pass `sa check` and `sa run`
#   with the designed exit code.
#   Negatives: unknown field, duplicate field, type mismatch (cast/string/
#   nested-type), unsupported field type, bad contexts — all must fail loudly
#   with the named error marker and a source line number.
#   Finally, every existing .sa2 without a struct declaration/literal must
#   expand byte-for-byte identically under the old (v4) and new (v5) expander.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"
OLD="$OUT/sa2expand_v4"
OLD_SRC="$OUT/expand_v4.zig"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v4 (segment 23, before struct sugar) is the byte-for-byte oracle.
BASE_COMMIT=b7c8af2d
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(basic nested expr_field missing)
expect_rc=(7 11 16 7)
pass=0
fail=0

echo "=== positives: struct examples ==="
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/struct/$name.sa2"
    expanded="$OUT/e24-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e24-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e24-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e24-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e24-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e24-$name.stdout" 2>"$OUT/e24-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e24-$name.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== c05 paired example: sugar form == handwritten form byte-for-byte ==="
sugar="$HERE/compare/c05_struct_field.sugar.sa2"
sugar_sa="$HERE/compare/c05_struct_field.sugar.expanded.sa"
hand="$HERE/compare/c05_struct_field.expanded.sa"
if ! "$EXP" "$sugar" "$OUT/e24-c05.sugar.sa" >"$OUT/e24-c05.expand.log" 2>&1; then
    echo "FAIL c05: expansion failed"; cat "$OUT/e24-c05.expand.log"; fail=$((fail+1))
else
    if ! cmp -s "$OUT/e24-c05.sugar.sa" "$hand"; then
        echo "FAIL c05: sugar expansion differs from handwritten c05"
        diff -u "$hand" "$OUT/e24-c05.sugar.sa" || true
        fail=$((fail+1))
    elif ! cmp -s "$sugar_sa" "$OUT/e24-c05.sugar.sa"; then
        echo "FAIL c05: committed .expanded.sa is stale"
        fail=$((fail+1))
    elif ! "$SA" check "$OUT/e24-c05.sugar.sa" >"$OUT/e24-c05.check" 2>&1; then
        echo "FAIL c05: sa check failed"; cat "$OUT/e24-c05.check"; fail=$((fail+1))
    else
        set +e
        "$SA" run "$OUT/e24-c05.sugar.sa" >/dev/null 2>"$OUT/e24-c05.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq 7 ]]; then
            echo "PASS c05: byte-identical; check ok; exit=$rc"
            pass=$((pass+1))
        else
            echo "FAIL c05: exit=$rc expected=7"; cat "$OUT/e24-c05.stderr"; fail=$((fail+1))
        fi
    fi
fi

echo "=== loud-rejection negatives ==="
negatives=(
    "unknown_field|struct P { x: i64, y: i64 }|    p = P { x: 1, z: 2 }|StructUnknownField"
    "duplicate_field|struct P { x: i64, y: i64 }|    p = P { x: 1, x: 2 }|StructLiteralDuplicateField"
    "dup_decl_field|struct P { x: i64, x: i64 }|    return 0|StructDuplicateField"
    "cast_mismatch|struct P { x: i64 }|    p = P { x: 1 as i32 }|StructFieldTypeMismatch"
    "string_value|struct P { x: i64 }|    p = P { x: \"s\" }|StructFieldTypeMismatch"
    "nested_type_mismatch|struct I { a: i64 }\nstruct J { b: i64 }\nstruct O { h: I }|    o = O { h: J { b: 1 } }|StructFieldTypeMismatch"
    "unsupported_type|struct P { x: i32 }|    return 0|StructFieldTypeUnsupported"
    "bad_context_if|struct P { x: i64 }|if P {|StructLiteralBadContext"
    "bad_context_arg|struct P { x: i64 }|    y = call @f(P { x: 1 })|StructLiteralBadContext"
    "mixed_expression|struct P { x: i64 }|    y = P { x: 1 } + 2|StructLiteralMalformed"
    "undeclared_type||    y = Q { x: 1 }|StructUndeclaredType"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name decl body marker <<< "$entry"
    src="$OUT/e24-neg-$name.sa2"
    log="$OUT/e24-neg-$name.log"
    printf '%b\n@main() -> i32:\nL_ENTRY:\n%b\n    return 0\n' "$decl" "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e24-neg-$name.sa" >"$log" 2>&1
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

echo "=== full no-struct corpus: v4 vs v5 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/struct/*" \
            -not -path "$HERE/examples/string/*" \
            -not -path "$HERE/examples/string_receiver/*" \
            -not -path "$HERE/compare/c07_take.seg29.*" \
            -not -path "$HERE/compare/c07_string.seg29.sugar.sa2" \
            -not -path "$HERE/compare/c05_struct_field.sugar.sa2" \
            -not -path "$HERE/compare/c07_string.sugar.sa2" \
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
    old_out="$OUT/e24-v4.sa"
    new_out="$OUT/e24-v5.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e24-v4.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e24-v5.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v4 rejected but v5 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v4/v5 differ: $src (v4 rc=$orc, v5 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v4-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
