#!/usr/bin/env bash
# SA2 segment-41 acceptance: struct methods declared inside a struct block.
#   Positives: a field-reading method and a field-writing method, plus a
#   paired c10 example whose method-sugar expansion is byte-identical to the
#   hand-written top-level function + raw call oracle. Every expansion must
#   pass `sa check` and `sa run`.
#   Negatives: undeclared receiver, lowered-name collision with a top-level
#   function, self-type mismatch, unknown method, arity, bad context and a
#   duplicate method must fail loudly with a named marker and a source line.
#   Finally, every existing .sa2 without the new method form must expand
#   byte-for-byte identically under the old (v17) and new (v18) expander.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand"
OLD="$OUT/sa2expand_v17"
OLD_SRC="$OUT/expand_v17.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v17 (segment 40, before struct methods) is the byte-for-byte oracle.
BASE_COMMIT=68d1d77a
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

names=(basic write)
expect_rc=(7 9)
pass=0
fail=0

echo "=== positives: struct_method examples ==="
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/struct_method/$name.sa2"
    expanded="$OUT/e41-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="

    if ! "$EXP" "$src" "$expanded" >"$OUT/e41-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e41-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e41-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e41-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$expanded" >"$OUT/e41-$name.stdout" 2>"$OUT/e41-$name.stderr"; rc=$?
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; cat "$OUT/e41-$name.stderr"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== c10 paired example: method sugar == hand-written top-level function + call ==="
sugar="$HERE/compare/c10_method.sugar.sa2"
sugar_sa="$HERE/compare/c10_method.sugar.expanded.sa"
hand="$HERE/compare/c10_method.hand.sa2"
for f in "$sugar" "$hand"; do
    if ! "$EXP" "$f" "$OUT/e41-$(basename "$f").sa" >"$OUT/e41-$(basename "$f").expand.log" 2>&1; then
        echo "FAIL paired: expansion of $(basename "$f") failed"; fail=$((fail+1))
    fi
done
if ! cmp -s "$OUT/e41-c10_method.sugar.sa2.sa" "$OUT/e41-c10_method.hand.sa2.sa"; then
    echo "FAIL c10: sugar expansion differs from hand-written oracle"
    diff -u "$OUT/e41-c10_method.hand.sa2.sa" "$OUT/e41-c10_method.sugar.sa2.sa" || true
    fail=$((fail+1))
elif ! cmp -s "$sugar_sa" "$OUT/e41-c10_method.sugar.sa2.sa"; then
    echo "FAIL c10: committed .expanded.sa is stale"
    fail=$((fail+1))
elif ! "$SA" check "$OUT/e41-c10_method.sugar.sa2.sa" >"$OUT/e41-c10.check" 2>&1; then
    echo "FAIL c10: sa check failed"; cat "$OUT/e41-c10.check"; fail=$((fail+1))
else
    set +e
    "$SA" run "$OUT/e41-c10_method.sugar.sa2.sa" >/dev/null 2>"$OUT/e41-c10.stderr"; rc=$?
    "$SA" run "$OUT/e41-c10_method.hand.sa2.sa" >/dev/null 2>"$OUT/e41-c10-hand.stderr"; hrc=$?
    set -e
    if [[ "$rc" -eq 7 && "$hrc" -eq 7 ]]; then
        echo "PASS c10: byte-identical; check ok; sugar exit=$rc hand exit=$hrc"
        pass=$((pass+1))
    else
        echo "FAIL c10: sugar exit=$rc hand exit=$hrc (expected 7/7)"
        cat "$OUT/e41-c10.stderr" "$OUT/e41-c10-hand.stderr" || true
        fail=$((fail+1))
    fi
fi

echo "=== loud-rejection negatives ==="
NEG_DIR="$OUT/neg41"
mkdir -p "$NEG_DIR"
cat > "$NEG_DIR/undeclared_receiver.sa2" <<'EOF'
struct P {
    x: i64,
    fn sum(self: P) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    q = 7
    r = q.sum()
    return r
EOF
cat > "$NEG_DIR/name_collision.sa2" <<'EOF'
@sa_P_sum(self: ptr) -> i64:
L_ENTRY:
    !self
    return 1
struct P {
    x: i64,
    fn sum(self: P) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    return 0
EOF
cat > "$NEG_DIR/self_mismatch.sa2" <<'EOF'
struct P {
    x: i64,
    fn sum(self: Q) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    return 0
EOF
cat > "$NEG_DIR/unknown_method.sa2" <<'EOF'
struct P {
    x: i64,
    fn sum(self: P) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    p = P { x: 1 }
    r = p.nope()
    return r
EOF
cat > "$NEG_DIR/wrong_arity.sa2" <<'EOF'
struct P {
    x: i64,
    fn sum(self: P) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    p = P { x: 1 }
    r = p.sum(1)
    return r
EOF
cat > "$NEG_DIR/bad_context.sa2" <<'EOF'
struct P {
    x: i64,
    fn sum(self: P) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    p = P { x: 1 }
    r = p.sum() + 1
    return r
EOF
cat > "$NEG_DIR/duplicate_method.sa2" <<'EOF'
struct P {
    x: i64,
    fn sum(self: P) -> i64:
        r = self.x
        return r
    fn sum(self: P) -> i64:
        r = self.x
        return r
}
@main() -> i32:
L_ENTRY:
    return 0
EOF
neg_names=(undeclared_receiver name_collision self_mismatch unknown_method wrong_arity bad_context duplicate_method)
neg_markers=(StructMethodReceiverNotDeclared StructMethodNameCollision StructMethodReceiverMismatch StructMethodUnknown StructMethodArity StructMethodBadContext StructMethodDuplicate)
for i in "${!neg_names[@]}"; do
    name="${neg_names[$i]}"
    marker="${neg_markers[$i]}"
    src="$NEG_DIR/$name.sa2"
    log="$OUT/e41-neg-$name.log"
    set +e
    "$EXP" "$src" "$OUT/e41-neg-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "$marker" "$log" && grep -q 'line [0-9]' "$log"; then
        echo "PASS neg_$name: rejected loudly (rc=$rc, $marker)"
        pass=$((pass+1))
    else
        echo "FAIL neg_$name: rc=$rc (expected non-zero + $marker + line number)"; cat "$src" "$log"
        fail=$((fail+1))
    fi
done

echo "=== full no-method corpus: v17 vs v18 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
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
    old_out="$OUT/e41-v17.sa"
    new_out="$OUT/e41-v18.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e41-v17.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e41-v18.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v17 rejected but v18 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v17/v18 differ: $src (v17 rc=$orc, v18 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v17-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
