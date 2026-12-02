#!/usr/bin/env bash
# SA2 phase-2 acceptance: scope-exit auto-!
#   group 1: >=5 positive pairs  (.sa handwritten ! vs .sa2 omitted)
#   group 2: >=4 negative cases  (no double release / move / nested return / if both paths)
# No full-suite scan.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"

mkdir -p "$OUT"
if [[ ! -x "$EXP" ]]; then
    zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
fi

pass=0
fail=0
note() { echo "  $*"; }

# ---------------- group 1: positive pairs ---------------------------------
echo "=== GROUP 1: positive pairs (handwritten .sa vs expanded .sa2) ==="
for name in alloc_basic reverse_order manual_coexist moved_return branch_release; do
    orig="$HERE/examples/$name.sa"
    src="$HERE/examples/$name.sa2"
    expanded="$OUT/s2-$name.expanded.sa"
    echo "--- $name ---"
    "$EXP" "$src" "$expanded" >/dev/null
    if ! "$SA" check "$expanded" >"$OUT/s2-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/s2-$name.check"; fail=$((fail+1)); continue
    fi
    note "sa check: $(cat "$OUT/s2-$name.check")"
    set +e
    "$SA" run "$orig" >"$OUT/s2-$name.orig.stdout" 2>"$OUT/s2-$name.orig.stderr"; orc=$?
    "$SA" run "$expanded" >"$OUT/s2-$name.exp.stdout" 2>"$OUT/s2-$name.exp.stderr"; erc=$?
    set -e
    bang_orig=$(grep -c '^[[:space:]]*!' "$orig" || true)
    bang_exp=$(grep -c '^[[:space:]]*!' "$expanded" || true)
    note "bangs: original=$bang_orig expanded=$bang_exp"
    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/s2-$name.orig.stdout" "$OUT/s2-$name.exp.stdout"; then
        echo "PASS $name: check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        note "orig stderr: $(cat "$OUT/s2-$name.orig.stderr")"
        note "exp stderr: $(cat "$OUT/s2-$name.exp.stderr")"
        fail=$((fail+1))
    fi
done

# ---------------- group 2: negative cases ---------------------------------
echo "=== GROUP 2: negative cases (text-level expected vs actual) ==="

# NEG1: manual !a must not be doubled
n=neg_no_double_bang; "$EXP" "$HERE/examples/$n.sa2" "$OUT/s2-$n.sa" >/dev/null
actual=$(grep -c '^[[:space:]]*!a$' "$OUT/s2-$n.sa" || true)
echo "--- $n --- expected: exactly 1 '!a' line; actual: $actual"
if [[ "$actual" -eq 1 ]]; then echo "PASS $n"; pass=$((pass+1)); else echo "FAIL $n"; fail=$((fail+1)); fi

# NEG2: returned p must not be released; manual !q stays
n=neg_moved_return; "$EXP" "$HERE/examples/$n.sa2" "$OUT/s2-$n.sa" >/dev/null
p_count=$(grep -c '^[[:space:]]*!p$' "$OUT/s2-$n.sa" || true)
q_count=$(grep -c '^[[:space:]]*!q$' "$OUT/s2-$n.sa" || true)
echo "--- $n --- expected: '!p'=0, '!q'=1; actual: '!p'=$p_count, '!q'=$q_count"
if [[ "$p_count" -eq 0 && "$q_count" -eq 1 ]]; then echo "PASS $n"; pass=$((pass+1)); else echo "FAIL $n"; fail=$((fail+1)); fi

# NEG3: nested-loop inner return releases d,i,o innermost-first
n=neg_nested_return; "$EXP" "$HERE/examples/$n.sa2" "$OUT/s2-$n.sa" >/dev/null
echo "--- $n --- expected before 'return 7': !d, !i, !o in that order"
line_ret=$(grep -n 'return 7' "$OUT/s2-$n.sa" | cut -d: -f1)
seq=$(head -n $((line_ret-1)) "$OUT/s2-$n.sa" | grep '^[[:space:]]*!' | sed 's/^[[:space:]]*//' | tr '\n' ',' )
echo "  actual release sequence before return: $seq"
if [[ "$seq" == '!d,!i,!o,' ]]; then echo "PASS $n"; pass=$((pass+1)); else echo "FAIL $n"; fail=$((fail+1)); fi

# NEG4: a declared before if is released on both return paths
n=neg_if_two_paths; "$EXP" "$HERE/examples/$n.sa2" "$OUT/s2-$n.sa" >/dev/null
a_count=$(grep -c '^[[:space:]]*!a$' "$OUT/s2-$n.sa" || true)
echo "--- $n --- expected: '!a' before both returns plus function exit (3 total); actual: $a_count"
if [[ "$a_count" -eq 3 ]]; then echo "PASS $n"; pass=$((pass+1)); else echo "FAIL $n"; fail=$((fail+1)); fi

# ---------------- group 3: real sa_std corpus samples ----------------------
echo "=== GROUP 3: real sa_std corpus samples (rewrite -> expand -> compare) ==="
for name in set_try_with_capacity heap_try_with_capacity; do
    orig="$HERE/corpus/$name.sa"
    src="$HERE/corpus/$name.sa2"
    expanded="$OUT/s2-corpus-$name.expanded.sa"
    echo "--- $name ---"
    "$EXP" "$src" "$expanded" >/dev/null
    if ! "$SA" check "$orig" >"$OUT/s2-c-$name.orig.check" 2>&1 ||
       ! "$SA" check "$expanded" >"$OUT/s2-c-$name.exp.check" 2>&1; then
        echo "FAIL $name: sa check failed"
        cat "$OUT/s2-c-$name.orig.check" "$OUT/s2-c-$name.exp.check"
        fail=$((fail+1)); continue
    fi
    note "orig check: $(cat "$OUT/s2-c-$name.orig.check")"
    note "exp  check: $(cat "$OUT/s2-c-$name.exp.check")"
    set +e
    "$SA" run "$orig" >"$OUT/s2-c-$name.orig.stdout" 2>&1; orc=$?
    "$SA" run "$expanded" >"$OUT/s2-c-$name.exp.stdout" 2>&1; erc=$?
    set -e
    if [[ "$orc" -eq "$erc" ]] && cmp -s "$OUT/s2-c-$name.orig.stdout" "$OUT/s2-c-$name.exp.stdout"; then
        echo "PASS $name: both sa check ok; exit orig=$orc expanded=$erc; stdout identical"
        pass=$((pass+1))
    else
        echo "FAIL $name: exit orig=$orc expanded=$erc"
        fail=$((fail+1))
    fi
done

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
