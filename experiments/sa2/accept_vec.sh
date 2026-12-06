#!/usr/bin/env bash
# SA2 segment-27 acceptance: Vec declaration + method sugar.
#   Positives: basic / struct_elem, plus the paired rewrite of
#   compare/c06_vec.sa2. Every expansion must pass `sa check` and native
#   build+run with the designed exit code; the c06 sugar example must expand
#   byte-for-byte identically to the committed handwritten c06 protocol form.
#   Negatives: undeclared receiver, duplicate declaration, undeclared /
#   unsupported element type, bad context, unsupported method, malformed
#   args — all must fail loudly with a named error and the exact source line.
#   Finally, every existing .sa2 without the new sugar expands byte-for-byte
#   identically under the immediate predecessor (v6) and v7.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SA="$ROOT/zig-out/bin/sa"
OUT="$HERE/out"
EXP="$OUT/sa2expand_v7"
OLD="$OUT/sa2expand_v6"
OLD_SRC="$OUT/expand_v6.zig"

mkdir -p "$OUT"
zig build-exe "$ROOT/src/sa2/expand.zig" -femit-bin="$EXP"
# v6 (segment 25/26, before Vec sugar) is the byte-for-byte oracle.
BASE_COMMIT=071cad1d
git -C "$ROOT" show "$BASE_COMMIT:src/sa2/expand.zig" > "$OLD_SRC"
zig build-exe "$OLD_SRC" -femit-bin="$OLD"

# N1 hygiene: run_compare.py is taken from git (the tracked copy in THIS
# repo), never from an external absolute path.  The materialized copy lives
# at $OUT/run_compare.py; $OUT is <root>/experiments/sa2/out, the same depth
# as the tracked experiments/sa2/compare location, so run_compare.py's own
# ROOT/HERE.parents[2] resolution still finds the repo root.  The repo's
# tracked experiments/sa2/compare directory is inserted too (repo-relative).
COMPARE="$HERE/compare"
RUN_COMPARE="$OUT/run_compare.py"
git -C "$ROOT" show "HEAD:experiments/sa2/compare/run_compare.py" > "$RUN_COMPARE"

native_rc() {
    python3 - "$1" "$RUN_COMPARE" "$COMPARE" <<'PY'
import pathlib, shutil, sys
sys.path.insert(0, sys.argv[3])
sys.path.insert(0, str(pathlib.Path(sys.argv[2]).parent))
import contextlib, io
import run_compare as C
env = C.env_for_sla()
with contextlib.redirect_stdout(io.StringIO()):
    C.setup_home()
src = pathlib.Path(sys.argv[1])
dst = src.with_suffix(".build.sa")
shutil.copy(src, dst)
rc, log = C.build_and_run(dst, env)
print(rc)
PY
}

names=(basic struct_elem)
expect_rc=(11 1)
pass=0
fail=0

echo "=== positives: vec examples ==="
for i in "${!names[@]}"; do
    name="${names[$i]}"
    want="${expect_rc[$i]}"
    src="$HERE/examples/vec/$name.sa2"
    expanded="$OUT/e27-$name.expanded.sa"
    echo "=== $name (expected exit $want) ==="
    if ! "$EXP" "$src" "$expanded" >"$OUT/e27-$name.expand.log" 2>&1; then
        echo "FAIL $name: expansion failed"; cat "$OUT/e27-$name.expand.log"; fail=$((fail+1)); continue
    fi
    if ! "$SA" check "$expanded" >"$OUT/e27-$name.check" 2>&1; then
        echo "FAIL $name: sa check failed"; cat "$OUT/e27-$name.check"; fail=$((fail+1)); continue
    fi
    set +e
    rc="$(native_rc "$expanded")"
    set -e
    if [[ "$rc" -ne "$want" ]]; then
        echo "FAIL $name: exit=$rc expected=$want"; fail=$((fail+1)); continue
    fi
    echo "PASS $name: check ok; exit=$rc"
    pass=$((pass+1))
done

echo "=== c06 paired example: sugar == handwritten byte-for-byte, same exit ==="
sugar="$HERE/compare/c06_vec.sugar.sa2"
sugar_sa="$HERE/compare/c06_vec.sugar.expanded.sa"
hand_sa="$HERE/compare/c06_vec.expanded.sa"
if ! "$EXP" "$sugar" "$OUT/e27-c06.sugar.sa" >"$OUT/e27-c06.expand.log" 2>&1; then
    echo "FAIL c06 sugar: expansion failed"; cat "$OUT/e27-c06.expand.log"; fail=$((fail+1))
else
    if ! cmp -s "$OUT/e27-c06.sugar.sa" "$sugar_sa"; then
        echo "FAIL c06 sugar: committed .expanded.sa is stale"
        diff -u "$sugar_sa" "$OUT/e27-c06.sugar.sa" || true
        fail=$((fail+1))
    elif ! cmp -s "$OUT/e27-c06.sugar.sa" "$hand_sa"; then
        echo "FAIL c06 sugar: expansion differs from handwritten c06 protocol"
        diff -u "$hand_sa" "$OUT/e27-c06.sugar.sa" || true
        fail=$((fail+1))
    elif ! "$SA" check "$OUT/e27-c06.sugar.sa" >"$OUT/e27-c06.check" 2>&1; then
        echo "FAIL c06 sugar: sa check failed"; cat "$OUT/e27-c06.check"; fail=$((fail+1))
    else
        "$EXP" "$HERE/compare/c06_vec.sa2" "$OUT/e27-c06.hand.sa" >"$OUT/e27-c06.hand.expand.log" 2>&1
        set +e
        src_rc="$(native_rc "$OUT/e27-c06.sugar.sa")"
        hand_rc="$(native_rc "$OUT/e27-c06.hand.sa")"
        set -e
        if [[ "$src_rc" -ne 9 || "$hand_rc" -ne 9 ]]; then
            echo "FAIL c06: sugar exit=$src_rc handwritten exit=$hand_rc (expected 9/9)"
            fail=$((fail+1))
        else
            echo "PASS c06: byte-identical to handwritten; check ok; exit=$src_rc"
            pass=$((pass+1))
        fi
    fi
fi

echo "=== loud-rejection negatives (error name + exact source line) ==="
mk_neg() {
    local name="$1" line="$2" marker="$3" src="$OUT/e27-neg-$1.sa2"
    cat > "$src"
    set +e
    "$EXP" "$src" "$OUT/e27-neg-$1.sa" >"$OUT/e27-neg-$1.log" 2>&1
    local rc=$?
    set -e
    if [[ "$rc" -ne 0 ]] && grep -q "$marker" "$OUT/e27-neg-$1.log" && grep -q "line $line" "$OUT/e27-neg-$1.log"; then
        echo "PASS neg_$name: rc=$rc, $marker at line $line"
        pass=$((pass+1))
    else
        echo "FAIL neg_$name: rc=$rc, expected $marker at line $line"; cat "$OUT/e27-neg-$1.log"
        fail=$((fail+1))
    fi
}

mk_neg unbound_receiver 4 VecUndeclaredReceiver <<'EOF'
@main() -> i32:
L_ENTRY:
    x = call @f()
    n = x.len()
    return 0
EOF
mk_neg duplicate_decl 4 VecRedefinition <<'EOF'
@main() -> i32:
L_ENTRY:
    vec V i64
    vec V i64
    return 0
EOF
mk_neg undeclared_elem 3 VecElemTypeUndeclared <<'EOF'
@main() -> i32:
L_ENTRY:
    vec V Nope
    return 0
EOF
mk_neg unsupported_elem 3 VecElemTypeUnsupported <<'EOF'
@main() -> i32:
L_ENTRY:
    vec V i32
    return 0
EOF
mk_neg bad_context 3 VecMethodBadContext <<'EOF'
@main() -> i32:
L_ENTRY:
    r = call @f(v.push(a))
    return 0
EOF
mk_neg unknown_method 5 VecMethodUnsupported <<'EOF'
@main() -> i32:
L_ENTRY:
    vec V i64
    v = V.new()
    n = v.foo()
    return 0
EOF
mk_neg malformed_get 5 VecMethodMalformed <<'EOF'
@main() -> i32:
L_ENTRY:
    vec V i64
    v = V.new()
    x = v.get(p, 1 + 2)
    return 0
EOF
mk_neg set_assignment 5 VecMethodBadContext <<'EOF'
@main() -> i32:
L_ENTRY:
    vec V i64
    v = V.new()
    z = v.set(p, 0, 1)
    return 0
EOF

echo "=== full no-Vec corpus: v6 vs v7 byte-for-byte ==="
cp "$HERE/compare/c06_vec.sa2" "$OUT/e27-c06.hand.sa"
mapfile -t corpus < <(
    {
        find "$HERE" -type f -name '*.sa2' \
            -not -path "$HERE/examples/vec/*" \
            -not -path "$HERE/compare/c06_vec.sugar.sa2" \
            -not -path "$HERE/examples/string_receiver/*" \
            -not -path "$HERE/compare/c07_take.seg29.*" \
            -not -path "$HERE/compare/c07_string.seg29.sugar.sa2" \
            -not -path "$HERE/examples/struct_field/*" \
            -not -path "$HERE/compare/c05_field.sugar.sa2" \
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
        # Optional extra probes; repo-relative (or SA2_PROBE_DIR), no
        # hardcoded absolute path.  Unset on a fresh clone -> no-op.
        PROBE_DIR="${SA2_PROBE_DIR:-$ROOT/sa2-probe}"
        if [[ -d "$PROBE_DIR" ]]; then
            find "$PROBE_DIR" -maxdepth 1 -type f -name '*.sa2'
        fi
    } | sort -u
)
compared=0
skipped=0
for src in "${corpus[@]}"; do
    old_out="$OUT/e27-v6.sa"
    new_out="$OUT/e27-v7.sa"
    set +e
    "$OLD" "$src" "$old_out" >"$OUT/e27-v6.log" 2>&1; orc=$?
    "$EXP" "$src" "$new_out" >"$OUT/e27-v7.log" 2>&1; nrc=$?
    set -e
    if [[ "$orc" -ne 0 ]]; then
        skipped=$((skipped+1))
        if [[ "$nrc" -eq 0 ]]; then
            echo "FAIL corpus: v6 rejected but v7 accepted: $src"
            fail=$((fail+1))
        fi
        continue
    fi
    compared=$((compared+1))
    if [[ "$nrc" -ne 0 ]] || ! cmp -s "$old_out" "$new_out"; then
        echo "FAIL corpus: v6/v7 differ: $src (v6 rc=$orc, v7 rc=$nrc)"
        diff -u "$old_out" "$new_out" || true
        fail=$((fail+1))
    fi
done
echo "  corpus: compared=$compared, v6-rejected=$skipped"
pass=$((pass+compared+skipped))

echo "TOTAL: pass=$pass fail=$fail"
[[ "$fail" -eq 0 ]]
