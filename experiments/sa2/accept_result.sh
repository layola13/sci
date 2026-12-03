#!/usr/bin/env bash
# SA2 segment-40 acceptance: built-in Result and postfix ?.
#   Positives: the ? Ok path, the ? Err early-return path, and the equivalent
#   hand-written `match` form must expand byte-for-byte to hand-written SA
#   oracles, `sa check`, and `sa build-exe` run with the expected exit codes.
#   The ? expansion and the hand-written match expansion must be identical.
#   Negatives: ? outside a Result function, ? on a non-Result binding, and a
#   mismatched Ok/Err payload -- each loud, named, line-numbered.
#   The three positives are rejected by v16, proving they depend on this form.
#   Finally every no-new-form .sa2 expands byte-for-byte identically under
#   v16 (segment 39) and v17 (this segment).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v17"
OLD="$OUT/sa2expand_v16"
OLD_SRC="$OUT/expand_v16.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
BASE_COMMIT=07bc62f7
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e40-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e40-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e40-$1.bin" --no-incremental >"$OUT/e40-$1.build.log" 2>&1; then
        set +e
        "$OUT/e40-$1.bin" >"$OUT/e40-$1.stdout" 2>"$OUT/e40-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e40-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e40-$1.build.log"; fail=$((fail+1))
    fi
}

check_positive() {
    # $1 = label, $2 = .sa2 source, $3 = oracle, $4 = exit code
    if ! "$EXP" "$2" "$OUT/e40-$1.sa" >"$OUT/e40-$1.expand.log" 2>&1; then
        echo "FAIL $1: expansion failed"; cat "$OUT/e40-$1.expand.log"; fail=$((fail+1)); return 1
    fi
    if ! cmp -s "$OUT/e40-$1.sa" "$3"; then
        echo "FAIL $1: expansion differs from hand-written oracle"
        diff -u "$3" "$OUT/e40-$1.sa" || true; fail=$((fail+1)); return 1
    fi
    ok "$1: expansion == hand-written SA byte-for-byte"
    check_run "$1" "$OUT/e40-$1.sa" "$4"
}

expect_reject() {
    # $1 = label, $2 = .sa2 source, $3 = named error, $4 = offending name
    if "$EXP" "$2" "$OUT/e40-$1.sa" >"$OUT/e40-$1.log" 2>&1; then
        echo "FAIL $1: expected loud rejection but expansion succeeded"; fail=$((fail+1)); return 1
    fi
    if grep -q "$3" "$OUT/e40-$1.log" && grep -q "name '$4'" "$OUT/e40-$1.log" &&
       grep -q 'line ' "$OUT/e40-$1.log"; then
        ok "$1: rc=1, named $3 with '$4' + source line"
    else
        echo "FAIL $1: missing diagnostic $3 / '$4'"; cat "$OUT/e40-$1.log"; fail=$((fail+1))
    fi
}

echo "=== positives: Result Ok / Err / hand-written match ==="
check_positive happy "$HERE/examples/result/happy.sa2" \
    "$HERE/compare/c21_result_happy.seg40.expanded.sa" 7
check_positive early_err "$HERE/examples/result/early_err.sa2" \
    "$HERE/compare/c22_result_early_err.seg40.expanded.sa" 36
check_positive handwritten_match "$HERE/examples/result/handwritten_match.sa2" \
    "$HERE/compare/c21_result_happy.seg40.expanded.sa" 7

echo "=== ? expansion == hand-written match expansion ==="
if cmp -s "$OUT/e40-happy.sa" "$OUT/e40-handwritten_match.sa"; then
    ok "happy ? expansion is byte-identical to hand-written match expansion"
else
    echo "FAIL: ? form differs from hand-written match form"
    diff -u "$OUT/e40-handwritten_match.sa" "$OUT/e40-happy.sa" || true; fail=$((fail+1))
fi

echo "=== positives depend on the new form (v16 rejects all three) ==="
for name in happy early_err handwritten_match; do
    set +e
    "$OLD" "$HERE/examples/result/$name.sa2" "$OUT/e40-v16-$name.sa" >"$OUT/e40-v16-$name.log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then ok "v16 rejects $name"; else
        echo "FAIL v16 accepted $name (not a new form)"; fail=$((fail+1))
    fi
done

echo "=== negative: ? in a function not declared to return Result ==="
cat > "$OUT/e40-neg-outside.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    n = 5
    x = n?
    return x
EOF
expect_reject outside "$OUT/e40-neg-outside.sa2" QuestionOutsideResultFn x

echo "=== negative: ? on a binding not provably Result ==="
cat > "$OUT/e40-neg-subject.sa2" <<'EOF'
@main() -> Result(i64):
L_ENTRY:
    n = 5
    x = n?
    return x
EOF
expect_reject subject "$OUT/e40-neg-subject.sa2" QuestionSubjectNotResult n

echo "=== negative: Ok payload does not match the declared type ==="
cat > "$OUT/e40-neg-payload.sa2" <<'EOF'
@main() -> Result(i64):
L_ENTRY:
    r = Ok(5 as ptr)
    return r
EOF
expect_reject payload "$OUT/e40-neg-payload.sa2" ResultPayloadTypeMismatch Ok

echo "=== no-new-form corpus: v16 vs v17 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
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
    old_out="$OUT/e40-v16.sa"
    new_out="$OUT/e40-v17.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e40-v16.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e40-v17.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v16 rejected but v17 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v16/v17 differ: $src (v16 rc=$orc, v17 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v16-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
