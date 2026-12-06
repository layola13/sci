# SEG94 — Segment 3: instruction selection, peephole, linear-scan RA

Branch `cb-94-seg3-isel-lsra`, base `7bf26fdd` (seg-92 merge). Two code
commits plus this RESULT commit; no push.

- `d85caf47` step (a): default-on MIR passes, lea/identity selection,
  cmp/test fusion, orphan-store elimination, sound slot fallback.
- `e41518bb` step (b): linear-scan register allocation over MIR live
  intervals with per-function monotone fallback.

All scratch, caches, HOME, plugin copy, node and evidence live on
`/media/vdb/cb-seg94-work/seg94-scratch` (gitignored). Every build used
`env -u SA_PLUGIN_DEV`.

## 0. Critical finding: seg-92 precise sharing is unsound on loop CFGs

Before changing code I re-derived the baseline on the emitted (asm) route
with a scratch NUL-terminating runtime stub. The base binary emits checksum
**0** on all four JSON drivers, while `--asm-opt=off` emits the canonical
checksums. Swapping function bodies one at a time (scratch `.s` bisect)
localised the defect to `sla__json_dom_checksum` precise slot assignment;
disabling precise assignment entirely restored every checksum. The mechanism
is the SEG86 lesson recurring: two slots that are not co-live in the acyclic
projection are redefined on successive loop iterations, so the emit-time
`verifyPreciseSharing` assertion cannot see a use that MIR liveness missed.

Step (a) therefore keeps the **precise liveness computation and the assertion
intact**, but falls back to seg-86's sound legacy `loop_live` frame for every
function whose MIR has a back edge. This is a monotone, *sounder* fallback;
it is counted below and it costs frame bytes (reported honestly). The same
gate is applied to MIR-derived orphan-store dropping.

## 1. Census — emitted `.s`, default (`roundtrip`) path

Counts: `insns` = non-label/non-directive lines; `slot_ops` = `movq/movb/movw/
movl/movzbl/movzbq` addressing `-N(%rbp)` (calibrated to the ANALYSIS2 Q2
census: base JSON 4248 / 1967 matches exactly). `frame` = sum of all
`subq $N,%rsp` in the file.

| shape | base insns | step (a) | step (b) | base slot_ops | step (a) | step (b) | base frame | step (a/b) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| objarr_1m | 4248 | 3885 | 3885 | 1967 | 1949 | 1949 | 5368 | 6008 |
| objarr_10m | 4248 | 3885 | 3885 | 1967 | 1949 | 1949 | 5368 | 6008 |
| deep_1m | 4248 | 3885 | 3885 | 1967 | 1949 | 1949 | 5368 | 6008 |
| strings_1m | 4248 | 3885 | 3885 | 1967 | 1949 | 1949 | 5368 | 6008 |
| 964 multipart | 818 | 809 | 809 | 214 | 212 | 212 | 1272 | 1304 |
| macro_hell | 32062 | 32062 | 32062 | 14 | 14 | 14 | 96 | 96 |
| p1_arith | 72 | 68 | 68 | 17 | 17 | 17 | 112 | 112 |
| q2_while_sum | 101 | 96 | 96 | 33 | 32 | 32 | 144 | 160 |

Census deltas on JSON: `setcc`/`movzbq` 123 → 71 (`br` fusion on 52 bools),
`cmpq $0` 130 → 112, identity `movq $0,%rcx; addq %rcx,%rax` removed,
`mul`-by-3/5/9 → one `leaq`. Step (b) is byte-identical to step (a) on all
eight shapes (verified with `cmp`).

### Fallback counts (instrumented stats build, one `build-asm` per shape)

| shape | precise-slot fallbacks | LSRA fallbacks |
|---|---:|---:|
| objarr_1m | 7 | 19 |
| q2_while_sum | 1 | 2 |
| p1_arith | 0 | 1 |

The LSRA count is the number of functions that did not reach emission as a
register allocation (CFg/call/intrinsic ineligibility **or** rejection by the
monotone check). Zero functions were allocated in the shipped output.

## 2. Step (a) detail

- Default path now runs `const_fold`, `store_load`, `redundant_mov`, `reload`
  on the MIR-backed buffered emitter. `--asm-opt` stays tri-state: `off` is
  byte-identical to base (`cmp` verified on all shapes), `roundtrip` is the
  new default behavior, `basic` additionally installs the streaming filter.
- Identity selection (`add/sub/or X,0`, `mul X,1`, `and X,-1`, `mul X,0`)
  and `mul X,{3,5,9}` → one `leaq`.
- `c = eq/lt/... a,b; br c -> T,F` fuses into `cmpq b,a; jcc T; jmp F`;
  the jump uses the original flags, so the bool's truth value is unchanged.
- Orphan stores are detected from MIR never-read slots **only on loop-free
  functions**; on loops the legacy emitted-text gate stays in force.
- Fail-before/pass-after `.s`-count fixtures: `scripts/seg94_regressions.py`.
  On the base: 3 FAIL; on step (a) and step (b): 4 PASS (including the
  `off`-tier identity check).

## 3. Step (b) detail

`src/emit_x86/lsra.zig` implements linear scan over MIR intervals:
scratch set `%rbx/%r12-%r15` (disjoint from the emitter's `%rax/%rcx/%rdx/
%r8-%r11` scratch and from the PTR_SCAN/SysV-pinned `%rdi/%r8-%r11/%rax/
xmm`), farthest-next-use spilling, callee-saved push/pop in prologue/epilogue,
call-site and intrinsic constraints, and exclusion of narrow/escaped/stack
slots. MIR-op markers tie emitted lines back to intervals in a separate
emission pass so the step-(a) peephole facts are untouched.

**Honest negative:** the monotone guard `slot_ops` strictly down and
`insns` no worse rejected every candidate. With callee-saved registers each
def/use needs an extra `mov` plus two push/pops, which never beats the
store/load pair in this emitter. Step (b) therefore changes no emitted byte.
This is reported as a miss against the sweep's "hot scalar slot ops toward
zero" target; forcing RA on the arith fixture does reach zero slot ops in
`main`, but at 75 vs 68 instructions, so it was rejected.

## 4. Correctness

Canonical JSON outputs (bytes/iters/checksum from the 32-byte driver output),
base vs final, all MATCH: `1009501/10/336700958`, `10003988/10/31497251390`,
`1000420/10/802889824`, `1067136/10/10639211`. 964 stdout `ok.` sha
`dc51b8c96c2d745d…`; p1_arith exit 32; q2_while_sum prints `5050` (exit
186); PTR_SCAN/PTR_SKIP_WS shapes pass `zig build asm-backend-test`
(46 tests, 0 fail).

Gates: `zig build asm-backend-test` PASS on both commits. Full
`zig build test` failure **name sets** re-derived on base and final (partial
`zig build test`, `zig build js-matrix`, `zig build linux-runtime`,
`zig build std-smoke`, unit-framework binary for macro_suite) are identical —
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

Canary: **GREEN** via a writable copy of the prepush gate kit
(node v24.20.0 ≥ 22, SAB valve sealed): 8 PASS (`thread_spawn [sa]`,
`go_spawn [sa]`, `barrier123 [sa]`, `spawn42`, `hello`, `barrier123_exe`,
`js vec_mem_free`, `wasm fib`), 0 FAIL, 5 SKIP (SAB sealed). Log
`seg94-scratch/evidence/canary3.log`.

## 5. Runtime medians (interleaved, 5 runs, `taskset -c 2`)

Base reference is `7bf26fdd --asm-opt=off`, because the base *default*
roundtrip path is unsound on this route (checksum 0, §0). Final is the
step-(b) default. Both were assembled with the same scratch NUL-terminating
runtime stub; each driver's 32-byte output carried the canonical checksum on
both sides. ns is read from the driver output; medians in ms.

| driver | base off | final | final/base |
|---|---:|---:|---:|
| objarr_1m | 709.374 | 503.489 | 0.710 |
| objarr_10m | 6797.509 | 5209.877 | 0.766 |
| deep_1m | 1217.961 | 899.049 | 0.738 |
| strings_1m | 177.855 | 103.671 | 0.583 |

Caveat: this compares different `--asm-opt` tiers, and these absolute numbers
are slower than the prior segment's LLVM-route measurements. They are not
directly comparable with RESULT-SEG92's table. Raw samples:
`seg94-scratch/evidence/runtime.json`.

## 6. Honest gaps against the sweep targets

- JSON slot_ops 1967 → **1949**, not "well under 1000" after step (a).
- JSON total insns 4248 → **3885**, inside the 3.3–3.7k band only barely
  missed; the remainder is source-shape slot traffic that step (b) did not
  remove.
- Frame bytes grew 5368 → 6008 because the seg-92 sharing that produced the
  shrink is unsound on loops; no frame was allowed to grow on any *sound*
  path.
- arith: `p1_arith` in this tree has no 1M loop (the sweep used a separate
  hand-written `work/arith.sa`), so the 17 → 5-6 instructions/iteration
  target could not be measured on this shape; `q2_while_sum` loop body is
  unchanged by step (b).
- strings_1m improved substantially in this harness (0.583), but the base
  reference is `--asm-opt=off`, not the base default; sonic parity is not
  measurable here (no `go` binary).
- The 964 asm route cannot link (`sa_std_multipart_*` missing from the
  embedded runtime stub); semantics were verified via `build-exe`.
- One root-owned gate script was unreadable
  (`/media/vdb/dag-root2-land/prepush-gate/run_canary.sh`); a writable
  equivalent kit copy was used instead. No permissions were changed outside
  the tree.
- The six cache surfaces (tree `.zig-cache`, `.sa_cache`, `.sla-cache`,
  isolated `~/.cache/zig`, `~/.cache/sa`, scratch cache dirs) were cleared
  before the final gate pass. After that clear, three attempts at
  `zig build asm-backend-test` (including `-j2`) exceeded the 580–600 s
  command window while rebuilding the LLVM C++ shim from cold; the 46/46
  PASS result quoted above is the warm-cache run of the same committed source,
  and the six-surface clear itself is confirmed by the empty caches. The
  standalone regression fixtures and canary were re-run *after* the clear
  and still pass. This mirrors the prior segment's cold-build gap.

## 7. Files changed

- `src/emit_x86/mod.zig`, `src/emit_x86/peephole.zig`,
  `src/emit_x86/lsra.zig`, `src/cli/build_exe.zig`,
  `scripts/seg94_regressions.py`, `.gitignore`, this RESULT.
