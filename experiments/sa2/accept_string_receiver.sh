#!/usr/bin/env bash
# SA2 segment-29 acceptance: provable string receivers.
#   Positives: a `: string` parameter with .len/.ptr, and whole-RHS copies of
#   a provable parameter. Both must check, run with the designed exit code,
#   and the block-two paired example must build-exe + run with exit 5.
#   Pairs: user block one (hand vs rewritten) and user block two (rewritten
#   vs the committed segment-25 c07 expansion) must be byte-identical.
#   Negatives: unannotated ptr parameter, unprovable binding, unknown member,
#   member write, cross-function leak, bad context — all loud + line-numbered.
#   Finally, every existing .sa2 without the new sugar expands byte-for-byte
#   identically under the immediate predecessor (v8) and v9.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v9"
OLD="$OUT/sa2expand_v8"
OLD_SRC="$OUT/expand_v8.zig"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v8 (segment 28, before string-receiver widening) is the byte oracle.
BASE_COMMIT=2e6e6060
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

echo "=== positives: provable string receivers ==="
names=(param copy)
expect_rc=(5 6)
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/string_receiver/$name.sa2"
    expanded="$OUT/e29-$name.expanded.sa"
    if ! "$EXP" "$src" "$expanded" >"$OUT/e29-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e29-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e29-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e29-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e29-$name.stdout" 2>"$OUT/e29-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e29-$name.stderr"; fail=$((fail+1)); continue
    fi
    ok "$name: check ok; exit=$rc"
done

echo "=== user block one: hand-written vs rewritten, byte-for-byte ==="
hand="$HERE/compare/c07_take.seg29.hand.sa2"
sugar="$HERE/compare/c07_take.seg29.sugar.sa2"
if ! "$EXP" "$hand" "$OUT/e29-take.hand.sa" >"$OUT/e29-take.hand.log" 2>&1 ||
   ! "$EXP" "$sugar" "$OUT/e29-take.sugar.sa" >"$OUT/e29-take.sugar.log" 2>&1; then
    echo "FAIL block1: expansion failed"; cat "$OUT/e29-take.hand.log" "$OUT/e29-take.sugar.log"; fail=$((fail+1))
else
    for side in hand sugar; do
        if ! cmp -s "$OUT/e29-take.$side.sa" "$HERE/compare/c07_take.seg29.$side.expanded.sa"; then
            echo "FAIL block1 $side: committed .expanded.sa is stale"
            diff -u "$HERE/compare/c07_take.seg29.$side.expanded.sa" "$OUT/e29-take.$side.sa" || true
            fail=$((fail+1))
        elif ! "$SA" check "$OUT/e29-take.$side.sa" >"$OUT/e29-take.$side.check" 2>&1; then
            echo "FAIL block1 $side: sa check failed"; cat "$OUT/e29-take.$side.check"; fail=$((fail+1))
        else
            ok "block1 $side: committed shape; check ok"
        fi
    done
    if cmp -s "$OUT/e29-take.hand.sa" "$OUT/e29-take.sugar.sa"; then
        ok "block1: rewritten == hand-written byte-for-byte"
    else
        echo "FAIL block1: byte mismatch"; diff -u "$OUT/e29-take.hand.sa" "$OUT/e29-take.sugar.sa" || true; fail=$((fail+1))
    fi
fi

echo "=== user block two: rewritten == committed c07 expansion, build-exe run = 5 ==="
sugar2="$HERE/compare/c07_string.seg29.sugar.sa2"
oracle="$HERE/compare/c07_string.sugar.expanded.sa"
if ! "$EXP" "$sugar2" "$OUT/e29-block2.sa" >"$OUT/e29-block2.expand.log" 2>&1; then
    echo "FAIL block2: expansion failed"; cat "$OUT/e29-block2.expand.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e29-block2.sa" "$oracle"; then
    echo "FAIL block2: differs from the committed segment-25 expansion"
    diff -u "$oracle" "$OUT/e29-block2.sa" || true
    fail=$((fail+1))
elif ! "$SA" check "$OUT/e29-block2.sa" >"$OUT/e29-block2.check" 2>&1; then
    echo "FAIL block2: sa check failed"; cat "$OUT/e29-block2.check"; fail=$((fail+1))
else
    ok "block2: rewritten == committed c07 expansion; check ok"
    if "$SA" build-exe "$OUT/e29-block2.sa" -o "$OUT/e29-block2" --no-incremental >"$OUT/e29-block2.build.log" 2>&1; then
        set +e
        "$OUT/e29-block2" >"$OUT/e29-block2.stdout" 2>"$OUT/e29-block2.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq 5 ]]; then ok "block2: build-exe run exit=5"; else
            echo "FAIL block2: run exit=$rc expected=5"; cat "$OUT/e29-block2.stderr"; fail=$((fail+1)); fi
    else
        echo "FAIL block2: build-exe failed"; cat "$OUT/e29-block2.build.log"; fail=$((fail+1))
    fi
fi

echo "=== loud-rejection negatives ==="
negatives=(
    "unannotated_param|@take(sl: ptr) -> i64:|    n = sl.len|StringNotLiteralBound"
    "unprovable_binding|@main() -> i32:|    x = call @f()\\n    p = x.ptr|StringNotLiteralBound"
    "unknown_member|@take(sl: string) -> i64:|    n = sl.bytes|StringFieldUnknown"
    "member_write|@take(sl: string) -> i64:|    sl.bytes = 3|StringFieldUnknown"
    "cross_fn_leak|@one(sl: string) -> i64:|    n = sl.len\\n@two(sl: ptr) -> i64:\\n    m = sl.len|StringNotLiteralBound"
    "bad_context|@take(sl: string) -> i64:|    t = sl\\n    r = call @f(t.len)|StringLiteralBadContext"
    "unprovable_copy|@take(sl: ptr) -> i64:|    t = sl\\n    n = t.len|StringNotLiteralBound"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name decl body marker <<< "$entry"
    src="$OUT/e29-neg-$name.sa2"
    log="$OUT/e29-neg-$name.log"
    printf '@import "sa_std/core/slice/slice.sa"\n\n%b\nL_ENTRY:\n%b\n    return 0\n' "$decl" "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e29-neg-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "$marker" "$log" && grep -q 'line [0-9]' "$log"; then
        ok "neg_$name: rejected loudly (rc=$rc, $marker)"
    else
        echo "FAIL neg_$name: rc=$rc (expected non-zero + $marker + line number)"; cat "$log"; fail=$((fail+1))
    fi
done

echo "=== full no-new-form corpus: v8 vs v9 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/string_receiver/*" \
            -not -path "$HERE/compare/c07_take.seg29.*" \
            -not -path "$HERE/compare/c07_string.seg29.sugar.sa2" \
            -not -path "$HERE/examples/string/*" \
            -not -path "$HERE/compare/c07_string.sugar.sa2" \
            -not -path "$HERE/examples/vec/*" \
            -not -path "$HERE/compare/c06_vec.sugar.sa2" \
            -not -path "$HERE/examples/struct_field/*" \
            -not -path "$HERE/compare/c05_field.sugar.sa2" \
            -not -path "$HERE/examples/struct/*" \
            -not -path "$HERE/compare/c05_struct_field.sugar.sa2" \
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
    old_out="$OUT/e29-v8.sa"
    new_out="$OUT/e29-v9.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e29-v8.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e29-v9.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v8 rejected but v9 accepted: $src"; fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v8/v9 differ: $src (v8 rc=$orc, v9 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v8-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
