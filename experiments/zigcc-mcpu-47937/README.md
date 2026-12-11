# zigcc mcpu cap (muse 47937)

Root cause (47888): zig cc without -target/-mcpu probes the build host.
On an AVX512VL host its compiler_rt memset carries EVEX instructions
(vpbroadcastb %ymm, 6 sites in slaredis-llvm v3), SIGILL on AVX2-only
machines. SA objects and the sa_std archive were clean.

Fix: src/driver/zigcc.zig appends -mcpu=x86_64_v3 to every x86_64
argv it builds (exe/obj/shared/asm-exe; native or x86_64 triple).
Non-x86_64 triples get no cap. Wasm already pins generic+simd128.
Relocatable merge compiles nothing and stays uncapped.

## Probes (run.sh)
- gate(): objdump zmm/evex/kmask counts; pass iff all zero.
- Differential: rebuild slaredis (LLVM route, plain v3 sa_std archive
  with no injected mem objects) with baseline sa vs patched sa.
  Baseline must FAIL the gate (evex>0), patched must PASS, and the
  patched binary must answer set/get/incr in poll smoke.
- A small C memset probe does NOT reproduce: memset resolves to the
  glibc PLT and compiler_rt is never pulled. Only the full link
  (archive members referencing memset/memcpy/strlen) pulls it.

Env: SA_BASE, SA_NEW, SLAREDIS_SRC, SA_STD_DIR_PLAIN, WORK.
