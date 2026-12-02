#!/usr/bin/env bash
# SA2 acceptance: expand 7 .sa2 examples and compare with original .sa.
# 3 phase-1 if/else pairs + 4 loop pairs. No full-suite scan.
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

names=(if_else_return nested_max no_else_slot while_count for_sum nested_break continue_skip)
pass=0
fail=0

for name in "${names[@]}"; do
    orig="$HERE/examples/$name.sa"
    src="$HERE/examples/$name.sa2"
    expanded="$OUT/$name.expanded.sa"

    echo "=== $name ==="
    "$EXP" "$src" "$expanded"
    echo "--- sa check (expanded) ---"
    "$SA" check "$expanded"

    set +e
    "$SA" run "$orig" >"$OUT/$name.orig.stdout" 2>"$OUT/$name.orig.stderr"
    orig_rc=$?
    "$SA" run "$expanded" >"$OUT/$name.exp.stdout" 2>"$OUT/$name.exp.stderr"
    exp_rc=$?
    set -e

    if [[ "$orig_rc" -eq "$exp_rc" ]] && cmp -s "$OUT/$name.orig.stdout" "$OUT/$name.exp.stdout"; then
        echo "PASS $name: sa check ok; sa run exit=$orig_rc (orig=$orig_rc expanded=$exp_rc); stdout identical"
        pass=$((pass + 1))
    else
        echo "FAIL $name: exit orig=$orig_rc expanded=$exp_rc"
        echo "  orig stderr:   $(cat "$OUT/$name.orig.stderr")"
        echo "  expanded stderr: $(cat "$OUT/$name.exp.stderr")"
        fail=$((fail + 1))
    fi
done

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
