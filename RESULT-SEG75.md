# RESULT-SEG75 — DEF-WASM-STD-ARCHIVE-BUILD (sci side, DEF xciii)

Tree: /media/vdb/cb-seg75-work
Branch: cb-75-wasm-archive
Base at task start: 5dfcaa76 (merge of cb-65-json-swar into main-merge).
Rebase: main had moved past that commit along the integration chain
        341fec53 -> 5dfcaa76 -> d07d1d66 -> 1b5899cd -> 014568cd,
        so the branch was rebased onto 014568cd (current sci main, also the
        base of the later seg-78/seg-79 branches) before any source edit.
No merge, no push, no other tree modified. Canary scripts were not changed.

## Environment

- zig 0.17.1 (/home/ctyun/.local/bin/zig)
- node v24.20.0 (canary pin is v22 or newer; wasmtime is not installed here)
- /usr/bin/llvm-objcopy and /usr/bin/llvm-objcopy-18: LLVM 18.1.3
- /usr/bin/llvm-objcopy-14: LLVM 14.0.6
- /usr/bin/objcopy: GNU binutils 2.42
- canary kit extracted read-only from /media/vdb/canary-kit/kit.tgz into /tmp/seg75-canary
- canary SLA sources copied from /media/vdb/lxxv-canary into /tmp/seg75-sla
  (so no other tree was written to)

## Reproduction on the unmodified tree

Archive build used by the prepush canary (the canary expects
artifacts/sa_std/wasm32-wasi/libsa_std.a, per its run_wasm_smoke comment):

    zig build -Dtarget=wasm32-wasi sa-std-static --summary all

Failure 1, stock llvm-objcopy (log /tmp/seg75-repro-before.log):

    run /usr/bin/llvm-objcopy (sa_growvec_unit.o) failure
    /usr/bin/llvm-objcopy: error: only flags for section dumping, removal,
      and addition are supported
    failed command: /usr/bin/llvm-objcopy --keep-global-symbols ... \
      .../sa_growvec_unit.o .../sa_growvec_unit.o
    Build Summary: 6/11 steps succeeded (1 failed)

Failure 2, the other available objcopy, run directly on the same assembled
wasm object (the build code only tries llvm-objcopy for wasm):

    /usr/bin/objcopy: ...: file format not recognized          (rc=1)
    /usr/bin/llvm-objcopy-14: error: only flags for section
      dumping, removal, and addition are supported            (rc=1)
    /usr/bin/llvm-objcopy-18: same error                       (rc=1)

So the flag exists in --help but no installed tool can apply it to a wasm
object: LLVM objcopy implements only section operations for wasm, and GNU
objcopy does not read wasm at all.

Failure 3, with objcopy bypassed by removing it from PATH (which triggers
the pre-existing "llvm-objcopy not found" wasm fallback), log
/tmp/seg75-repro-nobjcopy.log:

    sa-std-static: llvm-objcopy not found; wasm GrowVec unit archived
      unlocalized (non-surface globals retained)
    error: <inline asm>:4:2: instruction requires: atomics
            memory.atomic.wait32 0
    failed command: ... zig build-lib ... -target wasm32-wasi -mcpu baseline ...

Isolation showed that the C file compiles cleanly on its own for wasm32-wasi
(zig cc -target wasm32-wasi -c src/runtime/sa_pthread_host.c -> rc=0), but
the baseline build-lib of the archive emits Zig std.Thread.join's
memory.atomic.wait32 through the archive's forced export set. A patched
temporary copy of Zig's std lib proved that this inline asm is the source:
replacing it made the Debug archive compile. The pthread host source still
needs a no-threads stance on wasi because real host pthreads do not exist
there and the wasi pthread headers carry the same atomics-dependent paths.

## Fix (two items, no canary script changes)

1. build/steps_cli.zig — sound objcopy selection for wasm.
   findWasmLocalizingObjcopy() compiles a tiny throwaway wasm32-wasi object
   with the same zig toolchain, then tries each generic llvm-objcopy name in
   turn with --keep-global-symbols on that object. Only a tool that performs
   the real operation is selected; the decision is pure tool-capability
   detection, with no hostname, version, or machine special case.
   If no tool can localize a wasm object, the existing pre-fix behaviour is
   kept: the raw GrowVec object is archived with a loud message. Native
   targets still require an objcopy and still fail loudly when none exists.
   The native path is unchanged.

2. src/runtime/sa_pthread_host.c — compile stance under baseline atomics.
   Under __wasi__ the file now defines the three sa_host_pthread_* shims
   directly (no dlfcn.h / pthread.h include) and reports EINVAL (22), which
   is the correct no-threads answer for baseline wasm32-wasi. The real
   glibc/dlsym implementation is unchanged for every other target.

   build/steps_sastd.zig — the matching build-code stance: the wasm sa_std
   library is optimized (ReleaseFast) so the forced host-thread export set
   is dropped before codegen; no memory.atomic.wait32 is emitted for the
   baseline CPU. Native libraries remain Debug with the real shims.

## Evidence

### wasm sa_std archive (AFTER)

    zig build -Dtarget=wasm32-wasi sa-std-static --summary all
    sa-std-static: no objcopy can localize globals in a wasm object;
      wasm GrowVec unit archived unlocalized (non-surface globals retained)
    Build Summary: 9/9 steps succeeded
    sa-std-static success
    artifacts/sa_std/wasm32-wasi/libsa_std.a   3338192 bytes

log: /tmp/seg75-after-archive2.log

### native std build (AFTER)

    zig build install --summary all        -> rc=0 (installs zig-out/bin/sa)
      run /usr/bin/llvm-objcopy (sa_growvec_unit.o) success   (native path)
    zig build sa-std-static --summary all  -> rc=0
    Build Summary: 11/11 steps succeeded
      compile lib sa_std debug native cached

logs: /tmp/seg75-install.log, /tmp/seg75-native-std.log

### standard canary exe cells (AFTER, same sa binary)

    hello:    build rc=0, run rc=0, stdout "hello=42"
    spawn42:  build rc=0, run rc=0, stdout "spawn42=42"
    barrier123_exe: build rc=0, run rc=3, stdout "3"

Built with the canary's own sources (kit hello.sla / spawn42.sla and
lxxv-canary demos/rosetta/123_barrier_sync/main.sla) and the canary's
SA_STD_DIR / SLA_NO_FRESHNESS_CACHE / SA_PLUGIN_DEV settings.

### wasm canary cell, fib shape (AFTER)

Hermetic stdroot assembled exactly as run_canary.sh run_wasm_smoke does:
copy of sa_std plus the two built archives placed at libsa_std.a and
wasm32-wasi/libsa_std.a. wasmtime is absent, so the canary's node WASI runner
was used (node v24.20.0, above the v22 gate).

    sa sla build-exe prog.sla -o prog.native       -> rc=0
    ./prog.native                                  -> rc=0, stdout "fib30=832040"
    sa build-wasm prog.sla -o prog.wasm --target wasm32 -> rc=0, 63933 bytes
    node run_wasi.mjs prog.wasm                    -> rc=0, stdout "fib30=832040"
    cmp native.out wasm.out                        -> byte-identical

Only stderr is node's ExperimentalWarning for WASI; stdout and exit codes
match the native oracle exactly.

## Test boundary

- No canary script, kit source, or SLA tree was modified; the two canary
  trees used for reproduction live under /tmp.
- No merge was performed and nothing was pushed.
- Changes are confined to build/steps_cli.zig, build/steps_sastd.zig and
  src/runtime/sa_pthread_host.c, plus this report.
