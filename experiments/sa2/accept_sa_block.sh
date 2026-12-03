#!/usr/bin/env bash
# SA2 segment-32 acceptance: embedded SA escape hatch (`@sa:` block).
#   1. The user's @take body moved verbatim into an @sa: block expands
#      byte-for-byte to a pure hand-written .sa oracle (identity lowering).
#   2. A mixed file (sugar @main calling the embedded-body @take) checks,
#      builds and runs with exit code 5.
#   3. Every no-new-form .sa2 expands byte-for-byte identically under v11
#      (segment 31) and v12 (this segment).
#   4. Negatives: empty block and @sa: in expression position, both loud.
#   Also: block content is not parsed; a @sa: token inside a block is just
#   ordinary SA text (nesting excluded by construction).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v12"
OLD="$OUT/sa2expand_v11"
OLD_SRC="$OUT/expand_v11.zig"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v11 (segment 31, before the @sa: block) is the byte oracle.
BASE_COMMIT=6f83f4bd
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e32-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e32-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e32-$1" --no-incremental >"$OUT/e32-$1.build.log" 2>&1; then
        set +e
        "$OUT/e32-$1" >"$OUT/e32-$1.stdout" 2>"$OUT/e32-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e32-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e32-$1.build.log"; fail=$((fail+1))
    fi
}

expect_reject() {
    # $1 = label, $2 = .sa2 source, $3 = expected error name
    if "$EXP" "$2" "$OUT/e32-$1.sa" >"$OUT/e32-$1.log" 2>&1; then
        echo "FAIL $1: expected loud rejection but expansion succeeded"; fail=$((fail+1)); return 1
    fi
    if grep -q "$3" "$OUT/e32-$1.log" && grep -q 'line ' "$OUT/e32-$1.log"; then
        ok "$1: rc=1, named $3 + source line"
    else
        echo "FAIL $1: missing diagnostic $3"; cat "$OUT/e32-$1.log"; fail=$((fail+1))
    fi
}

echo "=== 1: @take @sa: block expands byte-for-byte to pure SA oracle ==="
u_src="$HERE/compare/c07_take.seg32.embed.sa2"
u_oracle="$HERE/compare/c07_take.seg32.pure.sa"
if ! "$EXP" "$u_src" "$OUT/e32-user.sa" >"$OUT/e32-user.expand.log" 2>&1; then
    echo "FAIL user: expansion failed"; cat "$OUT/e32-user.expand.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e32-user.sa" "$u_oracle"; then
    echo "FAIL user: expansion differs from pure-SA oracle"
    diff -u "$u_oracle" "$OUT/e32-user.sa" || true; fail=$((fail+1))
else
    ok "user: @sa: block expansion == pure-SA oracle byte-for-byte"
    if "$SA" check "$u_oracle" >"$OUT/e32-user.check" 2>&1; then
        ok "user: pure-SA oracle passes sa check natively"
    else
        echo "FAIL user: pure-SA oracle sa check failed"; cat "$OUT/e32-user.check"; fail=$((fail+1))
    fi
fi

echo "=== 2: mixed end-to-end (sugar @main calls embedded @take) ==="
if ! "$EXP" "$HERE/examples/sa_block/mixed.sa2" "$OUT/e32-mixed.sa" >"$OUT/e32-mixed.expand.log" 2>&1; then
    echo "FAIL mixed: expansion failed"; cat "$OUT/e32-mixed.expand.log"; fail=$((fail+1))
else
    ok "mixed: expansion succeeded"
    if grep -q '^    tmp = add r0, 1$' "$OUT/e32-mixed.sa" &&
       grep -q '^    r = call @take(sl)$' "$OUT/e32-mixed.sa" &&
       grep -q '^@take(sl: ptr) -> i64:$' "$OUT/e32-mixed.sa"; then
        ok "mixed: embedded body verbatim + sugar lowered"
    else
        echo "FAIL mixed: surface"; cat "$OUT/e32-mixed.sa"; fail=$((fail+1))
    fi
    check_run mixed "$OUT/e32-mixed.sa" 5
fi

echo "=== positive: block content is not parsed / lowered ==="
if ! "$EXP" "$HERE/examples/sa_block/verbatim.sa2" "$OUT/e32-verbatim.sa" >"$OUT/e32-verbatim.log" 2>&1; then
    echo "FAIL verbatim: expansion failed"; cat "$OUT/e32-verbatim.log"; fail=$((fail+1))
elif grep -q '^    r = x + 1$' "$OUT/e32-verbatim.sa" &&
     ! grep -q '__sa2_e_' "$OUT/e32-verbatim.sa"; then
    ok "verbatim: infix survives, no phase-3 lowering inside block"
else
    echo "FAIL verbatim: block content was parsed"; cat "$OUT/e32-verbatim.sa"; fail=$((fail+1))
fi

echo "=== positive: @sa: token inside a block is ordinary SA text ==="
cat > "$OUT/e32-nested.sa2" <<'EOF'
@f(x: i64) -> i64:
    @sa:
        @sa:
        return x
EOF
if ! "$EXP" "$OUT/e32-nested.sa2" "$OUT/e32-nested.sa" >"$OUT/e32-nested.log" 2>&1; then
    echo "FAIL nested: expansion failed"; cat "$OUT/e32-nested.log"; fail=$((fail+1))
elif grep -q '^    @sa:$' "$OUT/e32-nested.sa" &&
     grep -q '^    return x$' "$OUT/e32-nested.sa"; then
    ok "nested: inner @sa: passed through verbatim (nesting excluded by construction)"
else
    echo "FAIL nested: surface"; cat "$OUT/e32-nested.sa"; fail=$((fail+1))
fi

echo "=== 4a: negative — empty @sa: block ==="
cat > "$OUT/e32-neg-empty.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    x = 1
    @sa:
    return x
EOF
expect_reject empty "$OUT/e32-neg-empty.sa2" EmptySaBlock

echo "=== 4b: negative — @sa: in expression position ==="
cat > "$OUT/e32-neg-expr.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    x = 1
    r = @sa:
        n = 2
    return x
EOF
expect_reject expr "$OUT/e32-neg-expr.sa2" SaBlockNotStatement

echo "=== 3: full no-new-form corpus: v11 vs v12 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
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
    old_out="$OUT/e32-v11.sa"
    new_out="$OUT/e32-v12.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e32-v11.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e32-v12.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v11 rejected but v12 accepted: $src"; fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v11/v12 differ: $src (v11 rc=$orc, v12 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v11-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
