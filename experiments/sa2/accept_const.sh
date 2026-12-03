#!/usr/bin/env bash
# SA2 segment-21 acceptance: `const NAME = <literal>` whole-word erasure.
#   6 positives: file-scope const into expression / memory_addr offset /
#   condition, block-scope const, shadowing, chain reference. For each, the
#   const form and its literal-spelling baseline must expand byte-identically,
#   pass `sa check`, and run with the same exit/stdout.
#   Loud-rejection negatives: non-literal RHS (expression / call), cycle,
#   undeclared chain reference, chain use-before-declaration, redefinition,
#   use-before-declaration, typed annotation, non-declaration position.
#   Finally, the full no-struct corpus is compared byte-for-byte against the
#   immediate predecessor (v4 at segment 23): every file that v4 expands must
#   come out identical under v5, with no change of success/failure status.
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
# The immediate pre-struct expander (segment 23, v4) is the byte-for-byte
# compatibility oracle. Pin its commit so the check stays valid after this
# segment is committed locally.
BASE_COMMIT=b7c8af2d
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(expr memaddr cond block shadow chain)
pass=0
fail=0

echo "=== positives: const form == literal spelling ==="
for name in "${names[@]}"; do
    src="$HERE/examples/const/$name.sa2"
    lit="$HERE/examples/const/$name.lit.sa2"
    expanded="$OUT/e21-$name.expanded.sa"
    lit_expanded="$OUT/e21-$name.lit.expanded.sa"
    echo "=== $name ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e21-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion of const form failed"; cat "$OUT/e21-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$EXP" "$lit" "$lit_expanded" >"$OUT/e21-$name.lit.expand.log" 2>&1; then
        echo "FAIL $name: expansion of literal baseline failed"; cat "$OUT/e21-$name.lit.expand.log"; fail=$((fail+1)); continue
    fi
    if ! cmp -s "$expanded" "$lit_expanded"; then
        echo "FAIL $name: const expansion is not byte-identical to the literal spelling"
        diff -u "$lit_expanded" "$expanded" || true
        fail=$((fail+1)); continue
    fi
    echo "  substitution: byte-identical to literal spelling"

    if ! "$SA" check "$expanded" >"$OUT/e21-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e21-$name.check"; fail=$((fail+1)); continue
    fi

    set +e
    "$SA" run "$expanded" >"$OUT/e21-$name.stdout" 2>"$OUT/e21-$name.stderr"; crc=$?
    "$SA" run "$lit_expanded" >"$OUT/e21-$name.lit.stdout" 2>"$OUT/e21-$name.lit.stderr"; lrc=$?
    set -e
    if [[ "$crc" -eq "$lrc" ]] && cmp -s "$OUT/e21-$name.stdout" "$OUT/e21-$name.lit.stdout"; then
        echo "PASS $name: byte-identical; check ok; exit=$crc"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit const=$crc literal=$lrc"
        echo "  const stderr: $(cat "$OUT/e21-$name.stderr")"
        echo "  lit   stderr: $(cat "$OUT/e21-$name.lit.stderr")"
        fail=$((fail+1))
    fi
done

echo "=== loud-rejection negatives ==="
negatives=(
    "nonliteral_expr|    const A = 1 + 2|ConstNonLiteralRhs"
    "nonliteral_call|    const A = call @f()|ConstNonLiteralRhs"
    "cycle_self|    const A = A|ConstCycle"
    "undeclared_chain|    const A = B|ConstUndeclaredRef"
    "chain_use_before|    const A = B\n    const B = 2|ConstUseBeforeDecl"
    "redefinition|    const A = 1\n    const A = 2|ConstRedefinition"
    "use_before_decl|    x = A + 1\n    const A = 2|ConstUseBeforeDecl"
    "typed_annotation|    const A: i64 = 1|ConstTypedAnnotation"
    "non_decl|    x = const A = 1|ConstNotDecl"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name body marker <<< "$entry"
    src="$OUT/e21-neg-$name.sa2"
    log="$OUT/e21-neg-$name.log"
    printf '@main() -> i32:\nL_ENTRY:\n%b\n    return 0\n' "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e21-neg-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "$marker" "$log"; then
        echo "PASS neg_$name: rejected loudly (rc=$rc, $marker)"
        pass=$((pass+1))
    else
        echo "FAIL neg_$name: rc=$rc (expected non-zero + $marker)"; cat "$log"
        fail=$((fail+1))
    fi
done

echo "=== full no-struct corpus: v4 vs v5 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/const/*" \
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
    old_out="$OUT/e21-v4.sa"
    new_out="$OUT/e21-v5.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e21-v4.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e21-v5.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        # v4 rejected this file (boundary fixture); v5 must still reject it.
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
