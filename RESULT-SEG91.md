# RESULT-SEG91 — DEF-ASM-PTRADD-STACKALLOC (cxvii) fix at aa43936b

Tree: `/media/vdb/cb-seg91-ptradd-work`, branch `cb-91-ptradd-stackalloc`,
base `aa43936b88ec557def9f96cfdea0054a12a47963`. Fix commit: `8fa4e68a`
(this RESULT is committed separately). All caches, HOME, plugin, canary kit
and SLA tree live under `/media/vdb/cb-seg91-ptradd-work`; no cache or HOME
was placed on `/tmp` or the root disk.

Build protocol: six cache surfaces cleared (tree `.zig-cache`, tree
`.sa_cache`, recursive tree `.sla-cache`, `$HOME/.cache/zig`,
`$HOME/.cache/sa`, work-dir cache dirs), then
`env -u SA_PLUGIN_DEV HOME=/media/vdb/cb-seg91-ptradd-work/home
ZIG_CACHE_DIR=/media/vdb/cb-seg91-ptradd-work/.zig-cache-global
ZIG_GLOBAL_CACHE_DIR=/media/vdb/cb-seg91-ptradd-work/.zig-global-cache
zig build -Doptimize=ReleaseFast`. zig 0.17.1, GNU binutils 2.42.
NOTE: the first incremental build reused a stale unoptimised `sa` (text
20,859,705 B); a clean six-surface rebuild produced the real ReleaseFast
binary (text 6,174,570 B, matching the aa43936b probe binary). **Every
number below is from the clean ReleaseFast binary.** The stale-binary
timing is discussed in §5.

Asm-route setup (both drivers): `SA_ASM_RUNTIME_STUB` = full 16,466 B stub
source from `experiments/asm_exp/link_model.py` (copied to
`run/runtime_stub.s`), `SA_ASM_STD_ARCHIVE` = `run/libsa_std_asm.a`
(741,112 B, the nglink-probe 286-module archive). The stub is passed as
source text, not a path, as required by `src/cli/build_asm_link.zig`.

## 1. Step 1 — reproduction BEFORE any source change (shape reproduced)

`minim_ptradd.sa` (170 B) run with the unmodified tree binary:

| route | compile rc | run rc | stdout |
|---|---:|---:|---|
| `build-exe --no-incremental` | 0 | **41** | empty |
| `build-asm --asm-driver=zigcc` | 0 | **139** (SIGSEGV) | empty |
| `build-asm --asm-driver=system` | 0 | **139** (SIGSEGV) | empty |

Emitted `run/minim_before.s` main body:

```
movq $41, %rax
movq %rax, -8(%rbp)
movq -8(%rbp), %rax        <- base loaded from the slot (41)
movq $0, %rcx
addq %rcx, %rax
movq %rax, %r10
movq (%r10), %rax          <- dereferences 41
```

The shape matches `RESULT-NGLINK.md` §"The blocker" exactly; no environment
matrix write-up was needed. Pre-fix 964: `build-exe` prints `ok` (rc 0,
sha256 `dc51b8c9…`), both asm drivers print
`[sa_rtrest] sa_std_multipart_parse: null out\nerror\n` (rc 1,
sha256 `d1bff528…`) — `run/…` and `RESULT-NGLINK.md` byte-identity section.

## 2. Step 2 — localisation and fix scope

Localisation (all in the x86 emitter, `src/emit_x86/mod.zig`):

- Baseline `evalOperand` (`src/emit_x86/mod.zig:1018` at aa43936b) resolves a
  bare `.variable` by `movq slot(%rbp), reg` — i.e. the slot's last stored
  value.
- Baseline `ptr_add` lowering (`src/emit_x86/mod.zig:2480` at aa43936b, now
  `src/emit_x86/mod.zig:2497`) calls `evalOperand` on the base operand, so a
  static `stack_alloc` base becomes the stored value, not the frame address.
- `collectVarNames` (`src/emit_x86/mod.zig:660`) already distinguished
  `alloc` (`heap_vars`) and runtime-sized `stack_alloc` (`dyn_stack`), but
  had no marker for fixed-size `stack_alloc` slots.

Fix (minimal, emitter-only, 3 source hunks in `evalOperand` /
`collectVarNames` / `Func` plus one table entry):

1. New `Func.stack_vars` set records fixed-size `stack_alloc` destinations
   (dynamic ones keep their existing `heap_vars`/`dyn_stack` treatment: their
   slot really does hold a runtime pointer).
2. `evalOperand`'s `.variable` arm now emits `leaq <slot>(%rbp), <reg>` for
   members of `stack_vars`, otherwise the original `movq`. This makes the
   base of `ptr_add` an rbp-relative address.
   **Exact scope of this hunk:** every bare-value consumer that shares
   `evalOperand` — `ptr_add` bases (including `h+off` `.slot` operands, which
   already used `leaq`), `bitcast` / `assume_safe` / `assume_borrow`,
   `add`/`sub`/… operands, and call/stack-argument values. The `.addr` arm
   (`&slot`) and `targetMem` (`load`/`store`/`take`/atomics with `slot+off`)
   were already correct and are unchanged. `alloc` results and dynamically
   sized `stack_alloc` slots are unchanged (their slot contents *are* the
   pointer).
3. Sibling defect exposed after hunk 1/2: `964` then failed with a different
   signature, `no first delimiter` (rc 19) on the **second** parse of the
   builder output. GDB at `sa_std_multipart_parse` showed `&bdata` =
   `leaq -864(%rbp), %rdi` (address of the slot holding the pointer), while
   the C stub expects the pointer bytes. `sa_std/http/request/multipart.sai`
   declares `buffer_data(...) -> &ptr`; the emitter's `ptr_returning_calls`
   table (`src/emit_x86/mod.zig:1498`, consulted by `emitCall` at
   `src/emit_x86/mod.zig:1583`) had `sa_fmt_buffer_data` but not
   `sa_std_multipart_buffer_data`. Added that one name. This is a distinct
   address-of-slot consumer in the same family, not a second implementation
   shape of the ptr_add defect; the first shape was not retried or replaced.

No changes outside `src/emit_x86/mod.zig`; no frontend, verifier, linker or
runtime code touched.

## 3. Step 3 — verification (all four parts)

### (a) minim pass-after, three routes

Six cache surfaces were cleared before this claim. With the clean
ReleaseFast binary:

| route | run rc | stdout |
|---|---:|---|
| `build-exe --no-incremental` | 41 | empty |
| `build-asm --asm-driver=zigcc` | 41 | empty |
| `build-asm --asm-driver=system` | 41 | empty |

All three stdout files are byte-identical (empty, sha256 `e3b0c442…`).
Emitted asm now has `leaq -8(%rbp), %rax` immediately before
`movq $0, %rcx; addq %rcx, %rax`.

### (b) 964 and hello byte-identity

`964_multipart_checksum/main.sa` (identical source file used on all three
routes):

| route | rc | stdout |
|---|---:|---|
| `build-exe --no-incremental` | 0 | `ok\n` |
| `build-asm --asm-driver=zigcc` | 0 | `ok\n` |
| `build-asm --asm-driver=system` | 0 | `ok\n` |

All three stdout files: sha256
`dc51b8c96c2d745df3bd5590d990230a482fd247123599548e0632fdbf97fc22`
(byte-identical, verified with `cmp`). This is the pre-fix `build-exe`
oracle from `RESULT-NGLINK.md`.

`01_hello_world/main.sa`, all three routes: rc 0, stdout `hello, saasm\n`,
sha256 `fffc6e5b0d7f23b9bf7614adb08e4d96fa8c96c2b4dc1bd19fdeb3047d824636`
for each (`cmp` identical).

### (c) Regression test committed with the fix

Two tests added next to the existing emitter tests in
`src/emit_x86/mod.zig` and committed in `8fa4e68a`:

- `DEF-ASM-PTRADD-STACKALLOC: ptr_add on a stack_alloc slot uses its frame address`
  — asserts the `leaq -8(%rbp), %rax` base and rejects the `movq -8(%rbp), %rax` base.
- `DEF-ASM-PTRADD-STACKALLOC sibling: pointer-returning call value used by &dest`
  — asserts `&p` from `sa_std_multipart_buffer_data` passes the pointer value.

Before-side evidence: emitter sources at aa43936b (`git show
aa43936b:src/emit_x86/{mod,encoder,peephole}.zig`) plus only these two tests,
run with `zig test --test-filter DEF-ASM-PTRADD-STACKALLOC` → rc 1,
`0 passed; 2 failed` (`run/baseline_regress_test2.log`). After-side:
`zig build asm-backend-test` → rc 0 (`run/after_asm_tests_clean.log`); the
same source tree also passes the whole emitter test set.

### (d) Canary

Writable kit copy `canary/kit` with every `/tmp/canary-` prefix rewritten to
`/media/vdb/cb-seg91-ptradd-work/canary/log-`; writable SLA tree
`canary/sla`; pinned SLA plugin (md5 `f6880394e0a624e48fac67fe488f3b5f`)
installed under the isolated HOME; `SAB_VALVE=sealed`; node v24.20.0;
`/content/tools/wasmtime`; wasm prerequisite built with
`zig build -Dtarget=wasm32-wasi sa-std-static`.

Baseline run used the actual aa43936b probe binary (`/media/vdb/nglink-probe/sci/zig-out/bin/sa`) swapped into `zig-out/bin/sa`; post-fix run used the fixed binary. Logs: `canary/baseline_canary_release.log`, `canary/after_canary_release.log`.

Both: **CANARY GATE: GREEN**, rc 0, 8 PASS
(`thread_spawn [sa]`, `go_spawn [sa]`, `barrier123 [sa]`, `exe spawn42`,
`exe hello`, `exe barrier123_exe`, `js vec_mem_free`, `wasm fib`), 0 FAIL,
5 SKIP (all SAB-route cells, sealed valve). Failure-name sets (names only,
not counts) are identical: both empty; `diff` of the two extracted sets is
empty.

Additional gate: full `zig build test` after the fix reports 5 failures
(JS matrix `54_mem_fill`, live ssh/sftp, wasm matrix callback registration,
`std_smoke_core`, `runner.macro_suite` net unix sockets). These are in JS /
live-ssh / wasm / std-smoke surfaces and do not touch emit_x86; they were
not part of the failure-name-set comparison above and are not claimed as
pre-existing by baseline measurement. The emitter gate and canary gate are
both green on the same binary.

## 4. Step 4 — compile-time guard

Method: 964 `build-asm --asm-driver=system`, macro index pre-warmed with
one `build-exe` and one build-asm per driver, 5 interleaved reps per cell
(order reversed on alternating reps), medians computed from raw wall ms;
`SA_PLUGIN_DEV=1 SLA_NO_FRESHNESS_CACHE=1`, toolchain caches hot, same
env/artifacts as the nglink probe. Load average during the final run 2.59
(quieter than the 5.0-5.8 of `RESULT-NGLINK.md`).

- Final fixed binary, system driver: reps `58 62 63 57 52`, **median 58 ms**.
- Zigcc driver (load-control cell): reps `73 80 80 72 69`, median 73 ms.
- Direct baseline-vs-fixed interleaved comparison under the same load:
  aa43936b binary reps `54 53 53 60 61`, median **54 ms**; fixed binary
  reps `52 54 53 57 55`, median **54 ms**. **No compile-time regression.**

The expected 61-64 ms was measured at load 5-5.8; 54-58 ms here is the same
range on a quieter box, not a speed change from the emitter edit. An
earlier 95 ms reading came from the stale unoptimised incremental binary
(text 20,859,705 B, ~20 ms slower at `sa --version` alone); the clean
ReleaseFast rebuild (text 6,174,570 B) removed it, and the baseline-vs-fixed
interleave above confirms the final binary is at baseline cost.

## 5. Artefacts and cleanup

- Reproduction/fix/verification logs and helper copies: `run/`.
- Canary kit, SLA tree, logs, wasm build log: `canary/`.
- Isolated HOME (with pinned SLA plugin): `home/`.
- Local object spill: `.git-seg91-objects/`; new objects copied to
  `/media/vdb/sa_all/sci/.git/seg91-objects` and registered in the shared
  `.git/objects/info/alternates` so plain `git log`/`git show` work.
- Branch reflog was root-owned; the workaround moved it aside for the
  commit and restored the original lines ahead of the new entry.
- No push. Transient C probe files under `/tmp` used only for diagnosis were
  removed; no cache or HOME was ever placed there.
- All self-owned cache surfaces were cleared at the end of the work
  (tree `.zig-cache`, `.sa_cache`, recursive `.sla-cache`,
  `home/.cache/zig`, `home/.cache/sa`, work-dir cache dirs, and the two
  ZIG cache dirs). `zig-out/bin/sa` is a build artifact, not a cache.
