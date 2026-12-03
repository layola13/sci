#!/usr/bin/env bash
# SA2 segment-20 acceptance: `let` declaration marker (pure erasure, R2185).
#   4 positives: expression RHS, call RHS, memory_addr RHS forms, block-local
#   let with phase-2 auto-!.  For each, expand the .sa2 with `let`, expand the
#   mechanically de-let'd .sa2 with the same expander, and require byte-for-byte
#   identical output.  Also `sa check` + `sa run` both and compare exit/stdout.
#   8 loud-rejection negatives: let in non-declaration position (RHS/cond/
#   loop), missing name/=/value, and unreleased forms (type annotation, mut).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"

names=(expr call memaddr block_auto)
pass=0
fail=0

for name in "${names[@]}"; do
    src="$HERE/examples/let/$name.sa2"
    bare="$OUT/e20-$name.bare.sa2"
    expanded="$OUT/e20-$name.expanded.sa"
    bare_expanded="$OUT/e20-$name.bare.expanded.sa"
    echo "=== $name ==="

    # The de-let transformation: delete `let ` at line start, nothing else.
    sed -E 's/^([[:space:]]*)let /\1/' "$src" > "$bare"

    if ! "$EXP" "$src" "$expanded" >"$OUT/e20-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion of let form failed"; cat "$OUT/e20-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$EXP" "$bare" "$bare_expanded" >"$OUT/e20-$name.bare.expand.log" 2>&1; then
        echo "FAIL $name: expansion of de-let'd form failed"; cat "$OUT/e20-$name.bare.expand.log"; fail=$((fail+1)); continue
    fi
    if ! cmp -s "$expanded" "$bare_expanded"; then
        echo "FAIL $name: let expansion is not byte-identical to de-let'd expansion"
        diff -u "$bare_expanded" "$expanded" || true
        fail=$((fail+1)); continue
    fi
    echo "  erasure: byte-identical to de-let'd expansion"

    if ! "$SA" check "$expanded" >"$OUT/e20-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e20-$name.check"; fail=$((fail+1)); continue
    fi

    set +e
    "$SA" run "$expanded" >"$OUT/e20-$name.stdout" 2>"$OUT/e20-$name.stderr"; erc=$?
    "$SA" run "$bare_expanded" >"$OUT/e20-$name.bare.stdout" 2>"$OUT/e20-$name.bare.stderr"; brc=$?
    set -e
    if [[ "$erc" -eq "$brc" ]] && cmp -s "$OUT/e20-$name.stdout" "$OUT/e20-$name.bare.stdout"; then
        echo "PASS $name: byte-identical erasure; check ok; exit=$erc"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit let=$erc bare=$brc"
        echo "  let  stderr: $(cat "$OUT/e20-$name.stderr")"
        echo "  bare stderr: $(cat "$OUT/e20-$name.bare.stderr")"
        fail=$((fail+1))
    fi
done

echo "=== loud-rejection negatives ==="
negatives=(
    "non_decl_rhs|    x = let y = 1|LetNotDecl"
    "non_decl_cond|    if let c {|LetNotDecl"
    "non_decl_loop|    while let c {|LetNotDecl"
    "no_name|    let = 1|LetMissingName"
    "no_eq|    let x 1|LetMissingEq"
    "no_value|    let x =|LetMissingValue"
    "typed_annotation|    let x: i64 = 1|LetTypedAnnotation"
    "mut_modifier|    let mut x = 1|LetMutNotReleased"
)
for entry in "${negatives[@]}"; do
    IFS='|' read -r name body marker <<< "$entry"
    src="$OUT/e20-neg-$name.sa2"
    log="$OUT/e20-neg-$name.log"
    printf '@main() -> i32:\nL_ENTRY:\n%s\n    return 0\n' "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e20-neg-$name.sa" >"$log" 2>&1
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

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
