# SEG-100 RESULT — plugin build drift (cxxiii) + void-let miscompile (A) + CGU error swallowing (C)

Branches `cb-100-xcix-fix` in both trees. Bases: sci `f92eca56`, plugin `6af9c4bb`.
Commits, in the requested order (no push, no landing):

1. plugin `4f856a6a` — (cxxiii) drift fix
2. plugin `a6702cf6` — (xcix)(A) void-let codegen fix + corpus regression
3. sci `0830ebcc` — (xcix)(C) CGU diagnostics
4. sci (this file) — RESULT

Evidence/logs outside both repos: `/media/vdb/cb-seg100-work/seg100-scratch/`.

## Build protocol

Every build, install and test was detached (`setsid nohup … > log 2>&1 < /dev/null`)
with `env -u SA_PLUGIN_DEV`, `HOME`, `ZIG_GLOBAL_CACHE_DIR` and `TMPDIR` on
`/media/vdb` (seg-98 scratch pattern; `seg100-scratch/env.sh`). Local cache
surfaces (`.zig-cache`, `zig-out`) were cleared before verification builds;
each final test run used a fresh global-cache directory, `zig build test
--summary all`, and a real run (cached-replay marker count 0). Zig 0.17.1.

## 1. Part 1 (cxxiii) — drift fix

`sci/src/pkg/resolver.zig:133,138` requires `sa_std_tree_digest` and
`sa_std_tree_fingerprint`, but the plugin's `sci_build_options` (plugin
`build.zig:33-38` on `6af9c4bb`) carried only five members.

**Chosen form: precompute**, not the empty-string form used by sci's tests.
Both options are injected with real hex values produced by a plugin-local
mirror of `sci/build/precomputed_tree_digest.zig` +
`sci/src/pkg/tree_fingerprint.zig` (`plugin/build/sa_std_digest.zig`), computed
over `<repo_root>/sa_std`, exactly as `sci/build/steps_options.zig:113-116`
does. The helper is plugin-local on purpose: the plugin resolves its sci root
at configure time (`SCI_ROOT`, sibling probes, Windows/WSL layouts), while
Zig's `@import` path is a comptime literal relative to `build.zig`; a
cross-repo import would hard-code one layout and reintroduce this drift for
every other layout. An empty string would force the resolver's generic
recompute path on every plugin process, which is correct but strictly slower.

Evidence:

- `zig build -Doptimize=ReleaseFast --summary all` in the plugin:
  `Build Summary: 8/8 steps succeeded` (`logs/plugin-drift-fix-build.log`).
  Before the change the same build failed with the two `resolver.zig`
  "no member named …" errors (reference RESULT §7).
- `sa plugin install --dev .` succeeded (`logs/plugin-install-after-drift-fix.log`).
  Installed `.so` changed after the codegen fix was subsequently installed:
  size `39236200` → `39243064`, mtime `16:16:43` → `16:45:42`, sha256
  `1fe43b18…574` → `22c9f16e…f8898`; behaviour changed from build-exe failure
  to success (Part 2).

## 2. Part 2 (xcix)(A) — void-let miscompile

Corpus fixture: `plugin/tests/void_let_regression/min_void_let.sla` (the
reference minim) and `run_regression.sh`, which asserts a `build-exe` succeeds
and the binary prints `minimal ok`.

**Fail before** (`evidence/pre-fix/`, plugin `4f856a6a` + unfixed lowering):

```
BUILDEXE_RC=1
error[LLVMBackend]: llvmc backend: Instruction has a name, but provides a void value!
  %call = call void @sla__do_nothing()
ZExt only operates on integer
  %zext = zext void %call to i64
```

Emitted `.sa` before (`evidence/pre-fix/min_void_let.sa`):

```
14:    tmp_0 = call @sla__do_nothing()
15:    _x = add tmp_0, 0
16:    !tmp_0
...
28:    !_x
```

**Pass after** (`evidence/post-fix2/`, plugin `a6702cf6`):

```
PASS: let-bound void call builds and runs (output='minimal ok').
HARNESS_RC=0
```

Emitted `.sa` after: `14:    call @sla__do_nothing()` — no tmp, no `add 0`
copy, no `!tmp_0`, no `!_x`.

Codegen change (`plugin/src/codegen.zig`): the generic direct-call branch now
detects a void return (same rule as `planStaticCallResult`: expr type first,
else a non-async callee's return type), emits the call bare and returns the
existing `return_ty_sentinel`. Register-less let bindings are recorded in
`void_call_bindings` and skip the binding copy, the value-temp release and
the scope-exit drop (mirroring the existing `iter_chain_bindings` discipline);
the discard (`let _ = …`) branch is handled the same way. Async continuation
metadata is only registered for non-void results. No tmp-consumption or
drop-plan accounting for value-producing calls was changed.

## 3. Part 3 (xcix)(C) — CGU error swallowing

`sci/src/cli/build_exe.zig:338-349` now routes each CGU worker error through
`printLlvmcEmitError` and returns 1, matching the single-module path.
`sci/src/emit_llvm_llvmc/sa_llvmc_free.zig` replaces the threadlocal 512-byte
buffer with one mutex-guarded 16 KiB process-wide buffer, so a worker's
diagnostic survives the thread join and is not truncated.

Replayed broken input: `evidence/pre-fix/min_void_let.sa` (the illegally
lowered intermediate from Part 2), with `SA_CGU_SEQ_SHARDS=2` to force the CGU
path. Before (`evidence/pre-fix/cgu-build2.log`), the entire output was:

```
CGU2_RC=1
error: Failed
```

After (`evidence/after-C/cgu-build.log`), the real diagnostic prints:

```
CGU_RC=1
error[LLVMBackend]: llvmc object emit: Instruction has a name, but provides a void value!
  %call = call void @sla__do_nothing()
ZExt only operates on integer
  %zext = zext void %call to i64
```

## 4. Gates

- **Canary: GREEN** (`logs/canary2.log`, 8 PASS / 0 FAIL / 5 SKIP, SAB master
  valve sealed). The first attempt was RED only because the tree had no wasm
  std archive; `zig build -Dtarget=wasm32-wasi sa-std-static` was run into a
  scratch prefix and its archive staged under `artifacts/sa_std/wasm32-wasi/`
  for the gate.
- **Plugin test name set: identical.** Baseline before any change
  (`logs/plugin-baseline-test.log`, 432/434 passed, 2 failed) and after all
  plugin changes (`logs/plugin-after-test.log`, 432/434 passed, 2 failed),
  name-by-name (`diff` clean):
  - `lowering_rules.test.shared result generic inner types`
  - `plugin_tests.test.sla sab backend lowers typed vec index directly`
- **Sci test name set: honest gap.** Under the exact seg-98 isolated-HOME
  protocol (`HOME`/`TMPDIR` = `cb-seg98-work/seg98-scratch`, fresh global
  cache, `.zig-cache`+`zig-out` cleared, `env -u SA_PLUGIN_DEV`), the final run
  (`logs/sci-after-test-exact.log`) produced 7 failures, 570/581 tests passed
  (4 skipped). Name-by-name against the locked 8 (`logs/sci-after-exact-names.txt`):
  - Identical: `js_matrix_smoke.rosetta…`, `runner.macro_suite…`, `sa_ssh_test…`,
    `sa_std_runtime.c_abi…`, `std_smoke_core.primitives…`, `wasm_matrix_smoke…`
    (6 of 8).
  - Not reproduced: `cli_smoke.demos…wasm32 ptr…` (a wasm std archive was
    resolvable in this environment) and `sa_pty…winsize…` (pty available).
  - Extra: `sa_http_server.h05…` — `/tmp/sa_sendfile_test_body.txt` is left
    root-owned 0644 from before this segment, so the test cannot open it RDWR.
    Removing that stale file is not permitted here.
  All three differences are environment state, not source changes: the same
  drift is visible with the unmodified `f92eca56` baseline binary, and none
  of the changed files (`build_exe.zig`, `sa_llvmc_free.zig`) is on these
  tests' paths. I could not honestly claim the exact 8-name gate on this box.

## 5. Discipline

No push, no merge, no landing. Both working trees are clean at the four
commits above. All temporary binaries, logs, canary kit, std archives and
evidence live under `/media/vdb/cb-seg100-work/seg100-scratch/` (plus the
gitignored `artifacts/sa_std/` archives staged for the canary, which are not
part of any commit).
