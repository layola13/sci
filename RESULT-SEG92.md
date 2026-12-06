# SEG92 / Segment 91 — machine IR + precise liveness in the x86 emitter

Branch: `cb-91-mir-liveness` (no push). Base: `aa43936b88ec557def9f96cfdea0054a12a47963` (seg-89 landed).
Source head before this RESULT: `d2a7d673` (step 2), on top of `a65c67f5` (step 1).
All evidence files are under `seg91-scratch/evidence/` (gitignored scratch, on `/media/vdb`).

## 0. What was built

- `src/emit_x86/mir.zig`: per-function machine IR lowered from the active SA-IR
  body lines. Ops carry virtual-slot defs/uses, a CFG (labels, `br`, `jmp`),
  pinned/escape flags, size classes and intrinsic ops. Iterative backward
  liveness fixpoint with op-level transfer, **back-edge aware by construction**
  (succ edges with `dst < block`), plus per-op live sets used for exact
  disjoint-live-set slot sharing. `ignore_back_edges` is a test-only unsound
  knob.
- `src/emit_x86/mod.zig`: step 1 builds the MIR under the untouched emitter and
  keeps the legacy `reuseSlots` in charge of assignment. Step 2 adds
  `reuseSlotsPrecise` (linear scan over MIR live sets), a `verifyPreciseSharing`
  emit-time assertion that rejects any shared offset with overlapping live
  sets, and a monotone fallback to the legacy frame when precise sharing would
  grow it (`sla__parse_value`, per SG ANALYSIS2 Q1).
- `collectBackEdges`/`loop_live` from seg-86 are **extended, not replaced**:
  precise intervals carry `live_at_backedge`, and a back-edge-live slot is
  never a donor.

### Regression corpus / unsound-variant proof

`mir.zig` unit tests build the seg-86 minim shape (`experiments/asm_exp/json_bench/minim/cvi_reuse_backedge.sa`, inlined as a fixture):
- sound MIR: one back edge, `n` is live-out of the back-edge source, and
  `mayShare(n, t) == false`;
- deliberately unsound `ignore_back_edges=true` variant: back edges == 0,
  `mayShare(n, t) == true`, and `live_at_backedge(n) == false` — the test
  *requires* the unsound variant to disagree with the sound one.
`zig build asm-backend-test` passes (42 tests) on both commits; the end-to-end
minim prints `100` (base and final), i.e. no cross-back-edge clobber.

## 1. Step 1 — identity gate (commit `a65c67f5`)

Byte-identity, base `aa43936b` vs step-1 commit, `sa build-asm` default
(`roundtrip`), all 7 acceptance shapes:

| shape | base sha256 | step-1 sha256 | verdict |
|---|---|---|---|
| 964_multipart_checksum | `39d868413285a6c7…8641c122` | same | IDENTICAL |
| macro_hell | `1b009f3d89d0f9f5…5136c4` | same | IDENTICAL |
| arith (p1_arith) | `813befd47f3dc9390…eaeac13` | same | IDENTICAL |
| objarr_1m | `23c66c404e738f979…dcf430a9` | same | IDENTICAL |
| objarr_10m | `fabb8bb2d5256d01f…beb178db67d83fec6e79b7` | same | IDENTICAL |
| deep_1m | `bba91babdfe672cad…ab3abd759d06099a68e5` | same | IDENTICAL |
| strings_1m | `fdfc1b3ebb15d7c83…a2c81b9282e453d6f2` | same | IDENTICAL |

Raw full hashes and per-shape `.s`: `seg91-scratch/evidence/{base,step1}/`.
Program outputs: 964 stdout `ok.` sha `dc51b8c9…`; arith exit 32, empty stdout;
canonical JSON 32-byte outputs (bytes/iters/checksum, ns field excluded):
`1009501/10/336700958`, `10003988/10/31497251390`, `1000420/10/802889824`,
`1067136/10/10639211` — all identical base vs step 1.

Compile-time step 1 (interleaved, 5 reps, cold+warm, macro index prewarmed;
`timing-step1b*.json`): wall medians differed by −13%…+6% across shapes, i.e.
noise on this box; no systematic regression from building MIR under the emitter.

**Gate result: PASS** — byte-identical on all shapes, so step 2 was allowed to proceed.

## 2. Step 2 — frame shrink (commit `d2a7d673`)

### 2.1 What changed in `.s`

Normalising only `subq $N,%rsp` and `-N(%rbp)` operands, the emitted
instruction stream is **identical** to base on all 7 shapes
(`normalized_same=True`). Therefore no instruction selection, no program
semantics, no peephole change: only frame size and slot allocation differ.

Per-function frames (`subq` sites read from the `.s`):

| function | base | final |
|---|---:|---:|
| sla__parse_value | 1744 | 1744 (monotone fallback) |
| sla__scan_string | 1264 | 896 |
| sla__scan_number | 1136 | 1008 |
| sla__json_dom_checksum | 416 | 400 |
| sla__dom_sum | 256 | 192 |
| sla__read_hex4 | 240 | 176 |
| 964 `fnv_update` | 128 | 96 |
| macro_hell, arith | unchanged | unchanged |

All `sla__*` frames (one shared body in all four drivers): **6008 → 5368 bytes**
across all emitted functions, −640 B (−10.7%). Final `.s` sha256 (full):
964 `8c40385ac5bf…`, macro_hell `1b009f3d89d0…` (= base), arith
`813befd47f3dc…` (= base), objarr_1m `ca26a281a92b…`, objarr_10m
`b40cd9a5518d…`, deep_1m `dce0abaf147e…`, strings_1m `2489e4abe50b…`.

**Honest negative:** the sweep's 5952 → ~4500-4800 target was **not** reached.
The gap is concentrated in `sla__parse_value` (1744), where precise liveness
marks more temps simultaneously live than source-order spans (the Q1 finding),
so the monotone fallback keeps the base frame. `sla__scan_string` reached the
Q1 prototype's 896 B. No frame was allowed to grow on any shape.

### 2.2 Correctness

Program outputs after step 2 (all shapes, base vs final) — MATCH:
964 `dc51b8c9…`; arith exit 32/empty; JSON canonical
`1009501/10/336700958`, `10003988/10/31497251390`, `1000420/10/802889824`,
`1067136/10/10639211`. Minim back-edge fixture prints `100`.

**Failure name sets** (base vs final, sorted names, not counts) — identical,
7 names:

```
cli_smoke.demos.test.wasm32 ptr slot convention: MAP_FAILED sentinel checks fire (DEF-WASM32-PTR-REPR)
js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node
runner.macro_suite.test.native unit framework covers sa_std macro surface suites
sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip
sa_std_runtime.c_abi.test.sa_std dynamic loading helpers are usable from C
std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable
wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset
```

`zig build asm-backend-test` and `bc2sa-smoke` pass (rc 0) on both. The full
`zig build test` name-set run on this box needed three passes: a partial
`zig build test` (4 names), `zig build js-matrix` (1), `zig build linux-runtime`
(2), and the unit-framework test binary run directly for the macro-suite name
(632 files, 188 s once host load dropped). No new name appeared anywhere.

**Canary: GREEN.** Writable kit copy `seg91-scratch/canary-kit`, `/tmp/canary-`
prefixes rewritten to `/media/vdb/.../seg91-scratch/canary-run/canary-`,
writable SLA tree copy, node **v22.23.5** on PATH from `seg91-scratch/node22`.
8 PASS (`thread_spawn [sa]`, `go_spawn [sa]`, `barrier123 [sa]`, exe
`spawn42`, `hello`, `barrier123_exe`, `js vec_mem_free`, `wasm fib`), 0 FAIL,
5 SKIP (SAB valve sealed). The spawn/go_spawn/barrier cells actually ran and
passed. Log: `seg91-scratch/evidence/final/canary2.log`.

### 2.3 Timings

Compile: interleaved base-vs-final, 5 reps/cell, cold and warm, macro index
prewarmed with a full build-exe of every shape before timing (`timing.py`,
`seg91-scratch/evidence/timing-final2*.json`). Wall medians (ms, base→final):

| shape | cold | warm |
|---|---:|---:|
| 964 | 607 → 485 | 498 → 497 |
| macro_hell | 7690 → 7689 | 4202 → 4041 |
| arith | 420 → 431 | 409 → 392 |
| objarr_1m | 887 → 822 | 579 → 622 |
| objarr_10m | 887 → 902 | 602 → 594 |
| deep_1m | 817 → 901 | 535 → 606 |
| strings_1m | 989 → 795 | 608 → 607 |

This box was heavily loaded during the run (load average 12-18); a separate
step-1 run (`timing-step1b*.json`) was quieter and showed no regression.
The emit-phase medians are within ±10 ms and the wall spread across reps is
much larger than the base/final delta (one warm rep even hit a 21 s `zig cc`
link outlier). Conclusion: **no compile-time regression beyond noise**, no
shape shows a repeatable slowdown attributable to MIR construction or precise
assignment.

Runtime of emitted code, four JSON drivers, base exe vs final exe,
interleaved 9 reps, `taskset -c 2` to suppress scheduler noise (ns field from
the driver output):

| driver | base ms | final ms | final/base |
|---|---:|---:|---:|
| objarr_1m | 390.64 | 310.27 | 0.794 |
| objarr_10m | 2992.56 | 2908.11 | 0.972 |
| deep_1m | 586.45 | 590.24 | 1.007 |
| strings_1m | 101.36 | 97.55 | 0.962 |

Across unpinned and pinned runs the ratios spanned 0.79-1.08; the spread is
host noise, not a systematic regression. No driver regressed repeatably.

## 3. Cache keys and surfaces

Six surfaces cleared before pass-after claims: tree `.zig-cache`, tree
`.sa_cache`, tree `.sla-cache` (recursive), isolated `~/.cache/zig`, isolated
`~/.cache/sa`, and work-dir cache dirs (`seg91-scratch/cache/{zig,zig-local,sa}`).
All pinned to `/media/vdb/cb-seg91-work/seg91-scratch` via `HOME`,
`XDG_CACHE_HOME`, `ZIG_GLOBAL_CACHE_DIR`, `SA_TREE_DIGEST_CACHE_DIR`,
`SA_STD_FLATTEN_CACHE_DIR`, `SA_FRONTEND_CACHE_DIR`. All builds used
`env -u SA_PLUGIN_DEV`. Macro index was prewarmed because its key is the std
path; tree-digest/std-flatten caches are std-path keyed and were cleared per
cold rep; verdict cache is source-hash keyed and `.sa_cache` was cleared per
rep so flatten/verify actually ran.

Honest gap: after the final six-surface clear, a *from-scratch* full `zig build`
(LLVM/C++ units with cold Zig caches) exceeded the 600 s per-command tool
window; the clear was performed and `zig build asm-backend-test` passed after
it, but the final binary used for the evidence is the warm-cache build of the
same source. No plugin was reinstalled; the `sla` plugin installed in the host
HOME was copied into the scratch HOME for the canary (displayed by
`sa plugin list`), so no plugin/host re-confirmation was needed. Node v22 was
not present on the box, so v22.23.5 was installed with nvm and copied into
scratch; the canary used the scratch copy.

## 4. Design forks and rejected candidates (recorded, not oscillated)

- **MIR shape**: op list + explicit def/use + CFG + per-op live sets + interval
  summary. Kept across both commits.
- **Slot-sharing granularity**: (a) min/max live interval donation — sound,
  JSON frames 5592; (b) exact per-op disjoint-live-set donation — sound,
  verified by the emit-time assertion, JSON frames 5368. Measured both in
  separate builds and adopted (b). `parse_value` is unchanged in both because
  of the monotone fallback.
- **Never-read slot consolidation to one shared offset**: rejected. The
  emitter still emits the store for such a slot, so sharing its offset with a
  live slot clobbers the live value; the verifier caught
  `main:fst vs hslot`. Reverted; dead slots keep their own offset.
- **Provably dead store elimination**: not implemented. Existing
  `dropDeadStores` is unchanged; slot-op counts are unchanged. This sub-item
  is an honest negative — the frame shrink and slot allocation are the only
  emitted changes. The sweep's instruction-count work remains seg-3 scope.
- **Speed/noise**: no sub-item was blocked by an unmeasurable design fork;
  the two measured liveness variants were settled by frame evidence.

## 5. Root-disk / scratch compliance

All worktrees, Zig caches, HOME, plugin copy, node v22 copy, SLA tree copy and
evidence under `/media/vdb/cb-seg91-work` (scratch dir gitignored). Nothing
persistent in `/tmp`; the only `/tmp` file created was a transient reflog line
for the commit workaround, deleted in the same command.
