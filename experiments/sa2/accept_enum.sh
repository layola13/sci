#!/usr/bin/env bash
# SA2 segment-38 acceptance: enum declarations and variant construction.
#   Positives: three enums (i64-only, i64+ptr, and a narrow variant on a wide
#   enum) must expand byte-for-byte to hand-written SA oracles, `sa check`,
#   and `sa build-exe` run with the expected exit codes.
#   Negatives: never-declared enum, unknown variant, wrong payload arity,
#   and a declared-but-not-provable enum -- each loud, named, line-numbered.
#   The three positives are rejected by v14, proving they depend on this form.
#   Finally every no-new-form .sa2 expands byte-for-byte identically under
#   v14 (segment 36) and v15 (this segment).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v15"
OLD="$OUT/sa2expand_v14"
OLD_SRC="$OUT/expand_v14.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
BASE_COMMIT=3b5885a1
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e38-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e38-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e38-$1.bin" --no-incremental >"$OUT/e38-$1.build.log" 2>&1; then
        set +e
        "$OUT/e38-$1.bin" >"$OUT/e38-$1.stdout" 2>"$OUT/e38-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e38-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e38-$1.build.log"; fail=$((fail+1))
    fi
}

check_positive() {
    # $1 = label, $2 = .sa2 source, $3 = oracle, $4 = exit code
    if ! "$EXP" "$2" "$OUT/e38-$1.sa" >"$OUT/e38-$1.expand.log" 2>&1; then
        echo "FAIL $1: expansion failed"; cat "$OUT/e38-$1.expand.log"; fail=$((fail+1)); return 1
    fi
    if ! cmp -s "$OUT/e38-$1.sa" "$3"; then
        echo "FAIL $1: expansion differs from hand-written oracle"
        diff -u "$3" "$OUT/e38-$1.sa" || true; fail=$((fail+1)); return 1
    fi
    ok "$1: expansion == hand-written SA byte-for-byte"
    check_run "$1" "$OUT/e38-$1.sa" "$4"
}

expect_reject() {
    # $1 = label, $2 = .sa2 source, $3 = named error, $4 = offending name
    if "$EXP" "$2" "$OUT/e38-$1.sa" >"$OUT/e38-$1.log" 2>&1; then
        echo "FAIL $1: expected loud rejection but expansion succeeded"; fail=$((fail+1)); return 1
    fi
    if grep -q "$3" "$OUT/e38-$1.log" && grep -q "name '$4'" "$OUT/e38-$1.log" &&
       grep -q 'line ' "$OUT/e38-$1.log"; then
        ok "$1: rc=1, named $3 with '$4' + source line"
    else
        echo "FAIL $1: missing diagnostic $3 / '$4'"; cat "$OUT/e38-$1.log"; fail=$((fail+1))
    fi
}

echo "=== positives: enum construction + tag/payload reads ==="
check_positive basic "$HERE/examples/enum/basic.sa2" \
    "$HERE/compare/c15_enum_basic.seg38.expanded.sa" 7
check_positive wide "$HERE/examples/enum/wide.sa2" \
    "$HERE/compare/c16_enum_wide.seg38.expanded.sa" 7
check_positive narrow "$HERE/examples/enum/narrow.sa2" \
    "$HERE/compare/c17_enum_narrow.seg38.expanded.sa" 36

echo "=== positives depend on the new form (v14 rejects all three) ==="
for name in basic wide narrow; do
    set +e
    "$OLD" "$HERE/examples/enum/$name.sa2" "$OUT/e38-v14-$name.sa" >"$OUT/e38-v14-$name.log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then ok "v14 rejects $name"; else
        echo "FAIL v14 accepted $name (not a new form)"; fail=$((fail+1))
    fi
done

echo "=== negative: enum never declared ==="
cat > "$OUT/e38-neg-undeclared.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    v = Nope.A(1)
    return v
EOF
expect_reject undeclared "$OUT/e38-neg-undeclared.sa2" EnumUndeclared Nope

echo "=== negative: variant the enum does not have ==="
cat > "$OUT/e38-neg-variant.sa2" <<'EOF'
enum E { A(x: i64) }
@main() -> i32:
L_ENTRY:
    v = E.B(1)
    return v
EOF
expect_reject variant "$OUT/e38-neg-variant.sa2" EnumVariantUnknown B

echo "=== negative: wrong payload arity ==="
cat > "$OUT/e38-neg-arity.sa2" <<'EOF'
enum E { A(x: i64, p: ptr) }
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    return v
EOF
expect_reject arity "$OUT/e38-neg-arity.sa2" EnumPayloadArity A

echo "=== negative: enum declared but not provable at the construction site ==="
cat > "$OUT/e38-neg-unprovable.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    v = E.A(1)
    return v
enum E { A(x: i64) }
EOF
expect_reject unprovable "$OUT/e38-neg-unprovable.sa2" EnumNotProvable E

echo "=== no-new-form corpus: v14 vs v15 byte-for-byte ==="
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
    old_out="$OUT/e38-v14.sa"
    new_out="$OUT/e38-v15.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e38-v14.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e38-v15.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v14 rejected but v15 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v14/v15 differ: $src (v14 rc=$orc, v15 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v14-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
