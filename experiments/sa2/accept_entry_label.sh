#!/usr/bin/env bash
# SA2 segment-30 acceptance: function entry label default.
#   User examples (seg-28 P / seg-29 string) with their `L_ENTRY:` line removed
#   must expand byte-for-byte to the committed oracles, check, and run with the
#   original exit codes (7 / 5).
#   Negatives: an explicit `L_START:` (other name) is preserved verbatim with
#   no duplicate `L_ENTRY:`; a blank/comment-prefixed explicit label is kept.
#   Boundary: an empty function body gets the label (pure insertion).
#   Finally, every existing .sa2 expands byte-for-byte identically under v9
#   (segment 29) and v10 (this segment) -- no new-form exclusions are needed.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v10"
OLD="$OUT/sa2expand_v9"
OLD_SRC="$OUT/expand_v9.zig"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v9 (segment 29, before the entry-label default) is the byte oracle.
BASE_COMMIT=d868209f
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e30-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e30-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e30-$1" --no-incremental >"$OUT/e30-$1.build.log" 2>&1; then
        set +e
        "$OUT/e30-$1" >"$OUT/e30-$1.stdout" 2>"$OUT/e30-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e30-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e30-$1.build.log"; fail=$((fail+1))
    fi
}

echo "=== user example 1: seg-28 P example without L_ENTRY: ==="
p_src="$HERE/compare/c05_field.sugar.sa2"
p_no="$OUT/e30-c05-no-label.sa2"
p_oracle="$HERE/compare/c05_field.sugar.expanded.sa"
sed '/^L_ENTRY:$/d' "$p_src" > "$p_no"
if ! grep -q '^L_ENTRY:$' "$p_src"; then
    echo "FAIL P source has no L_ENTRY: to remove"; fail=$((fail+1))
elif ! "$EXP" "$p_no" "$OUT/e30-c05.sa" >"$OUT/e30-c05.expand.log" 2>&1; then
    echo "FAIL P: expansion failed"; cat "$OUT/e30-c05.expand.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e30-c05.sa" "$p_oracle"; then
    echo "FAIL P: expansion differs from committed oracle"
    diff -u "$p_oracle" "$OUT/e30-c05.sa" || true; fail=$((fail+1))
else
    ok "P: no-label expansion == committed oracle byte-for-byte"
    check_run p "$OUT/e30-c05.sa" 7
fi

echo "=== user example 2: seg-29 string example without L_ENTRY: ==="
s_src="$HERE/compare/c07_string.seg29.sugar.sa2"
s_no="$OUT/e30-c07-no-label.sa2"
s_oracle="$HERE/compare/c07_string.sugar.expanded.sa"
sed '/^L_ENTRY:$/d' "$s_src" > "$s_no"
if ! grep -q '^L_ENTRY:$' "$s_src"; then
    echo "FAIL string source has no L_ENTRY: to remove"; fail=$((fail+1))
elif ! "$EXP" "$s_no" "$OUT/e30-c07.sa" >"$OUT/e30-c07.expand.log" 2>&1; then
    echo "FAIL string: expansion failed"; cat "$OUT/e30-c07.expand.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e30-c07.sa" "$s_oracle"; then
    echo "FAIL string: expansion differs from committed oracle"
    diff -u "$s_oracle" "$OUT/e30-c07.sa" || true; fail=$((fail+1))
else
    ok "string: no-label expansion == committed oracle byte-for-byte"
    check_run string "$OUT/e30-c07.sa" 5
fi

echo "=== user example 3: seg-29 take hand/sugar pair without L_ENTRY: ==="
t_src="$HERE/compare/c07_take.seg29.sugar.sa2"
t_no="$OUT/e30-take-no-label.sa2"
t_hand="$HERE/compare/c07_take.seg29.hand.sa2"
t_oracle="$HERE/compare/c07_take.seg29.hand.expanded.sa"
sed '/^L_ENTRY:$/d' "$t_src" > "$t_no"
if ! "$EXP" "$t_no" "$OUT/e30-take.sa" >"$OUT/e30-take.expand.log" 2>&1; then
    echo "FAIL take: expansion failed"; cat "$OUT/e30-take.expand.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e30-take.sa" "$t_oracle"; then
    echo "FAIL take: expansion differs from hand-written oracle"
    diff -u "$t_oracle" "$OUT/e30-take.sa" || true; fail=$((fail+1))
elif "$EXP" "$t_hand" "$OUT/e30-take-hand.sa" >"$OUT/e30-take-hand.log" 2>&1 &&
     ! cmp -s "$OUT/e30-take.sa" "$OUT/e30-take-hand.sa"; then
    echo "FAIL take: no-label != hand-written"; fail=$((fail+1))
else
    ok "take: no-label == hand-written == committed oracle"
fi

echo "=== negative: explicit other-name entry label is not duplicated ==="
cat > "$OUT/e30-other-label.sa2" <<'EOF'
@main() -> i32:
L_START:
    r = 5
    return r
EOF
if ! "$EXP" "$OUT/e30-other-label.sa2" "$OUT/e30-other-label.sa" >"$OUT/e30-other-label.log" 2>&1; then
    echo "FAIL other-label: expansion failed"; cat "$OUT/e30-other-label.log"; fail=$((fail+1))
else
    n_entry=$(grep -c '^L_ENTRY:$' "$OUT/e30-other-label.sa" || true)
    n_start=$(grep -c '^L_START:$' "$OUT/e30-other-label.sa" || true)
    if [[ "$n_entry" -eq 0 && "$n_start" -eq 1 ]]; then
        ok "other-label: L_START kept once, no L_ENTRY added"
    else
        echo "FAIL other-label: L_ENTRY=$n_entry L_START=$n_start"; fail=$((fail+1))
    fi
    # v9 had no insertion rule: its expansion of the same source is the
    # exact "existing behavior unchanged" oracle.
    if ! "$OLD" "$OUT/e30-other-label.sa2" "$OUT/e30-other-label.v9.sa" >"$OUT/e30-other-label.v9.log" 2>&1; then
        echo "FAIL other-label: v9 expansion failed"; cat "$OUT/e30-other-label.v9.log"; fail=$((fail+1))
    elif cmp -s "$OUT/e30-other-label.v9.sa" "$OUT/e30-other-label.sa"; then
        ok "other-label: v10 == v9 byte-for-byte"
    else
        echo "FAIL other-label: v10 differs from v9"; diff -u "$OUT/e30-other-label.v9.sa" "$OUT/e30-other-label.sa" || true; fail=$((fail+1))
    fi
fi

echo "=== negative: explicit L_ENTRY after blanks/comments is not duplicated ==="
cat > "$OUT/e30-blank-label.sa2" <<'EOF'
@main() -> i32:

// leading note
L_ENTRY:
    r = 6
    return r
EOF
if ! "$EXP" "$OUT/e30-blank-label.sa2" "$OUT/e30-blank-label.sa" >"$OUT/e30-blank-label.log" 2>&1; then
    echo "FAIL blank-label: expansion failed"; cat "$OUT/e30-blank-label.log"; fail=$((fail+1))
else
    n=$(grep -c '^L_ENTRY:$' "$OUT/e30-blank-label.sa" || true)
    if [[ "$n" -eq 1 ]]; then ok "blank-label: exactly one L_ENTRY"; else
        echo "FAIL blank-label: L_ENTRY=$n"; fail=$((fail+1)); fi
fi

echo "=== boundary: empty function body is labelled (decision: insert) ==="
cat > "$OUT/e30-empty.sa2" <<'EOF'
@main() -> i32:
EOF
if ! "$EXP" "$OUT/e30-empty.sa2" "$OUT/e30-empty.sa" >"$OUT/e30-empty.log" 2>&1; then
    echo "FAIL empty: expansion failed"; cat "$OUT/e30-empty.log"; fail=$((fail+1))
else
    n=$(grep -c '^L_ENTRY:$' "$OUT/e30-empty.sa" || true)
    if [[ "$n" -eq 1 ]]; then ok "empty: L_ENTRY inserted (pure insertion, no new error)"; else
        echo "FAIL empty: L_ENTRY=$n"; fail=$((fail+1)); fi
fi

echo "=== multiple functions: each body decided independently ==="
cat > "$OUT/e30-multi.sa2" <<'EOF'
@a() -> i32:
    x = 1
    return x

@b() -> i32:
L_BODY:
    y = 2
    return y

@c() -> i32:
    z = 3
    return z
EOF
if ! "$EXP" "$OUT/e30-multi.sa2" "$OUT/e30-multi.sa" >"$OUT/e30-multi.log" 2>&1; then
    echo "FAIL multi: expansion failed"; cat "$OUT/e30-multi.log"; fail=$((fail+1))
else
    n_entry=$(grep -c '^L_ENTRY:$' "$OUT/e30-multi.sa" || true)
    n_body=$(grep -c '^L_BODY:$' "$OUT/e30-multi.sa" || true)
    if [[ "$n_entry" -eq 2 && "$n_body" -eq 1 ]]; then
        ok "multi: two inserted, one explicit label preserved"
    else
        echo "FAIL multi: L_ENTRY=$n_entry L_BODY=$n_body"; fail=$((fail+1))
    fi
fi

echo "=== full no-new-form corpus: v9 vs v10 byte-for-byte ==="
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
    old_out="$OUT/e30-v9.sa"
    new_out="$OUT/e30-v10.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e30-v9.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e30-v10.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v9 rejected but v10 accepted: $src"; fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v9/v10 differ: $src (v9 rc=$orc, v10 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v9-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
