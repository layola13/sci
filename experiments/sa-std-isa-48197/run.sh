#!/bin/bash
# Differential ISA-cap gate for the sa_std archive (muse 48197).
# Run from the repo root. Env: WORK (scratch dir), ZIG (default: zig on PATH).
# On an AVX512 host the pre-fix tree FAILs the native gate (zmm>0);
# the patched tree must PASS every gate below.
set -u
WORK=${WORK:?}
ZIG=${ZIG:-zig}
mkdir -p "$WORK"
fail=0

gate() {
  objdump -d "$1" > "$WORK/gate.dump" 2>/dev/null
  local z e k y
  z=$(grep -c '%zmm' "$WORK/gate.dump" || true)
  # EVEX prefix at an instruction start: 62 + >=3 more bytes + mnemonic.
  # The looser '62 xx' pattern false-positives on immediate continuation
  # lines (e.g. movl $0x64636261 split as '62 63 64' = "bcd").
  e=$(grep -cP ':\t62( [0-9a-f]{2}){3,} +\t[a-z]' "$WORK/gate.dump" || true)
  k=$(grep -cE '\{k[0-7]|%k[0-7][,)]' "$WORK/gate.dump" || true)
  y=$(grep -c '%ymm' "$WORK/gate.dump" || true)
  echo "GATE $2 zmm=$z evex=$e kmask=$k ymm=$y"
  [ "$z" = 0 ] && [ "$e" = 0 ] && [ "$k" = 0 ] && [ "$y" -gt 0 ]
}

run_gate() { # file label
  gate "$1" "$2"
  local rc=$?
  echo "GATE_RC $2=$rc (expect 0 patched)"
  [ "$rc" = 0 ] || fail=1
}

run_build() { # label, then zig build args
  local label=$1
  shift
  "$ZIG" build "$@"
  local rc=$?
  echo "BUILD_RC $label=$rc (expect 0)"
  [ "$rc" = 0 ] || fail=1
}

# 1. Default (native) build: static + shared archive capped at v3,
#    AVX2 (ymm) retained.
run_build native sa-std-static sa-std-shared -Doptimize=ReleaseFast
run_gate artifacts/sa_std/libsa_std.a native-static
run_gate zig-out/lib/libsa_std.so native-shared

# 2. Explicit higher -Dcpu must not bypass the archive ceiling.
run_build cpu-v4 sa-std-static -Doptimize=ReleaseFast -Dcpu=x86_64_v4
run_gate artifacts/sa_std/libsa_std.a cpu-v4-static

# 3. Non-x86 archive still builds (no false rejection).
run_build wasm sa-std-static -Doptimize=ReleaseFast -Dtarget=wasm32-wasi
ls -la artifacts/sa_std/wasm32-wasi/libsa_std.a || fail=1

# Restore the default native archive so the tree is left as found.
run_build restore sa-std-static -Doptimize=ReleaseFast
run_gate artifacts/sa_std/libsa_std.a restored-static

echo "OVERALL_FAIL=$fail"
exit "$fail"
