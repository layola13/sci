# RESULT-SEG62

CB seg-62 cold-cache asm defect fixes. Tree: `/media/vdb/cb-seg62-work`,
branch `cb-62-asm-fixes`, base `a84af549b9697d32fb0f03586d23951b6cd85a73`.
No test suites were run; only the two named minims below (plus the LLVM
comparison leg required by defect 2).

## Environment (same for every command below)

- TREE: `/media/vdb/cb-seg62-work`
- isolated HOME: `/tmp/seg62-repro/home`
- `SA_STD_DIR=/media/vdb/landing-sci`
- canary sources: `/media/vdb/canary-kit/hello.sa`, `/media/vdb/canary-kit/spawn42.sa`
- zig: `/home/ctyun/.local/bin/zig`, version 0.17.1
- BEFORE binary: `/media/vdb/landing-sci/zig-out/bin/sa`, built from the same
  commit `a84af549` as the tree base (verified with `git -C /media/vdb/landing-sci rev-parse HEAD`)
- AFTER binary: TREE-built `/media/vdb/cb-seg62-work/zig-out/bin/sa`
- work dir: `/tmp/seg62-repro/work`

The debug-built `sa` prints `error(DebugAllocator)` leak traces on stderr for
several link paths. They are pre-existing CLI allocator leaks, independent of
these defects; they do not change any exit code or program stdout and are
omitted from the excerpts below except where explicitly noted.

## Minims

### Minim 1 (defect 1)

`/media/vdb/canary-kit/hello.sa` (772 bytes, unchanged canary). Its observable
core is `tmp = 40 + 2`, `v = (tmp << 32) >> 32`, print `hello=42`, return `v - 42`.
The failing invocation is the named one:

```
sa build-asm --asm-driver=zigcc hello.sa -o hello_exe
```

Pass criterion: build rc=0, `./hello_exe` rc=0, stdout `hello=42`.

### Minim 2 (defect 2)

Frozen as `experiments/asm_exp/programs/seg62_spawn_join_min.sa` (58 lines) in
the tree. It is the smallest spawn/join shape that still fails on the asm
route and passes on LLVM:

```
@import "sa_std/io/print.sai"
@import "sa_std/thread.sa"

@const VT = vtable { call = @worker }

@ffi_wrapper spawn(*slot: ptr):
L_ENTRY:
    vt = &VT
    fn = load vt+0 as ptr
    raw = *fn
    safe = assume_safe raw
    EXPAND THREAD_SPAWN h, *safe, *slot
    store slot+0, h as i32
    !h
    !safe
    !raw
    !fn
    !vt
    return

@worker(&slot: ptr) -> i32:
L_ENTRY:
    store slot+8, 42 as i64
    !slot
    return 0

@work() -> i64:
L_ENTRY:
    cell = alloc 16
    store cell+0, 0 as i32
    store cell+8, 0 as i64
    call @spawn(*cell)
    h = load cell+0 as i32
    EXPAND THREAD_JOIN_STATUS st, h, *cell
    ok = eq st, 0
    br ok -> L_OK, L_ERR
L_OK:
    v = load cell+8 as i64
    !ok
    jmp L_END
L_ERR:
    panic(17)
    v = 0
    !ok
    jmp L_END
L_END:
    !st
    !h
    !cell
    return v

@main() -> i32:
L_ENTRY:
    r = call @work()
    !r
    @const S = utf8:"spawn42=42\n"
    call @sa_print_bytes(&S, 11)
    return 0
```

Shrinking notes: the `@import "sa_std/core/result.sa"` Result unwrap, the
inline-vs-pthread branch, the fnptr vtables for `work`/`main`, and the shl/shr
truncation were dropped. The join-status check had to stay inside a non-main
function (`@work`): with the check in `main`, the bogus `0(%rbp)` read returns
the process-entry rbp, which is 0, so the program accidentally passed. In a
callee, `0(%rbp)` is a nonzero saved rbp, so the status compare fails and the
minim reproduces the original `rc=17`.

## Defect 1: zigcc intermediates and crt1

### Before

```
$ cd /tmp/seg62-repro/work
$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/landing-sci/zig-out/bin/sa build-asm --asm-driver=zigcc hello.sa -o hello_exe
rc=1
stdout: (empty)
stderr:
error[asm-link]: zig cc failed /home/ctyun/.local/bin/zig cc -fno-sanitize=all -O0 hello_exe.s ./entry_stub.s.hello_exe ./sa_std_runtime.s.hello_exe -o hello_exe
error: ./entry_stub.s.hello_exe: unrecognized file extension
$ test -x hello_exe; echo $?
1
```

`zig cc` dispatches on the final extension of every input. `stubPath` in
`src/cli/build_asm_link.zig` names the stubs `entry_stub.s.<outname>` and
`sa_std_runtime.s.<outname>`, so zig cc sees the outname as the file type and
rejects it. The `system` driver assembles those same names with `as --64`
first, which is extension-agnostic, so it was unaffected.

An intermediate measurement after only fixing the names showed a second
layer:

```
error[asm-link]: zig cc failed /home/ctyun/.local/bin/zig cc -fno-sanitize=all -O0 hello_exe.s ./entry_stub.s.hello_exe.s ./sa_std_runtime.s.hello_exe.s -o hello_exe
ld.lld: error: duplicate symbol: _start
>>> defined at /usr/lib/gcc/x86_64-linux-gnu/13/../../../x86_64-linux-gnu/crt1.o:(_start)
>>> defined at hello_exe.s:17
```

The emitted `.s` defines `_start` itself; the default `zig cc` link pulls in
crt1.o, which defines it too. The fix therefore also passes `-nostdlib` for
the asm zigcc argv.

### Fix

- `src/cli/build_asm_link.zig`: new `zigccStubPath` appends `.s` to the two
  stub names; `linkAsmExe` selects it only for `.zigcc`. The `.system` branch
  keeps calling `stubPath` unchanged, so its names and argv stay byte-identical.
- `src/driver/zigcc.zig`: `argvForAsmExe` appends `-nostdlib`, so no crt1.o is
  pulled in and the emitted `_start` is the only one.
- `parseAsmDriver` is untouched; illegal values still fail loudly:
  `error: invalid --asm-driver 'ld' (expected 'system' or 'zigcc')`, rc=1.

### After

```
$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/cb-seg62-work/zig-out/bin/sa build-asm --asm-driver=zigcc hello.sa -o hello_exe
build_rc=0
stdout: (empty)
stderr: (only the pre-existing DebugAllocator traces)
$ ./hello_exe
hello=42
run_rc=0
$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/cb-seg62-work/zig-out/bin/sa build-asm --asm-driver=ld hello.sa -o bad
rc=1
stderr: error: invalid --asm-driver 'ld' (expected 'system' or 'zigcc')
```

## Defect 2: asm route spawn/join shape

### Before

```
$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/landing-sci/zig-out/bin/sa build-asm --asm-driver=system seg62_spawn_join_min.sa -o min_sys
build_rc=0
stderr: (only DebugAllocator traces)
$ ./min_sys
run_rc=17
stdout: (empty)
stderr: (empty)

$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/landing-sci/zig-out/bin/sa build-exe seg62_spawn_join_min.sa -o min_llvm
build_rc=0
$ ./min_llvm
spawn42=42
run_rc=0
```

The original canary showed the same signature: `spawn42.sa` via
`build-asm --asm-driver=system` linked but `run_rc=17`, stdout empty; via
`build-exe` it printed `spawn42=42`, `run_rc=0`.

### Layering evidence

1. **Frontend / source is fine.** The same minimized source passes on the LLVM
   route both before and after, byte-identical stdout. So this is not a
   flattener, verifier, or source defect.

2. **Entry stub is not the cause.** The emitted `entry_stub.s.<out>` is 89
   bytes both before and after and is the same stub used by the hello minim,
   which links and runs correctly. The `_start` it pairs with calls `main`
   and exits via syscall 60.

3. **Emitter is the primary cause.** Before/after emitted assembly for the
   frozen minim, diffed from the two binaries (both with `build-asm <src> -o ...`):

```
@@ -30,8 +30,12 @@
     movq %rax, -32(%rbp)
     movq -32(%rbp), %rax
     movq %rax, -40(%rbp)
+    movq -40(%rbp), %rdi
+    movq -8(%rbp), %rsi
+    call pthread_spawn
+    movq %rax, -48(%rbp)
     movq -8(%rbp), %r10
-    movq 0(%rbp), %rax
+    movq -48(%rbp), %rax
     movl %eax, (%r10)
     leave
     ret
@@ -70,7 +74,11 @@
     movq -8(%rbp), %r10
     movslq (%r10), %rax
     movq %rax, -16(%rbp)
-    movq 0(%rbp), %rax
+    movq -16(%rbp), %rdi
+    movq -8(%rbp), %rsi
+    call sa_pthread_join
+    movq %rax, -24(%rbp)
+    movq -24(%rbp), %rax
     movq $0, %rcx
     cmpq %rcx, %rax
     sete %al
```

   `emit_x86/mod.zig` expands `EXPAND NAME ...` only when a `[MACRO] NAME`
   definition exists in the same source. `THREAD_SPAWN` and
   `THREAD_JOIN_STATUS` are defined in `@import "sa_std/thread.sa"`, which
   this backend never resolves, so `emitFunction` hit `expandDest(line) != null`
   and silently skipped the lines. Their destinations (`h`, `st`) were never
   assigned and never reserved by `collectVarNames` (it reserves the bogus
   name `THREAD_SPAWN h`), so `slotOffset` returned 0 and the reads became
   `0(%rbp)`, the saved rbp. In a callee that value is nonzero, so `eq st, 0`
   was false and the program entered `panic(17)`.

4. **Runtime interaction is the required second layer.** The embedded
   `runtime_stub` in `build_asm_link.zig` was a 622-byte subset with only
   `sa_mem_*`; it had no thread symbols, which is why the before build linked
   at all: the skipped EXPANDs emitted no external references. A control
   experiment with explicit `@extern` calls (`experiments/asm_exp/programs/sy_pthread.sa`)
   on the before binary failed at link:

```
ld: sy_pthread_exe.s.o: in function `main_L_ENTRY':
(.text+0x97): undefined reference to `pthread_spawn'
ld: (.text+0xa8): undefined reference to `sa_pthread_join'
ld: (.text+0xb5): undefined reference to `pthread_drop'
```

   So expanding the macros alone would have turned the `rc=17` into a link
   failure. Both layers had to be fixed for the minim to pass.

The defect is in the emitter, with a runtime-symbol gap exposed at the
emitter/runtime boundary. It is not in the shared entry stub and not in the
LLVM/shared frontend.

### Fix

- `src/emit_x86/mod.zig`: mirror the three sa_std thread macro bodies as
  builtins (`THREAD_SPAWN`, `THREAD_JOIN_STATUS`, `THREAD_DROP`), gated on the
  source actually EXPANDing them, following the existing VEC builtin pattern.
  Callers already pass `*cell` for the out pointer, which `parseOperand`
  lowers to the pointer value in the slot, so the builtin body uses
  `%out_ptr` directly rather than `*%out_ptr`.
- `experiments/asm_exp/programs/seg62_spawn_join_min.sa`: frozen regression
  minim.
- `src/cli/build_asm_link.zig`: add `pthread_spawn`, `sa_pthread_join` and
  `pthread_drop` to the embedded asm runtime stub with the same staged
  semantics as `link_model.py:RUNTIME_STUB` (spawn synchronously calls the
  entry and issues a handle from 1; join and drop return 0).

### After

```
$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/cb-seg62-work/zig-out/bin/sa build-asm --asm-driver=system seg62_spawn_join_min.sa -o min_sys
build_rc=0
$ ./min_sys
spawn42=42
run_rc=0

$ HOME=/tmp/seg62-repro/home SA_STD_DIR=/media/vdb/landing-sci /media/vdb/cb-seg62-work/zig-out/bin/sa build-exe seg62_spawn_join_min.sa -o min_llvm
build_rc=0
$ ./min_llvm
spawn42=42
run_rc=0
```

Original canary rechecked on the fixed binary, both asm drivers:

```
$ .../sa build-asm --asm-driver=system spawn42.sa -o orig42_system   -> build_rc=0
$ ./orig42_system                                                    -> run_rc=0, stdout "spawn42=42"
$ .../sa build-asm --asm-driver=zigcc  spawn42.sa -o orig42_zigcc    -> build_rc=0
$ ./orig42_zigcc                                                     -> run_rc=0, stdout "spawn42=42"
```

## Fix commits

- `0d55e353` — `fix(asm): zigcc stub inputs end in .s and link without crt1`
- `46ede26e` — `fix(asm): expand imported thread macros and link their host symbols`

Neither commit message contains a backtick.

## Verification boundaries

- `zig build` from the TREE: rc=0 (only the pre-existing note that the
  wasm32-wasi cache prewarm is skipped because that archive is absent).
- No full test suite was run. Only the two named minims, their LLVM
  comparison leg, the illegal-driver check, and the original canary rechecks
  were executed, as scoped by the task.
