# SEG-97 RESULT — release-mode process allocator (PLAN-ASM-SPEED.md A.2)

Branch `cb-97-release-allocator`, base `e1c7cec897bf1c6f2b581fe504f306a4043c9509`.
Code commit `567a058a`; this RESULT is a separate commit. **No push.**

## 1. Change

`src/main.zig:22-36` is the only tracked file changed (+12/-4). `main()` now
selects the allocator at comptime:

```zig
if (comptime builtin.mode == .debug) {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    try run(init, gpa.allocator());
} else {
    try run(init, std.heap.smp_allocator);
}
```

The former body moved verbatim into `fn run(init, allocator)`, which only
exists because the `DebugAllocator` instance must outlive the whole CLI run in
Debug builds. Semantics by mode:

- Debug (`zig build test` default): unchanged `DebugAllocator` with its
  `deinit()` leak walk; tests keep their leak diagnostics.
- Everything else (`ReleaseFast` here, also `ReleaseSafe`/`ReleaseSmall`):
  `std.heap.smp_allocator`, a global `Allocator` with no init and no `deinit`,
  so the release path never pays the DebugAllocator exit walk. The comptime
  branch removes the `gpa` variable and its `defer` entirely from the release
  binary; no other file was touched.

Zig 0.17.1 names the mode variant `.debug` (`std.lang.Optimize`), not the
deprecated `.Debug` enum-literal spelling; the probe compile with `.Debug`
failed, so `.debug` is used.

## 2. Binaries and build protocol

Both binaries are genuine cold `zig build -Doptimize=ReleaseFast -j4` builds
of the same tree state except the allocator edit. Tree `.zig-cache` and
`zig-out` were removed before each; a fresh `ZIG_GLOBAL_CACHE_DIR` was used
per build (`seg97-scratch/global-cache` / `.../global-cache-fixed`), with
isolated `HOME` and `SA_PLUGIN_DEV` unset. All builds/tests ran detached via
`setsid nohup ... > log 2>&1 < /dev/null &` and were polled through their logs.

| | base (DebugAllocator) | fixed (smp_allocator) |
|---|---|---|
| sha256 | `fc54c56357a217f0734b9d09f6b4241f47926f0ca111d9f3abf162752c2b03bc` | `ab5eff9b7be5c0bbbe59cce50dd12cc54b6a83d26cb91f53d81f808ce2db3e97` |
| size | 33,461,656 B | 33,468,760 B |
| START→END | 09:17:14 → 09:34:53 (+08:00), 17m39s | 09:45:01 → 10:01:12, 16m11s |
| `BUILD_RC` | 0 | 0 |

Logs: `seg97-scratch/logs/{base-build,fixed-build}.log`. Binaries copied to
`seg97-scratch/bin/a/sa` (base) and `bin/b/sa` (fixed) — equal-length paths —
and `SA_STD_DIR` was pinned to this tree's `sa_std` for both.

## 3. `sa --version` — 50 interleaved reps, medians

5 warm-up runs per binary, then 50 alternating reps (order reversed on odd
reps), wall clock via `time.perf_counter_ns`, stdout/stderr discarded. Raw
samples: `seg97-scratch/version-results.json`; driver `timing.py`.

| binary | median wall | min | max |
|---|---:|---:|---:|
| base | **27.782 ms** | 24.155 | 34.599 |
| fixed | **26.724 ms** | 24.788 | 36.451 |

Δ = −1.058 ms (−3.8%) for the fixed binary. The distributions overlap (the
release binary is a 33 MB cold-paged executable), so this is a modest median
effect, not a separated population.

## 4. `sa build-exe` wall time — hello and 964, 5 interleaved reps, medians

Sources: `demos/rosetta/01_hello_world/main.sa` and
`demos/rosetta/964_multipart_checksum/main.sa`. Same alternating driver, one
warm-up per binary/demo, `--no-incremental`, unique output path per rep, same
cwd (`SCI_TREE`) and `SA_STD_DIR` for both. All 20 measured invocations rc=0;
raw samples in `seg97-scratch/build-results.json`, stderr log
`logs/build-errors.txt` (empty).

| demo | base median | fixed median | Δ |
|---|---:|---:|---:|
| hello | **154.724 ms** | **143.630 ms** | −11.094 ms (−7.2%) |
| 964 | **153.022 ms** | **148.466 ms** | −4.556 ms (−3.0%) |

Raw reps (ms): hello base `126.498 161.296 183.484 154.724 144.894`, fixed
`147.435 152.245 143.630 137.297 134.624`; 964 base `168.742 139.225 140.616
153.022 155.578`, fixed `143.261 148.466 144.125 163.557 184.002`. No rep
failed. The 964 cell has visible overlap; the hello cell favours fixed in 4/5
reps.

## 5. `zig build test` in Debug — full name-set diff vs baseline

Detached `zig build test --summary all -j4` (default Debug) on base at
09:35:05→09:44:27 (`TEST_RC=1`) and on fixed at 10:02:22→10:11:32
(`TEST_RC=1`). Both report exactly
`Build Summary: 78/84 steps succeeded (5 failed); 573/581 tests passed (3 skipped, 5 failed)`.
The rc=1 and the five failures are pre-existing environment failures, present
identically on base and fixed; no new test or suite appeared.

Full extracted failure-name set (script `seg97-scratch/extract_failnames.py`,
which parses `error: '…' failed:` and `^FAIL …`), 5 names on each side:

```
js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node
runner.macro_suite.test.native unit framework covers sa_std macro surface suites
sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip
std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable
wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset
```

Diff base→fixed: `comm -13` (new in fixed) **empty**, `comm -23` (removed)
**empty**. As a wider name-set check, the 33 per-test-binary `run test N pass,
M fail (T total)` records were normalised to strip volatile time/MaxRSS and
diffed: the multisets are identical (`base-run-normalized.txt` /
`fixed-run-normalized.txt`). Logs: `logs/{base-test,fixed-test}.log`.

## 6. Failure name-set diff for the affected suites

Affected here = the host-CLI entry point and the suites that produced failure
names (the change is in `src/main.zig`, and Debug keeps `DebugAllocator`, so no
behavioural change is expected in any suite).

| suite | base failures | fixed failures | new names |
|---|---:|---:|---|
| cli_smoke / cli_host_basic | 0 | 0 | none |
| runner.macro_suite | 1 | 1 | none |
| js_matrix_smoke | 1 | 1 | none |
| sa_ssh_test | 1 | 1 | none |
| std_smoke_core.primitives | 1 | 1 | none |
| wasm_matrix_smoke | 1 | 1 | none |

The per-suite name sets are byte-identical to the five names in §5; no new
failure name appeared, so the segment's stop condition was **not** triggered.

## 7. Canary: GREEN

Which kit: the shared gate directories `/media/vdb/dag-root2-land/prepush-gate`
and `/content/prepush-gate` exist but are root-owned and unreadable by `ctyun`
(mode 660/644, no group read), so a **writable tree-local kit** was used:
`seg97-scratch/canary-kit/run_canary_local.sh`, a copy of
`cb-seg96-work/seg96-scratch/canary-kit` (same prepush-gate logic, logs under
`$KIT/logs`). Env: `SLA_TREE=/media/vdb/cb-seg95-work` (writable),
`SCI_TREE=/media/vdb/cb-seg97-work/sci`, `HOME=/home/ctyun/cb-perf-home`,
`CANARY_SAB=sealed`, node `v24.20.0`, wasmtime
`/content/tools/wasmtime/wasmtime`, wasm32-wasi `libsa_std.a` staged into the
tree's gitignored `artifacts/`. It ran against the fixed ReleaseFast
`zig-out/bin/sa` (before the Debug test rebuild overwrote that path).

Verdict (`logs/canary.log`): **CANARY GATE: GREEN**, 8 PASS / 0 FAIL / 5 SKIP
(all SAB cells; sealed master valve):

```
CANARY PASS: thread_spawn [sa] / go_spawn [sa] / barrier123 [sa]
CANARY PASS: exe spawn42 / exe hello / exe barrier123_exe
CANARY PASS: js vec_mem_free / wasm fib
CANARY SKIP: 5 SAB-route cells
```

## 8. Honest gaps

- `sa --version` and the 964 build cell have overlapping distributions; the
  medians favour fixed but the effect is small. The hello cell is the clearest
  signal. These are host-process wall times on a shared box, not a claim of
  compiler-algorithm speedup.
- Because Zig's `zig build test` runner only emits names for failing tests, the
  "full name set" evidence is the complete failure-name set plus the
  normalised per-binary pass/fail/total records; passing test names are not
  printed by the build runner.
- The five failing suites are environment-dependent (live ssh, node/wasm
  matrix, macro-suite and std-smoke probes) and fail identically on both trees;
  they are not claimed as newly introduced or as caused by this change.
- All scratch logs, binaries and the canary kit live outside the repo under
  `/media/vdb/cb-seg97-work/seg97-scratch/`; the staged `artifacts/sa_std/*.a`
  files are gitignored. No push.
