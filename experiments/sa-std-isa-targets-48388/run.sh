#!/bin/bash
# sa_std archive ISA patrol, remaining targets (muse 48388).
# Run from repo root. Env: WORK (scratch), ZIG (default zig on PATH).
# x86_64 archives must stay at the x86_64_v3 ceiling: zmm/EVEX/kmask = 0
# with ymm > 0 (AVX2 retained). Cross linux archives must build without
# host ICU (undefined unorm2_* refs are satisfied at the final user link
# from the target sysroot). aarch64 is disassembled with llvm-objdump --
# host GNU objdump cannot decode it and would report a vacuous 0.
set -u
WORK=${WORK:?}
ZIG=${ZIG:-zig}
mkdir -p "$WORK"
fail=0

gate_x86() { # file label
  objdump -d "$1" > "$WORK/gate-$2.dump" 2> "$WORK/gate-$2.err"
  local z e k y
  z=$(grep -c '%zmm' "$WORK/gate-$2.dump" || true)
  e=$(grep -cP ':\t62( [0-9a-f]{2}){3,} +\t[a-z]' "$WORK/gate-$2.dump" || true)
  k=$(grep -cE '\{k[0-7]|%k[0-7][,)]' "$WORK/gate-$2.dump" || true)
  y=$(grep -c '%ymm' "$WORK/gate-$2.dump" || true)
  echo "GATE $2 zmm=$z evex=$e kmask=$k ymm=$y file=$1"
  ls -la "$1"; sha256sum "$1"
  if [ "$z" = 0 ] && [ "$e" = 0 ] && [ "$k" = 0 ] && [ "$y" -gt 0 ]; then
    echo "GATE_RC $2=0"
  else
    echo "GATE_RC $2=1"; fail=1
  fi
}

build_static() { # label [zig build args...]
  local label=$1; shift
  echo "=== BUILD $label args=$* ==="
  "$ZIG" build sa-std-static -Doptimize=ReleaseFast "$@"
  local rc=$?
  echo "BUILD_RC $label=$rc"
  [ "$rc" = 0 ] || fail=1
  return $rc
}

undef_icu() { # file label
  echo "UNDEF_ICU $2=$(nm "$1" 2>/dev/null | grep -c ' U unorm2_' || true)"
}

# 1. x86_64 windows cross: same v3 ceiling, previously unprobed.
if build_static win-gnu -Dtarget=x86_64-windows-gnu; then
  gate_x86 artifacts/sa_std/x86_64-windows-gnu/sa_std.lib win-gnu
fi
# 2. windows + explicit -Dcpu=x86_64_v4 must not bypass the ceiling.
if build_static win-gnu-v4 -Dtarget=x86_64-windows-gnu -Dcpu=x86_64_v4; then
  gate_x86 artifacts/sa_std/x86_64-windows-gnu/sa_std.lib win-gnu-v4
fi
# 3. x86_64 musl cross (no host ICU, sock_core msghdr ptrCast).
if build_static musl -Dtarget=x86_64-linux-musl; then
  gate_x86 artifacts/sa_std/x86_64-linux-musl/libsa_std.a musl
  undef_icu artifacts/sa_std/x86_64-linux-musl/libsa_std.a musl
fi
# 4. aarch64 linux gnu: builds, no SVE z-regs, NEON retained.
if build_static aarch64 -Dtarget=aarch64-linux-gnu; then
  f=artifacts/sa_std/aarch64-linux-gnu/libsa_std.a
  ls -la "$f"; sha256sum "$f"
  llvm-objdump -d "$f" > "$WORK/gate-aarch64.dump" 2> "$WORK/gate-aarch64.err"
  lines=$(wc -l < "$WORK/gate-aarch64.dump")
  sve=$(grep -cE '\bz[0-9]+\.' "$WORK/gate-aarch64.dump" || true)
  neon=$(grep -cE '\bv[0-9]+\.' "$WORK/gate-aarch64.dump" || true)
  echo "GATE aarch64 dump_lines=$lines sve_zreg=$sve neon_vreg=$neon"
  if [ "$lines" -gt 1000 ] && [ "$sve" = 0 ] && [ "$neon" -gt 0 ]; then
    echo "GATE_RC aarch64=0"
  else
    echo "GATE_RC aarch64=1"; fail=1
  fi
  undef_icu "$f" aarch64
fi
# 5. wasm32-wasi: builds (no false rejection), record size/sha.
if build_static wasm -Dtarget=wasm32-wasi; then
  f=artifacts/sa_std/wasm32-wasi/libsa_std.a
  ls -la "$f"; sha256sum "$f"
fi
# 6. native regression (host linux still links host ICU).
if build_static native; then
  gate_x86 artifacts/sa_std/libsa_std.a native
fi

echo "OVERALL_FAIL=$fail"
exit "$fail"
