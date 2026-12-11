# sa_std archive ISA cap probes (muse 48197)

The shipped `libsa_std.a` / `libsa_std.so` are linked into every user
program, and sa_std only assumes x86-64-v3. Before this fix the archive
was built for the build host's native CPU (the `standardTargetOptions`
default), so on an AVX512 host it carried EVEX (measured zmm=2425, evex=5209,
ymm=15814) and programs linking it SIGILLed on v3-only machines.
`build/steps_sastd.zig` now pins any x86_64 archive target (native or
cross, whatever `-Dcpu` said) to `x86_64_v3`; non-x86_64 targets are
unchanged. Twin of the zigcc cap (47937) and the LLVM shim cap (48081).

## Run

From the repo root, with zig on PATH:

    WORK=/tmp/sa-std-isa-48197 bash experiments/sa-std-isa-48197/run.sh

## Probes

1. Default native build: static and shared archives pass the
   zmm/EVEX/kmask = 0 gate with ymm > 0 (AVX2 retained, not a
   fall back to scalar/baseline). Pre-fix tree fails this gate on an
   AVX512 host.
2. `-Dcpu=x86_64_v4`: explicit higher CPU must not bypass the ceiling.
3. `-Dtarget=wasm32-wasi`: non-x86 archive still builds (no false
   rejection), published to `artifacts/sa_std/wasm32-wasi/`.

Not claimed: the `sa` compiler binary itself (built for the host by
design in this segment), and `libsa_std_asm.a` (already zmm=0; its C
objects are freestanding and its modules come from the asm emitter).

Gate note: the EVEX count requires the 0x62 prefix at an instruction
start (62 + at least 3 more bytes + a mnemonic). A looser byte scan
false-positives on immediate continuation lines in this archive
(4 hits, e.g. `movl $0x64636261` split as `62 63 64`).
