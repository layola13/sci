#!/usr/bin/env bash
# SA2 segment-28 acceptance: struct field dot access.
#   Positives: c05 rewritten with `p.x` / `p.x = x2` (byte-identical to the
#   hand-written offset expansion), plus declaration-order slots with an
#   expression field write. Every expansion must pass `sa check` and `sa run`.
#   Negatives: undeclared receiver, unknown field, chain, struct-typed field,
#   non-struct receiver and bad contexts must fail loudly with a named marker
#   and a source line number.
#   Finally, every existing .sa2 without the new field form must expand
#   byte-for-byte identically under the old (v7) and new (v8) expander.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"
OLD="$OUT/sa2expand_v7"
OLD_SRC="$OUT/expand_v7.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v7 (segment 27, before field access) is the byte-for-byte oracle.
BASE_COMMIT=1a2c80bc
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(basic offsets)
expect_rc=(7 7)
pass=0
fail=0

echo "=== positives: struct_field examples ==="
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/struct_field/$name.sa2"
    expanded="$OUT/e28-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e28-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e28-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e28-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e28-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e28-$name.stdout" 2>"$OUT/e28-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e28-$name.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== c05 paired example: field form == handwritten offset form byte-for-byte ==="
sugar="$HERE/compare/c05_field.sugar.sa2"
sugar_sa="$HERE/compare/c05_field.sugar.expanded.sa"
hand="$HERE/compare/c05_struct_field.expanded.sa"
if ! "$EXP" "$sugar" "$OUT/e28-c05.sugar.sa" >"$OUT/e28-c05.expand.log" 2>&1; then
    echo "FAIL c05: expansion failed"; cat "$OUT/e28-c05.expand.log"; fail=$((fail+1))
else
    if ! cmp -s "$OUT/e28-c05.sugar.sa" "$hand"; then
        echo "FAIL c05: sugar expansion differs from handwritten c05"
        diff -u "$hand" "$OUT/e28-c05.sugar.sa" || true
        fail=$((fail+1))
    elif ! cmp -s "$sugar_sa" "$OUT/e28-c05.sugar.sa"; then
        echo "FAIL c05: committed .expanded.sa is stale"
        fail=$((fail+1))
    elif ! "$SA" check "$OUT/e28-c05.sugar.sa" >"$OUT/e28-c05.check" 2>&1; then
        echo "FAIL c05: sa check failed"; cat "$OUT/e28-c05.check"; fail=$((fail+1))
    else
        set +e
        "$SA" run "$OUT/e28-c05.sugar.sa" >/dev/null 2>"$OUT/e28-c05.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq 7 ]]; then
            echo "PASS c05: byte-identical; check ok; exit=$rc"
            pass=$((pass+1))
        else
            echo "FAIL c05: exit=$rc expected=7"; cat "$OUT/e28-c05.stderr"; fail=$((fail+1))
        fi
    fi
fi

echo "=== loud-rejection negatives ==="
negatives=(
    "unbound_receiver|struct P { x: i64 }\n    q = call @f()\n    y = q.x|StructFieldReceiverNotDeclared"
    "unknown_field|struct P { x: i64 }\n    p = P { x: 1 }\n    y = p.z|StructFieldUnknown"
    "chain_read|struct I { a: i64 }\nstruct O { h: I }\n    o = O { h: I { a: 1 } }\n    y = o.h.a|StructFieldChainUnsupported"
    "chain_write|struct I { a: i64 }\nstruct O { h: I }\n    o = O { h: I { a: 1 } }\n    o.h.a = 3|StructFieldChainUnsupported"
    "struct_typed_read|struct I { a: i64 }\nstruct O { h: I }\n    o = O { h: I { a: 1 } }\n    y = o.h|StructFieldTypeNotReleased"
    "struct_typed_write|struct I { a: i64 }\nstruct O { h: I }\n    o = O { h: I { a: 1 } }\n    o.h = o.h|StructFieldTypeNotReleased"
    "nonstruct_write|q = call @f()\n    q.x = 3|StructFieldReceiverNotDeclared"
    "unknown_write|struct P { x: i64 }\n    p = P { x: 1 }\n    p.z = 3|StructFieldUnknown"
    "bad_context_arg|struct P { x: i64 }\n    p = P { x: 1 }\n    y = call @f(p.x)|StructFieldBadContext"
    "bad_context_mixed|struct P { x: i64 }\n    p = P { x: 1 }\n    y = p.x + 1|StructFieldBadContext"
    "bad_context_compound|struct P { x: i64 }\n    p = P { x: 1 }\n    p.x += 1|StructFieldBadContext"
    "bad_context_cond|struct P { x: i64 }\n    p = P { x: 1 }\n    if p.x {\n        return 1\n    }\n    return 0|StructFieldBadContext"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name body marker <<< "$entry"
    src="$OUT/e28-neg-$name.sa2"
    log="$OUT/e28-neg-$name.log"
    printf '@main() -> i32:\nL_ENTRY:\n%b\n    return 0\n' "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e28-neg-$name.sa" >"$log" 2>&1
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

echo "=== full no-field corpus: v7 vs v8 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/struct_field/*" \
            -not -path "$HERE/compare/c05_field.sugar.sa2" \
            -not -path "$HERE/examples/struct/*" \
            -not -path "$HERE/examples/string/*" \
            -not -path "$HERE/examples/string_receiver/*" \
            -not -path "$HERE/compare/c07_take.seg29.*" \
            -not -path "$HERE/compare/c07_string.seg29.sugar.sa2" \
            -not -path "$HERE/examples/vec/*" \
            -not -path "$HERE/compare/c05_struct_field.sugar.sa2" \
            -not -path "$HERE/compare/c07_string.sugar.sa2" \
            -not -path "$HERE/compare/c06_vec.sugar.sa2" \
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
    old_out="$OUT/e28-v7.sa"
    new_out="$OUT/e28-v8.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e28-v7.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e28-v8.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v7 rejected but v8 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v7/v8 differ: $src (v7 rc=$orc, v8 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v7-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
