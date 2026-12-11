# sa_std archive ISA patrol, remaining targets (muse 48388)

Follow-up to experiments/sa-std-isa-48197 (native + v4 bypass + wasm).
This patrol covers the remaining archive targets on base afb6416c:
x86_64-windows-gnu (default and -Dcpu=x86_64_v4), x86_64-linux-musl,
aarch64-linux-gnu, wasm32-wasi, plus a native regression rebuild.

## Run

From the repo root, with zig and llvm-objdump on PATH:

    WORK=/tmp/sa-std-isa-48388 bash experiments/sa-std-isa-targets-48388/run.sh

## Findings fixed in this segment

1. Cross linux archives (musl, aarch64) failed to build at all:
   build/steps_sastd.zig linked host icuuc/icudata into every linux
   target, and zig aborts the archive build when no target sysroot
   provides them. ICU is now linked only when the target is linux
   with host arch+abi; cross archives keep undefined unorm2_* refs
   (measured 5 each) for the final user link to satisfy from the
   target sysroot.
2. musl then exposed src/runtime/sa_std/sock_core.zig:460: sendmsg
   passed the libc msghdr type where os.linux.msghdr_const is
   expected (the two fork under musl). Fixed with @ptrCast, same
   form recvmsg already used.

## Gate notes

- x86_64 gate: zmm=0, EVEX=0, kmask=0, ymm>0 (v3 ceiling, AVX2 kept).
- aarch64 gate uses llvm-objdump: host GNU objdump cannot decode
  aarch64 and produced a 13-line header-only dump in patrol2, whose
  sve/neon=0 reading was vacuous. Re-measured with llvm-objdump:
  618190 dump lines, sve_zreg=0, neon_vreg=14273.
- wasm32-wasi is a build-only probe (no ISA gate claimed).

## Measured 2026-12-12 on 25027 (patrol/patrol2/patrol3 logs)

| target | BUILD_RC | gate | bytes | sha256 |
|---|---|---|---|---|
| win-gnu | 0 | zmm/evex/kmask=0 ymm=13505 | 10100830 | 36095a0d31c49cbc1d9f4b09b3cf08bad13cc14d7b039359d626bd6fbe523810 |
| win-gnu-v4 | 0 | zmm/evex/kmask=0 ymm=13505 | 10100830 | 36095a0d31c49cbc1d9f4b09b3cf08bad13cc14d7b039359d626bd6fbe523810 |
| musl | 0 | zmm/evex/kmask=0 ymm=19130, undef unorm2=5 | 36079604 | e862a8c4fb79cba8f1fb2bd800e9c3736be2f6efa48a5383c72410852c014770 |
| aarch64 | 0 | sve_zreg=0 neon_vreg=14273, undef unorm2=5 | 38291048 | 6f7d879a5606b1bf2683afbe1fadce6b65074963fbb72f6f6f935978e162c93d |
| wasm32-wasi | 0 | build only | 3336620 | 76bbf5d7eccdc43be7d57675a7c627d1373d697b2a2ab8e44600f33715cdd5d4 |
| native | 0 | zmm/evex/kmask=0 ymm=18720 | 35971620 | f560232df98629db3ab22c1377ad35392ffe46602585e6fe4fb6cf9e7331ebb9 |

Not claimed: final user-program link against musl/aarch64 sysroots
(no such sysroot on 25027), shared-library cross builds, and any
runtime execution of cross archives.
