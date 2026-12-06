# RESULT-SEG86 — DEF-ASM-REUSESLOTS-BACKEDGE

Tree `/media/vdb/cb-seg86-work` (sci worktree, no other tree touched). Branch
`cb-86-reuseslots-backedge`, base `sci main d4732814`. Code commit
`6deca956`; this RESULT is the tip commit of the same branch.

## 1. Mechanism (one paragraph)

`reuseSlots` (`src/emit_x86/mod.zig`) recovers stack slots from source-order
first/last *appearance* spans: a slot is donated to a later variable when
`owner.last < borrower.first`. That proxy is sound only for straight-line
code. In the pinned minim, `n = add 0, 100` is defined in `L_ENTRY` and its
last appearance is the read in `more = slt i, n` inside the loop header
`L_HEAD`; the body temporary `t = mul i, 3` (and `i_next`) first appear in
`L_BODY`, strictly after that last appearance. The emitter therefore gives
`t` and `i_next` the same `-8(%rbp)` slot as `n`. The `jmp L_HEAD` back-edge
re-executes the header, which now reloads `-8(%rbp)` holding `i_next` (1),
not 100; `slt i,n` is false at `i=1`, the loop exits after one iteration,
and the program prints 1. `--asm-opt=off` never reuses slots and computes
100. The first/last-appearance span is not a live interval in the presence
of a back-edge: a value read in the header stays live across every
iteration regardless of where its last textual mention sits.

## 2. Fix

- `collectBackEdges` (`src/emit_x86/mod.zig:749`) scans `func.body` for
  source-level labels and `jmp`/`br`/`br_null` targets; a target whose label
  is defined at an earlier body index is a back-edge `(src, dst)`. Intrinsic
  loops (`PTR_SCAN_U8` etc.) use synthetic emission-time labels and register
  state, so they are out of scope.
- A variable is marked `loop_live` when its appearance span overlaps any
  loop region `[dst, src]` (`first <= src && last >= dst`).
- The donor filter becomes `!s.loop_live && size match && last_idx <
  first_idx`: a slot owned by a loop-live value is never recycled. A
  loop-live value may still borrow a non-loop-live free slot, but that slot
  then becomes loop-live and is protected from later donation. `&`-pinned
  values remain pinned; `off` mode remains byte-identical.
- This is the conservative equivalent allowed by the task ("no reuse of a
  slot held by a back-edge-live value inside the loop"). A precise
  def/use-CFG liveness would recover more reuse; the emitter has no CFG,
  and correctness outranks that extra reuse.

## 3. Pinned minim — before / after

Fixture: `experiments/asm_exp/json_bench/minim/cvi_reuse_backedge.sa`
(byte-identical copy of `25027:/media/vdb/xiaomao-cvi/minim_reuse_backedge.sa`,
sha256 `e9c860dc…`). The write-up `VERIFY-CVI.md` in that directory is
root-owned mode 0640 and unreadable by `ctyun` (no passwordless sudo); the
mechanism above is taken from the pinned source, its three-tier `.s`
products, and SG's `ANALYSIS.md` §0.4/§5.

For each tier: `sa build-asm <minim> -o out --asm-opt=<tier>`, then
`as --64`, `ld -static` with the pinned `sa_std_runtime.s.<tier>`. The
baseline compiler's emitted `.s` files were byte-identical to the three
pinned products.

| tier | d4732814 (before) | fixed (after) |
| --- | --- | --- |
| off | 100 | 100 |
| roundtrip | **1** | **100** |
| basic | **1** | **100** |

Emitted `main_L_BODY` in baseline roundtrip stores `t` at `-8(%rbp)`; after
the fix it stores at `-48(%rbp)` while `n` stays at `-8(%rbp)` (frame
64 -> 80 bytes for the minim).

## 4. Regression test — fail before / pass after

Test: `mod.test.SEG86: slot reuse keeps a loop-invariant value across a
back-edge` in `src/emit_x86/mod.zig` (emitter corpus, check across `off`,
`roundtrip`, `basic`). It asserts the slot reloaded into `%rcx` at the loop
header differs from the slot written by `imulq` in the loop body.

- **Before** (base `d4732814` source + test hunk only):
  `zig build asm-backend-test` -> `39/40 tests passed (1 failed)`,
  `error: 'mod.test.SEG86: slot reuse keeps a loop-invariant value across a
  back-edge' failed` at `mod.zig:3337` (`expect(!eql(invariant,
  body_temp))`). Log: `artifacts/seg86/emitter_baseline.log`.
- **After** (fixed source): `zig build asm-backend-test` -> rc 0, all 40
  emitter tests pass. Log: `artifacts/seg86/emitter_fixed.log`.

## 5. Unit tests and canary

- `zig build test` on the fixed tree: `76/84` steps, `416/427` tests
  passed (4 skipped, 7 failed). The emitter corpus is a separate step
  (`asm-backend-test`), reported above; `zig build test` does not include
  it. Fixed log: `artifacts/seg86/unittests_fixed.log`.
- Canary: `SLA_TREE=artifacts/seg86/sla-tree SCI_TREE=/media/vdb/cb-seg86-work
  bash artifacts/seg86/canary-kit/run_canary.sh` -> rc 0, `CANARY GATE:
  GREEN`. Log: `artifacts/seg86/canary_fixed.log`. The kit is a writable copy
  of `/media/vdb/sa-build-threshold/canary-kit/run_canary.sh` with
  `/tmp/canary-` rewritten to `/tmp/seg86canary-` (root-owned stock log
  paths). Four-way verdict: **PASS 8** (`thread_spawn [sa]`,
  `go_spawn [sa]`, `barrier123 [sa]`, `exe spawn42`, `exe hello`,
  `exe barrier123_exe`, `js vec_mem_free`, `wasm fib`), **FAIL 0**,
  **SKIP 5** (all SAB-route cells; `SAB_VALVE=sealed`, correct skips),
  **GATE GREEN**.

## 6. Directed corpus — failure name sets

Corpus = full `zig build test` suite on this tree (the emitter corpus is
separately tracked in §4), baseline = `d4732814` source with only the
regression-test hunk added, fixed = the delivered source. Logs:
`artifacts/seg86/unittests_baseline.log`, `unittests_fixed.log`; sets in
`names_baseline.txt`, `names_fixed.txt`.

Both runs: 7 failing names. New in fixed (`comm -13`): **empty**. Removed
(`comm -23`): empty. The name sets are identical:

```
cli_smoke.demos.test.wasm32 ptr slot convention: MAP_FAILED sentinel checks fire (DEF-WASM32-PTR-REPR)
js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node
runner.macro_suite.test.native unit framework covers sa_std macro surface suites
sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip
sa_std_runtime.c_abi.test.sa_std dynamic loading helpers are usable from C
std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable
wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset
```

These are pre-existing environment/golden gaps (missing wasm archive in
that step, no sshd, fn-size, JS matrix), unchanged by this fix.

## 7. Performance guard

Four `experiments/asm_exp/json_bench/sa_dom/bench_dom_<name>.sa` drivers,
compiled with each tree's own `sa build-asm --asm-driver=system` (default
`roundtrip`) into `artifacts/seg86/bench/{baseline,fixed}/dom_asm_<name>.exe`.
Baseline compiler = `artifacts/seg86/prefix/bin/sa` built from untouched
`d4732814`; fixed compiler = `zig-out/bin/sa` from this tree. Same session,
interleaved A/B per rep (order alternates by rep), 5 reps per side, median
per cell, `iters=10`. Checksums matched baseline and fixed on every corpus.
Raw: `artifacts/seg86/bench/results/bench.json` and `results2/bench.json`.

| corpus | baseline MB/s | fixed MB/s | delta | pooled-10 fixed slower |
| --- | ---: | ---: | ---: | ---: |
| objarr_1m | 70.305 | 68.205 | -2.99% | +2.46% |
| objarr_10m | 69.139 | 67.972 | -1.69% | +1.17% |
| deep_1m | 37.131 | 37.415 | +0.76% | +2.68% |
| strings_1m | 343.764 | 362.777 | +5.53% | -2.20% (faster) |

A second independent 5-rep session flipped the sign of the objarr_10m and
deep_1m deltas, so those are within host noise; objarr_1m showed a
consistent ~2-3% cost. **Explanation:** the emitted instruction count is
identical on all four drivers (4248 each, baseline and fixed) and the
checksums are identical, so the fix adds no work. The only code change is
slot assignment: protecting loop-live slots prevents reuse among loop
temporaries, e.g. `sla__scan_string`'s frame grows 864 -> 1744 bytes and
the `.s` text grows ~0.8% (116,634 -> 117,572 bytes). The small throughput
cost on the objarr/deep shapes is consistent with that larger stack frame
and reduced store forwarding; it is the accepted price of eliminating a
silent wrong-code defect. Reuse outside loops and for non-loop-live values
is preserved.

## 8. Branch head

`cb-86-reuseslots-backedge` @ `6deca956` (defect fix + minim fixture),
followed by this RESULT commit at the tip. Working tree otherwise clean
except untracked `artifacts/seg86/` verification artifacts.
