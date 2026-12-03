#!/usr/bin/env bash
# SA2 segment-36 acceptance: call sugar for imported and provable-fnptr callees.
#   Positives: an imported `.sai` function and two provable fnptr call sites
#   must expand byte-for-byte to the hand-written SA oracle, `sa check`, and
#   `sa build-exe` run with the expected exit code.
#   Negatives: unimported name, incomplete imported signature, unprovable
#   binding, bare fnptr call -- each loud, named and line-numbered.
#   `@sa:` verbatim blocks keep their `call` lines untouched.
#   Finally, every no-new-form .sa2 expands byte-for-byte identically under
#   v13 (segment 33/34) and v14 (this segment).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v14"
OLD="$OUT/sa2expand_v13"
OLD_SRC="$OUT/expand_v13.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
BASE_COMMIT=43348fbe
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0
ok()   { pass=$((pass+1)); echo "PASS $1"; }
bad()  { fail=$((fail+1)); echo "FAIL $1"; }

check_run() {
    # $1 = label, $2 = expanded .sa, $3 = expected exit code
    if ! "$SA" check "$2" >"$OUT/e36-$1.check" 2>&1; then
        echo "FAIL $1: sa check failed"; cat "$OUT/e36-$1.check"; fail=$((fail+1)); return 1
    fi
    if "$SA" build-exe "$2" -o "$OUT/e36-$1.bin" --no-incremental >"$OUT/e36-$1.build.log" 2>&1; then
        set +e
        "$OUT/e36-$1.bin" >"$OUT/e36-$1.stdout" 2>"$OUT/e36-$1.stderr"; rc=$?
        set -e
        if [[ "$rc" -eq "$3" ]]; then ok "$1: check ok; build-exe run exit=$rc"; else
            echo "FAIL $1: run exit=$rc expected=$3"; cat "$OUT/e36-$1.stderr"; fail=$((fail+1))
        fi
    else
        echo "FAIL $1: build-exe failed"; cat "$OUT/e36-$1.build.log"; fail=$((fail+1))
    fi
}

expect_reject() {
    # $1 = label, $2 = .sa2 source, $3 = expected error name, $4 = expected name
    if "$EXP" "$2" "$OUT/e36-$1.sa" >"$OUT/e36-$1.log" 2>&1; then
        echo "FAIL $1: expected loud rejection but expansion succeeded"; fail=$((fail+1)); return 1
    fi
    if grep -q "$3" "$OUT/e36-$1.log" && grep -q "name '$4'" "$OUT/e36-$1.log" &&
       grep -q 'line ' "$OUT/e36-$1.log"; then
        ok "$1: rc=1, named $3 with '$4' + source line"
    else
        echo "FAIL $1: missing diagnostic $3 / '$4'"; cat "$OUT/e36-$1.log"; fail=$((fail+1))
    fi
}

check_positive() {
    # $1 = label, $2 = .sa2 source (relative to HERE), $3 = oracle, $4 = exit code
    if ! "$EXP" "$2" "$OUT/e36-$1.sa" >"$OUT/e36-$1.expand.log" 2>&1; then
        echo "FAIL $1: expansion failed"; cat "$OUT/e36-$1.expand.log"; fail=$((fail+1)); return 1
    fi
    if ! cmp -s "$OUT/e36-$1.sa" "$3"; then
        echo "FAIL $1: expansion differs from hand-written oracle"
        diff -u "$3" "$OUT/e36-$1.sa" || true; fail=$((fail+1)); return 1
    fi
    ok "$1: expansion == hand-written SA byte-for-byte"
    check_run "$1" "$OUT/e36-$1.sa" "$4"
}

echo "=== positive 1: imported .sai function call (exit=36) ==="
check_positive imported "$HERE/examples/import_call/expr.sa2" \
    "$HERE/compare/c07_import_call.seg36.expanded.sa" 36

echo "=== positive 2: provable fnptr parameter (exit=206) ==="
check_positive fnptr_param "$HERE/examples/fnptr_call/param.sa2" \
    "$HERE/compare/c13_fnptr_param.seg36.expanded.sa" 206

echo "=== positive 3: provable vtable-slot fnptr (exit=206) ==="
check_positive fnptr_vtable "$HERE/examples/fnptr_call/vtable.sa2" \
    "$HERE/compare/c14_fnptr_vtable.seg36.expanded.sa" 206

echo "=== negative: unimported name ==="
cat > "$OUT/e36-neg-unimported.sa2" <<'EOF'
@import "sa_std/io/print.sai"

@main() -> i32:
L_ENTRY:
    x = 1
    r = nosuch(x)
    return r
EOF
expect_reject unimported "$OUT/e36-neg-unimported.sa2" CallTargetUndeclared nosuch

echo "=== negative: incomplete imported signature ==="
cat > "$OUT/e36-incomplete.sai" <<'EOF'
@extern half(x)
EOF
cat > "$OUT/e36-neg-incomplete.sa2" <<'EOF'
@import "e36-incomplete.sai"

@main() -> i32:
L_ENTRY:
    x = 1
    r = half(x)
    return r
EOF
expect_reject incomplete "$OUT/e36-neg-incomplete.sa2" ImportSignatureIncomplete half

echo "=== negative: unprovable fnptr binding ==="
cat > "$OUT/e36-neg-unprovable.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    let f = 1
    r = f(1)
    return r
EOF
expect_reject unprovable "$OUT/e36-neg-unprovable.sa2" FnptrNotProvable f

echo "=== negative: bare fnptr call discards result ==="
cat > "$OUT/e36-neg-bare.sa2" <<'EOF'
@main(cb: fnptr) -> i32:
L_ENTRY:
    x = 1
    cb(x)
    return x
EOF
expect_reject bare "$OUT/e36-neg-bare.sa2" FnptrResultDiscarded cb

echo "=== @sa: verbatim block: call lines untouched, v13 == v14 ==="
cat > "$OUT/e36-sa-block.sa2" <<'EOF'
@main() -> i32:
L_ENTRY:
    x = 1
    @sa:
        r = call_indirect cb(x)
        call @sa_print_bytes(&OUT, 4)
    return x
EOF
if ! "$EXP" "$OUT/e36-sa-block.sa2" "$OUT/e36-sa-block.sa" >"$OUT/e36-sa-block.log" 2>&1; then
    echo "FAIL sa-block: expansion failed"; cat "$OUT/e36-sa-block.log"; fail=$((fail+1))
elif ! "$OLD" "$OUT/e36-sa-block.sa2" "$OUT/e36-sa-block.v13.sa" >/dev/null 2>&1; then
    echo "FAIL sa-block: v13 expansion failed"; fail=$((fail+1))
elif ! cmp -s "$OUT/e36-sa-block.sa" "$OUT/e36-sa-block.v13.sa"; then
    echo "FAIL sa-block: v13/v14 differ"; diff -u "$OUT/e36-sa-block.v13.sa" "$OUT/e36-sa-block.sa" || true; fail=$((fail+1))
elif grep -q '^    r = call_indirect cb(x)$' "$OUT/e36-sa-block.sa" &&
     grep -q '^    call @sa_print_bytes(&OUT, 4)$' "$OUT/e36-sa-block.sa"; then
    ok "sa-block: call lines passed through byte-for-byte, v13 == v14"
else
    echo "FAIL sa-block: call lines changed"; cat "$OUT/e36-sa-block.sa"; fail=$((fail+1))
fi

echo "=== the three positive sources are new forms (v13 rejects them) ==="
new_forms=0
for src in "$HERE/examples/import_call/expr.sa2" \
           "$HERE/examples/fnptr_call/param.sa2" \
           "$HERE/examples/fnptr_call/vtable.sa2"; do
    set +e
    "$OLD" "$src" "$OUT/e36-v13.sa" >"$OUT/e36-v13.log" 2>&1
    orc=$?
    set -e
    if [[ "$orc" -eq 0 ]]; then
        echo "FAIL new-form: v13 accepted $(basename "$src")"; fail=$((fail+1))
    else
        new_forms=$((new_forms+1))
    fi
done
pass=$((pass+new_forms))
echo "  new forms rejected by v13: $new_forms"

echo "=== full no-new-form corpus: v13 vs v14 byte-for-byte ==="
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
    old_out="$OUT/e36-v13.sa"
    new_out="$OUT/e36-v14.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e36-v13.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e36-v14.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v13 rejected but v14 accepted: $src"; fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v13/v14 differ: $src (v13 rc=$orc, v14 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v13-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
