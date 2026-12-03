#!/usr/bin/env bash
# SA2 segment-19 acceptance: memory_addr expression forms.
#   6 pairs: stack_alloc/store/load identity, ptr_add chain, nested load in
#   arithmetic, nested load in a shift, empirical unsigned widths, nonzero
#   literal offsets.  Plus loud-rejection negatives for every out-of-census
#   shape registered in SA2-DESIGN.md §52.
# Each pair: expand .sa2 -> .sa, `sa check` both, `sa run` both, compare exit
# code and stdout with the handwritten original.  No full-suite scan.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"

mkdir -p "$OUT"
# Always rebuild: the expander is the component under test.
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"

names=(slot_basic ptr_chain nested_load nested_shift widths offsets)
pass=0
fail=0

for name in "${names[@]}"; do
    orig="$HERE/examples/memaddr/$name.sa"
    src="$HERE/examples/memaddr/$name.sa2"
    expanded="$OUT/e19-$name.expanded.sa"
    echo "=== $name ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e19-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e19-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$orig" >"$OUT/e19-$name.orig.check" 2>&1; then
        echo "FAIL $name: sa check failed on handwritten original"; cat "$OUT/e19-$name.orig.check"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e19-$name.exp.check" 2>&1; then
        echo "FAIL $name: sa check failed on expanded"; cat "$OUT/e19-$name.exp.check"; fail=$((fail+1)); continue
    fi
    echo "  check: $(cat "$OUT/e19-$name.exp.check")"

    set +e
    "$SA" run "$orig" >"$OUT/e19-$name.orig.stdout" 2>"$OUT/e19-$name.orig.stderr"; orc=$?
    "$SA" run "$expanded" >"$OUT/e19-$name.exp.stdout" 2>"$OUT/e19-$name.exp.stderr"; erc=$?
    set -e

    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/e19-$name.orig.stdout" "$OUT/e19-$name.exp.stdout"; then
        echo "PASS $name: check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        echo "  orig stderr: $(cat "$OUT/e19-$name.orig.stderr")"
        echo "  exp  stderr: $(cat "$OUT/e19-$name.exp.stderr")"
        fail=$((fail+1))
    fi
done

echo "=== loud-rejection negatives ==="
negatives=(
    "load_no_offset|x = load p as i64"
    "load_bad_type|x = load p+0 as f64"
    "load_negative|x = load p+-1 as i64"
    "load_scaled|x = load p+0*2 as i64"
    "store_no_type|store p+0, v"
    "ptr_add_three|x = ptr_add p, o, z"
    "stack_no_size|x = stack_alloc"
    "store_as_rvalue|x = store p+0, v as i64"
)
for entry in "${negatives[@]}"; do
    name="${entry%%|*}"
    body="${entry#*|}"
    src="$OUT/e19-neg-$name.sa2"
    log="$OUT/e19-neg-$name.log"
    printf '@main() -> i32:\nL_ENTRY:\n    %s\n    return 0\n' "$body" > "$src"
    set +e
    "$EXP" "$src" "$OUT/e19-neg-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "memory_addr boundary" "$log" && grep -q "BadMemoryForm" "$log"; then
        echo "PASS neg_$name: rejected loudly (rc=$rc, BadMemoryForm)"
        pass=$((pass+1))
    else
        echo "FAIL neg_$name: rc=$rc (expected non-zero + BadMemoryForm)"; cat "$log"
        fail=$((fail+1))
    fi
done

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
