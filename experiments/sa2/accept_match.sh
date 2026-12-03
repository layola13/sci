#!/usr/bin/env bash
# SA2 segment-39 acceptance: match dispatch over declared enums.
#   Positives: three matches (nested if + early return, arm-local Vec binding
#   auto-released at scope exit, and a two-payload arm plus wildcard) must
#   expand byte-for-byte to hand-written SA oracles, `sa check`, and
#   `sa build-exe` run with the expected exit codes.
#   Negatives: unknown variant, duplicate variant, wrong binding count,
#   non-enum subject, undeclared subject, non-exhaustive (with the missing
#   variants named), wildcard-not-last and duplicate wildcard -- each loud,
#   named, line-numbered.
#   The three positives are rejected by v15, proving they depend on the form.
#   Finally every no-new-form .sa2 expands byte-for-byte identically under
#   v15 (segment 38) and v16 (this segment).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v16"
OLD="$OUT/sa2expand_v15"
OLD_SRC="$OUT/expand_v15.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
BASE_COMMIT=bdff609b
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e39-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e39-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e39-$1.bin" --no-incremental >"$OUT/e39-$1.build.log" 2>&1; then
        set +e
        "$OUT/e39-$1.bin" >"$OUT/e39-$1.stdout" 2>"$OUT/e39-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e39-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e39-$1.build.log"; fail=$((fail+1))
    fi
}

check_positive() {
    # $1 = label, $2 = .sa2 source, $3 = oracle, $4 = exit code
    if ! "$EXP" "$2" "$OUT/e39-$1.sa" >"$OUT/e39-$1.expand.log" 2>&1; then
        echo "FAIL $1: expansion failed"; cat "$OUT/e39-$1.expand.log"; fail=$((fail+1)); return 1
    fi
    if ! cmp -s "$OUT/e39-$1.sa" "$3"; then
        echo "FAIL $1: expansion differs from hand-written oracle"
        diff -u "$3" "$OUT/e39-$1.sa" || true; fail=$((fail+1)); return 1
    fi
    ok "$1: expansion == hand-written SA byte-for-byte"
    check_run "$1" "$OUT/e39-$1.sa" "$4"
}

expect_reject() {
    # $1 = label, $2 = .sa2 source, $3 = named error, $4 = offending name
    if "$EXP" "$2" "$OUT/e39-$1.sa" >"$OUT/e39-$1.log" 2>&1; then
        echo "FAIL $1: expected loud rejection but expansion succeeded"; fail=$((fail+1)); return 1
    fi
    if grep -q "$3" "$OUT/e39-$1.log" && grep -q "name '$4'" "$OUT/e39-$1.log" &&
       grep -q 'line ' "$OUT/e39-$1.log"; then
        ok "$1: rc=1, named $3 with '$4' + source line"
    else
        echo "FAIL $1: missing diagnostic $3 / '$4'"; cat "$OUT/e39-$1.log"; fail=$((fail+1))
    fi
}

echo "=== positives: nested if + early return, Vec release, wildcard ==="
check_positive nested "$HERE/examples/match/nested.sa2" \
    "$HERE/compare/c18_match_nested.seg39.expanded.sa" 8
check_positive vec_release "$HERE/examples/match/vec_release.sa2" \
    "$HERE/compare/c19_match_vec_release.seg39.expanded.sa" 37
check_positive wildcard "$HERE/examples/match/wildcard.sa2" \
    "$HERE/compare/c20_match_wildcard.seg39.expanded.sa" 7

echo "=== positives depend on the new form (v15 rejects all three) ==="
for name in nested vec_release wildcard; do
    set +e
    "$OLD" "$HERE/examples/match/$name.sa2" "$OUT/e39-v15-$name.sa" >"$OUT/e39-v15-$name.log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then ok "v15 rejects $name"; else
        echo "FAIL v15 accepted $name (not a new form)"; fail=$((fail+1))
    fi
done

echo "=== negative: arm names a variant the enum does not have ==="
cat > "$OUT/e39-neg-variant.sa2" <<'EOF'
enum E { A(x: i64), B(y: i64) }
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    match v {
        C(c) {
            return c
        }
    }
EOF
expect_reject variant "$OUT/e39-neg-variant.sa2" MatchVariantUnknown C

echo "=== negative: same variant has two arms ==="
cat > "$OUT/e39-neg-dup.sa2" <<'EOF'
enum E { A(x: i64), B(y: i64) }
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    match v {
        A(a) {
            return a
        }
        A(a2) {
            return a2
        }
    }
EOF
expect_reject dup "$OUT/e39-neg-dup.sa2" MatchDuplicateVariant A

echo "=== negative: binding count does not match payload ==="
cat > "$OUT/e39-neg-arity.sa2" <<'EOF'
enum E { A(x: i64, p: ptr), B(y: i64) }
@main() -> i32:
L_ENTRY:
    v = E.A(1, 0)
    match v {
        A(a) {
            return a
        }
    }
EOF
expect_reject arity "$OUT/e39-neg-arity.sa2" MatchBindingArity A

echo "=== negative: subject is an ordinary integer, not an enum ==="
cat > "$OUT/e39-neg-subject.sa2" <<'EOF'
enum E { A(x: i64) }
@main() -> i32:
L_ENTRY:
    n = add 1, 2
    match n {
        A(a) {
            return a
        }
    }
EOF
expect_reject subject "$OUT/e39-neg-subject.sa2" MatchSubjectNotEnum n

echo "=== negative: subject is undeclared ==="
cat > "$OUT/e39-neg-undeclared.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    match q {
        A(a) {
            return a
        }
    }
EOF
expect_reject undeclared "$OUT/e39-neg-undeclared.sa2" MatchSubjectNotEnum q

echo "=== negative: non-exhaustive, every missing variant named ==="
cat > "$OUT/e39-neg-incomplete.sa2" <<'EOF'
enum E { A(x: i64), B(y: i64), C(z: i64) }
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    match v {
        A(a) {
            return a
        }
    }
EOF
expect_reject incomplete "$OUT/e39-neg-incomplete.sa2" MatchIncomplete B,C

echo "=== negative: wildcard must be the last arm ==="
cat > "$OUT/e39-neg-wildlast.sa2" <<'EOF'
enum E { A(x: i64), B(y: i64) }
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    match v {
        _ {
            return 0
        }
        A(a) {
            return a
        }
    }
EOF
expect_reject wildlast "$OUT/e39-neg-wildlast.sa2" MatchWildcardNotLast A

echo "=== negative: duplicate wildcard ==="
cat > "$OUT/e39-neg-wilddup.sa2" <<'EOF'
enum E { A(x: i64), B(y: i64) }
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    match v {
        _ {
            return 0
        }
        _ {
            return 1
        }
    }
EOF
expect_reject wilddup "$OUT/e39-neg-wilddup.sa2" MatchDuplicateWildcard _

echo "=== no-new-form corpus: v15 vs v16 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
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
    old_out="$OUT/e39-v15.sa"
    new_out="$OUT/e39-v16.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e39-v15.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e39-v16.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v15 rejected but v16 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v15/v16 differ: $src (v15 rc=$orc, v16 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v15-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
