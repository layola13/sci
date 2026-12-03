#!/usr/bin/env bash
# SA2 segment-31 acceptance: function-call and definition de-assembly.
#   User string example (block 2) rewritten as `r = take(sl)` + `main()` header
#   must expand byte-for-byte to the committed @/call oracle, check, and run
#   with exit code 5. The original explicit form must stay byte-identical.
#   Positives: bare call to a void function; mixed @/bare headers.
#   Negatives: undeclared callee, non-void bare call, variable-name collision.
#   Finally, every no-new-form .sa2 expands byte-for-byte identically under
#   v10 (segment 30) and v11 (this segment).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v11"
OLD="$OUT/sa2expand_v10"
OLD_SRC="$OUT/expand_v10.zig"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v10 (segment 30, before call/definition sugar) is the byte oracle.
BASE_COMMIT=1abac441
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e31-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e31-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e31-$1" --no-incremental >"$OUT/e31-$1.build.log" 2>&1; then
        set +e
        "$OUT/e31-$1" >"$OUT/e31-$1.stdout" 2>"$OUT/e31-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e31-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e31-$1.build.log"; fail=$((fail+1))
    fi
}

expect_reject() {
    # $1 = label, $2 = .sa2 source, $3 = expected error name
    if "$EXP" "$2" "$OUT/e31-$1.sa" >"$OUT/e31-$1.log" 2>&1; then
        echo "FAIL $1: expected loud rejection but expansion succeeded"; fail=$((fail+1)); return 1
    fi
    if grep -q "$3" "$OUT/e31-$1.log" && grep -q 'line ' "$OUT/e31-$1.log"; then
        ok "$1: rc=1, named $3 + source line"
    else
        echo "FAIL $1: missing diagnostic $3"; cat "$OUT/e31-$1.log"; fail=$((fail+1))
    fi
}

echo "=== user example: string block 2 (call sugar + bare main) ==="
u_src="$HERE/compare/c07_call.seg31.sugar.sa2"
u_oracle="$HERE/compare/c07_string.sugar.expanded.sa"
if ! "$EXP" "$u_src" "$OUT/e31-user.sa" >"$OUT/e31-user.expand.log" 2>&1; then
    echo "FAIL user: expansion failed"; cat "$OUT/e31-user.expand.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e31-user.sa" "$u_oracle"; then
    echo "FAIL user: expansion differs from committed @/call oracle"
    diff -u "$u_oracle" "$OUT/e31-user.sa" || true; fail=$((fail+1))
else
    ok "user: call-sugar expansion == committed oracle byte-for-byte"
    check_run user "$OUT/e31-user.sa" 5
fi

echo "=== hard constraint: original explicit @/call form unchanged ==="
o_src="$HERE/compare/c07_string.seg29.sugar.sa2"
if ! "$EXP" "$o_src" "$OUT/e31-original.sa" >"$OUT/e31-original.log" 2>&1; then
    echo "FAIL original: expansion failed"; cat "$OUT/e31-original.log"; fail=$((fail+1))
elif ! cmp -s "$OUT/e31-original.sa" "$u_oracle"; then
    echo "FAIL original: expansion differs from oracle"; fail=$((fail+1))
else
    ok "original: explicit @/call form still expands to oracle byte-for-byte"
fi

echo "=== positive: expression call + bare header example (exit=6) ==="
if ! "$EXP" "$HERE/examples/call/expr.sa2" "$OUT/e31-expr.sa" >"$OUT/e31-expr.expand.log" 2>&1; then
    echo "FAIL expr: expansion failed"; cat "$OUT/e31-expr.expand.log"; fail=$((fail+1))
else
    ok "expr: expansion succeeded"
    check_run expr "$OUT/e31-expr.sa" 6
fi

echo "=== positive: bare void call example (exit=7) ==="
if ! "$EXP" "$HERE/examples/call/void_call.sa2" "$OUT/e31-void.sa" >"$OUT/e31-void.expand.log" 2>&1; then
    echo "FAIL void: expansion failed"; cat "$OUT/e31-void.expand.log"; fail=$((fail+1))
else
    if grep -q '^    call @emit(x)$' "$OUT/e31-void.sa"; then
        ok "void: bare emit(x) lowered to call @emit(x)"
    else
        echo "FAIL void: missing call @emit(x)"; fail=$((fail+1))
    fi
    check_run void "$OUT/e31-void.sa" 7
fi

echo "=== negative: undeclared callee ==="
cat > "$OUT/e31-neg-undeclared.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    x = 1
    r = nosuch(x)
    return r
EOF
expect_reject undeclared "$OUT/e31-neg-undeclared.sa2" CallTargetUndeclared

echo "=== negative: bare call to a non-void function ==="
cat > "$OUT/e31-neg-nonvoid.sa2" <<'EOF'
@take(x: i64) -> i64:
L_ENTRY:
    return x

@main() -> i32:
L_ENTRY:
    x = 1
    take(x)
    return x
EOF
expect_reject nonvoid "$OUT/e31-neg-nonvoid.sa2" CallResultDiscarded

echo "=== negative: callee name collides with a variable ==="
cat > "$OUT/e31-neg-ambiguous.sa2" <<'EOF'
@f(x: i64) -> i64:
L_ENTRY:
    return x

@main() -> i32:
L_ENTRY:
    f = 1
    r = f(f)
    return r
EOF
expect_reject ambiguous "$OUT/e31-neg-ambiguous.sa2" CallNameAmbiguous

echo "=== builtin panic(...) and explicit call @ pass through ==="
cat > "$OUT/e31-builtins.sa2" <<'EOF'
@f(x: i64) -> i64:
L_ENTRY:
    return x

@main() -> i32:
L_ENTRY:
    x = 1
    r = call @f(x)
    panic(1301)
    return r
EOF
if ! "$EXP" "$OUT/e31-builtins.sa2" "$OUT/e31-builtins.sa" >"$OUT/e31-builtins.log" 2>&1; then
    echo "FAIL builtins: expansion failed"; cat "$OUT/e31-builtins.log"; fail=$((fail+1))
elif grep -q '^    panic(1301)$' "$OUT/e31-builtins.sa" &&
     grep -q '^    r = call @f(x)$' "$OUT/e31-builtins.sa" &&
     "$OLD" "$OUT/e31-builtins.sa2" "$OUT/e31-builtins.v10.sa" >/dev/null 2>&1 &&
     cmp -s "$OUT/e31-builtins.v10.sa" "$OUT/e31-builtins.sa"; then
    ok "builtins: panic/explicit call unchanged and v11 == v10"
else
    echo "FAIL builtins: changed surface"; diff -u "$OUT/e31-builtins.v10.sa" "$OUT/e31-builtins.sa" || true; fail=$((fail+1))
fi

echo "=== mixed @ and bare headers restore @ ==="
cat > "$OUT/e31-mixed.sa2" <<'EOF'
@a(x: i64) -> i64:
L_BODY:
    return x

b(x: i64) -> i64:
    return x

main() -> i32:
    x = 1
    r = b(x)
    return r
EOF
if ! "$EXP" "$OUT/e31-mixed.sa2" "$OUT/e31-mixed.sa" >"$OUT/e31-mixed.log" 2>&1; then
    echo "FAIL mixed: expansion failed"; cat "$OUT/e31-mixed.log"; fail=$((fail+1))
elif grep -q '^@a(x: i64) -> i64:$' "$OUT/e31-mixed.sa" &&
     grep -q '^@b(x: i64) -> i64:$' "$OUT/e31-mixed.sa" &&
     grep -q '^@main() -> i32:$' "$OUT/e31-mixed.sa" &&
     grep -q '^    r = call @b(x)$' "$OUT/e31-mixed.sa"; then
    ok "mixed: both headers restored @, call lowered"
else
    echo "FAIL mixed: header/call surface"; cat "$OUT/e31-mixed.sa"; fail=$((fail+1))
fi

echo "=== full no-new-form corpus: v10 vs v11 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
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
    old_out="$OUT/e31-v10.sa"
    new_out="$OUT/e31-v11.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e31-v10.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e31-v11.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v10 rejected but v11 accepted: $src"; fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v10/v11 differ: $src (v10 rc=$orc, v11 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v10-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
