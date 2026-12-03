#!/usr/bin/env bash
# SA2 segment-42 acceptance: trait contracts (checked, zero-footprint).
#   Positive: the same source written with and without `trait`/`impl` must
#   expand byte-for-byte identically, pass `sa check`, and exit 47 under
#   `sa run`. The committed .expanded.sa artifacts must be current.
#   Negatives: undeclared trait, undeclared impl type, missing method,
#   signature mismatch and duplicate impl must all fail loudly with a named
#   error, a source line, and the offending trait/type/method name.
#   Finally, every existing .sa2 that does not use the new trait form must
#   expand byte-for-byte identically under the old (v18) and new (v19)
#   expander.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v19"
OLD="$OUT/sa2expand_v18"
OLD_SRC="$OUT/expand_v18.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v18 (segment 41, before trait contracts) is the byte-for-byte oracle.
BASE_COMMIT=c5ef0a00
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

pass=0
fail=0

echo "=== positive: zero-footprint pair ==="
W="$HERE/examples/trait/with.sa2"
WO="$HERE/examples/trait/without.sa2"
W_SA="$HERE/examples/trait/with.expanded.sa"
WO_SA="$HERE/examples/trait/without.expanded.sa"
for f in "$W" "$WO"; do
    tag="$(basename "$f" .sa2)"
    if ! "$EXP" "$f" "$OUT/e42-$tag.sa" >"$OUT/e42-$tag.expand.log" 2>&1; then
        echo "FAIL positive: expansion of $tag failed"; cat "$OUT/e42-$tag.expand.log"; fail=$((fail+1))
    fi
done
if ! cmp -s "$OUT/e42-with.sa" "$OUT/e42-without.sa"; then
    echo "FAIL zero-footprint: with/without trait+impl expansions differ"
    diff -u "$OUT/e42-without.sa" "$OUT/e42-with.sa" || true
    fail=$((fail+1))
elif ! cmp -s "$W_SA" "$OUT/e42-with.sa" || ! cmp -s "$WO_SA" "$OUT/e42-without.sa"; then
    echo "FAIL zero-footprint: committed .expanded.sa artifacts are stale"
    fail=$((fail+1))
else
    echo "PASS zero-footprint: with/without trait+impl byte-identical, artifacts current"
    pass=$((pass+1))
fi
for tag in with without; do
    if ! "$SA" check "$OUT/e42-$tag.sa" >"$OUT/e42-$tag.check" 2>&1; then
        echo "FAIL $tag: sa check failed"; cat "$OUT/e42-$tag.check"; fail=$((fail+1)); continue
    fi
    set +e
    "$SA" run "$OUT/e42-$tag.sa" >/dev/null 2>"$OUT/e42-$tag.run.err"; rc=$?
    set -e
    if [[ "$rc" -ne 47 ]]; then
        echo "FAIL $tag: exit=$rc expected=47"; cat "$OUT/e42-$tag.run.err"; fail=$((fail+1))
    else
        echo "PASS $tag: check ok; exit=47"
        pass=$((pass+1))
    fi
done

echo "=== loud-rejection negatives ==="
NEG_DIR="$OUT/neg42"
mkdir -p "$NEG_DIR"
cat > "$NEG_DIR/undeclared_trait.sa2" <<'EOF'
struct P { x: i64 }
impl Ghost for P
@main() -> i32:
L_ENTRY:
    return 0
EOF
cat > "$NEG_DIR/undeclared_type.sa2" <<'EOF'
trait T {
    fn f(self) -> i64
}
impl T for Q
@main() -> i32:
L_ENTRY:
    return 0
EOF
cat > "$NEG_DIR/missing_method.sa2" <<'EOF'
trait T {
    fn f(self) -> i64
    fn g(self) -> i64
}
struct P {
    x: i64,
    fn f(self: P) -> i64:
        r = self.x
        !self
        return r
}
impl T for P
@main() -> i32:
L_ENTRY:
    return 0
EOF
cat > "$NEG_DIR/signature_mismatch.sa2" <<'EOF'
trait T {
    fn f(self, k: i64) -> i64
}
struct P {
    x: i64,
    fn f(self: P, k: ptr) -> i64:
        r = self.x
        !self
        return r
}
impl T for P
@main() -> i32:
L_ENTRY:
    return 0
EOF
cat > "$NEG_DIR/duplicate_impl.sa2" <<'EOF'
trait T {
    fn f(self) -> i64
}
struct P {
    x: i64,
    fn f(self: P) -> i64:
        r = self.x
        !self
        return r
}
impl T for P
impl T for P
@main() -> i32:
L_ENTRY:
    return 0
EOF
neg_names=(undeclared_trait undeclared_type missing_method signature_mismatch duplicate_impl)
neg_markers=(TraitUndeclared ImplTypeUndeclared ImplMissingMethod ImplSignatureMismatch ImplDuplicate)
neg_names_in_log=(Ghost Q g f P)
for i in "${!neg_names[@]}"; do
    name="${neg_names[$i]}"
    marker="${neg_markers[$i]}"
    named="${neg_names_in_log[$i]}"
    src="$NEG_DIR/$name.sa2"
    log="$OUT/e42-neg-$name.log"
    set +e
    "$EXP" "$src" "$OUT/e42-neg-$name.sa" >"$log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "$marker" "$log" && grep -q 'line [0-9]' "$log" && grep -q "name '$named'" "$log"; then
        echo "PASS neg_$name: rejected loudly (rc=$rc, $marker, name '$named')"
        pass=$((pass+1))
    else
        echo "FAIL neg_$name: rc=$rc (expected non-zero + $marker + line + name '$named')"; cat "$src" "$log"
        fail=$((fail+1))
    fi
done

echo "=== full no-trait corpus: v18 vs v19 byte-for-byte ==="
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/trait/with.sa2" \
            -not -path "$HERE/out/*"
        if [[ -d /home/ctyun/sa2-probe ]]; then
            find /home/ctyun/sa2-probe -maxdepth 1 -type f -name '*.sa2'
        fi
    } | sort -u
)
compared=0
skipped=0
for src in "${corpus[@]}"; do
    old_out="$OUT/e42-v18.sa"
    new_out="$OUT/e42-v19.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e42-v18.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e42-v19.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v18 rejected but v19 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v18/v19 differ: $src (v18 rc=$orc, v19 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v18-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
