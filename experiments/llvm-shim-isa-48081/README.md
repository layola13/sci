# LLVM shim ISA cap (muse 48081)

Root cause: sa_llvmc_emit_module_object / sa_llvmc_emit_module_artifacts
in src/emit_llvm_llvmc_shim.c created the LLVM TargetMachine with
LLVMGetHostCPUName()/LLVMGetHostCPUFeatures() for native builds --
-mcpu=native by another name. On an AVX512 build host the emitted SA
objects carry EVEX instructions (ymm16-31, vpermt2d) and SIGILL on
AVX2-only machines, even though the shipped sa_std archive only
assumes x86-64-v3. This is the shim-side twin of the zig cc cap
(47937, src/driver/zigcc.zig).

Fix: select_target_cpu() pins every x86_64/amd64 triple (native or
cross) to x86-64-v3 with no extra features. Non-x86_64 keeps the old
behavior (host CPU native, generic cross). The datalayout-only
TargetMachine in apply_native_target_layout stays generic: it emits
no code.

## Probes (run.sh)
- probe.sa: opaque fill + memcpy 256 + byte-sum loop. The sum loop
  vectorizes; under a native AVX512 TargetMachine the object carries
  EVEX (measured evex=46, zmm=0 on the 25027 Skylake host), under the
  v3 cap it must be EVEX-free while keeping ymm (AVX2) codegen.
- Differential: baseline sa must FAIL the gate, patched sa must PASS,
  for both native and explicit --target x86_64-linux-gnu.
- False-rejection probe: --target aarch64-linux-gnu must still build
  an aarch64 object.
- Note: a memset/memcpy-only probe does NOT reproduce (folded to libc
  calls / constants); the opaque fill + reduction is load-bearing.
  The full-binary gate also stays red until the sa_std archive ISA
  segment lands; this harness gates the shim-emitted object only.

Env: SA_BASE, SA_NEW, WORK. Run from repo root, zig on PATH.
