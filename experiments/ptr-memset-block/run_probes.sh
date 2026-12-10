#!/bin/bash
# PTR_MEMSET_BLOCK missing-[END_MACRO] harness (muse 45880).
# Run from the sci repo root:
#   bash experiments/ptr-memset-block/run_probes.sh
# SA env var overrides the sa binary (default: $ROOT/zig-out/bin/sa).
#
# Two legs per probe, both must exit with the probe truth:
#  llvm: probe as written (@import "sa_std/ptr.sa"), `sa build`.
#        Exercises the flattener macro registry.
#  asm:  flattened shape -- the three PTR_*_BLOCK macro blocks are
#        extracted verbatim from sa_std/core/ptr/ptr.sa by a sequential
#        [MACRO]..[END_MACRO] scan (the same shape collectMacros in
#        src/emit_x86/mod.zig sees in a flattened .sa) and prepended to
#        the probe body without the @import, then
#        `sa build-asm --asm-driver=system`. The asm backend does not
#        resolve @import, so the import form would drop every EXPAND
#        (known import blindness, not this defect).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SA="${SA:-$ROOT/zig-out/bin/sa}"
P="$ROOT/experiments/ptr-memset-block/probes"
OUT="$ROOT/experiments/ptr-memset-block/passafter"
ZIGDIR="$(ls -d /media/vdb/sa-build-exe-matrix/toolchain-zig 2>/dev/null)"
[ -n "$ZIGDIR" ] && export PATH="$ZIGDIR:$PATH"
mkdir -p "$OUT"
export HOME="$OUT/home"
mkdir -p "$HOME"
python3 - "$ROOT/sa_std/core/ptr/ptr.sa" "$OUT/ptr_block_macros.sa" <<'PYEOF'
import sys
src = open(sys.argv[1]).read().splitlines()
want = {"PTR_MEMCPY_BLOCK", "PTR_MEMSET_BLOCK", "PTR_MEMMOVE_BLOCK"}
out, cur, keep = [], None, False
for line in src:
    s = line.strip()
    if cur is None and s.startswith("[MACRO]"):
        name = s[len("[MACRO]"):].strip().split()[0]
        cur, keep = name, name in want
        if keep:
            out.append(line)
        continue
    if cur is not None:
        if keep:
            out.append(line)
        if s.startswith("[END_MACRO]"):
            cur, keep = None, False
            if keep:
                out.append("")
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
cd "$P" || exit 1
pass=0; fail=0
for f in p_*.sa; do
  n="${f%.sa}"
  case "$n" in
    p_memset_block) want=65 ;;
    p_memset_partial) want=64 ;;
    p_memmove_block) want=66 ;;
    p_memcpy_block) want=67 ;;
    *) want="?" ;;
  esac
  d="$OUT/$n"
  rm -rf "$d"; mkdir -p "$d"
  cp "$f" "$d/"
  grep -v '^@import' "$f" > "$d/$n.body.sa"
  cat "$OUT/ptr_block_macros.sa" "$d/$n.body.sa" > "$d/$n.flat.sa"
  (cd "$d" && "$SA" build-asm --asm-driver=system --no-incremental -o "$n.exe" "$n.flat.sa" >build-asm.log 2>&1)
  brc=$?
  if [ $brc -eq 0 ]; then (cd "$d" && ./"$n.exe" >run-asm.log 2>&1); arc=$?; else arc="BUILDFAIL"; fi
  (cd "$d" && "$SA" build --no-incremental "$n.sa" -o "$n.llvm" >build-llvm.log 2>&1)
  lbrc=$?
  if [ $lbrc -eq 0 ]; then (cd "$d" && ./"$n.llvm" >run-llvm.log 2>&1); lrc=$?; else lrc="BUILDFAIL"; fi
  if [ "$arc" = "$want" ] && [ "$lrc" = "$want" ]; then verdict=PASS; pass=$((pass+1)); else verdict=FAIL; fail=$((fail+1)); fi
  echo "$verdict $n want=$want asm=$arc llvm=$lrc asmbuild_rc=$brc llvmbuild_rc=$lbrc"
done
python3 - "$ROOT/sa_std/core/ptr/ptr.sa" <<'PYEOF2'
import sys
lines = open(sys.argv[1]).read().splitlines()
depth = opens = closes = 0
bad = []
for i, line in enumerate(lines, 1):
    s = line.strip()
    if s.startswith("[MACRO]"):
        opens += 1
        if depth:
            bad.append(i)
        depth += 1
    elif s.startswith("[END_MACRO]"):
        closes += 1
        depth -= 1
        if depth < 0:
            bad.append(i)
            depth = 0
ok = opens == closes and depth == 0 and not bad
print("MACRO_BALANCE %s opens=%d closes=%d nested_or_stray=%s" % ("ok" if ok else "BAD", opens, closes, bad))
sys.exit(0 if ok else 1)
PYEOF2
bal=$?
echo "TOTAL pass=$pass fail=$fail balance_rc=$bal"
[ $fail -eq 0 ] && [ $bal -eq 0 ]
