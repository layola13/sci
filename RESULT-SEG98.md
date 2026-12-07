# SEG-98 RESULT — baseline lock + K1–K13 regression fixtures

Branch `cb-98-k-fixtures`, base `628f87be` (`SEG-97 RESULT`), tree hash
`f765a56fa79d0d645381361024143b1d45bea8b0` — byte-identical to
`/media/vdb/sa_all/sci` at `628f87be`. Local clone only (origin is the local
`cb-seg97-work/sci`; no network). Code commit `b63d89a3` (fixtures only); this
RESULT is the second and final commit. **No push. No source fixes.** All tree
changes are under `tests/k_fixtures/` plus this file.

## Build protocol

All builds and test runs were detached (`setsid nohup … > log 2>&1 < /dev/null &`)
and polled through their logs. Every invocation used
`env -u SA_PLUGIN_DEV`, `HOME=/media/vdb/cb-seg98-work/seg98-scratch/home`,
`ZIG_GLOBAL_CACHE_DIR=/media/vdb/cb-seg98-work/seg98-scratch/global-cache`,
`TMPDIR=/media/vdb/cb-seg98-work/seg98-scratch/tmp`. Nothing was cached on the
root disk. Zig 0.17.1. Evidence/logs: `/media/vdb/cb-seg98-work/seg98-scratch/`.

## 1. STEP 1 — locked baseline (pristine tree, before fixtures)

`.zig-cache` and `zig-out` were removed first. Exact command:

```
cd /media/vdb/cb-seg98-work/sci
env -u SA_PLUGIN_DEV HOME=/media/vdb/cb-seg98-work/seg98-scratch/home \
  ZIG_GLOBAL_CACHE_DIR=/media/vdb/cb-seg98-work/seg98-scratch/global-cache \
  TMPDIR=/media/vdb/cb-seg98-work/seg98-scratch/tmp \
  zig build test --summary all
```

Log: `seg98-scratch/logs/baseline-test.log` (2109 lines). Fresh global cache
and cleared local cache; `grep -ciE '\(cached\)|cached result|cache hit'` on
the log is **0**, so the run is a real run, not a cached replay. Summary:

```
Build Summary: 76/84 steps succeeded (7 failed); 569/581 tests passed (4 skipped, 8 failed)
```

**Locked baseline failure name set (exact, 8 names, from
`error: '…' failed:` records):**

```
cli_smoke.demos.test.wasm32 ptr slot convention: MAP_FAILED sentinel checks fire (DEF-WASM32-PTR-REPR)
js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node
runner.macro_suite.test.native unit framework covers sa_std macro surface suites
sa_pty.test.pty: winsize applies at spawn and on resize; stty reports it
sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip
sa_std_runtime.c_abi.test.sa_std dynamic loading helpers are usable from C
std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable
wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset
```

This differs from SEG-97's five-name set because this segment used an isolated
HOME/TMPDIR on `/media/vdb` (three extra environment-dependent suites: pty,
C ABI, wasm32 ptr). No fixture was present when this run started.

## 2. STEP 2 — per-K fixture verdicts

All `.sa` fixtures use the repo's flattened corpus style; every row's exact
commands are reproduced by `python3 tests/k_fixtures/run_fixtures.py <out-dir>`
(with `SA=zig-out/bin/sa`, `SA_STD_DIR=<tree>/sa_std`). `asm` = `build-asm
--asm-driver=zigcc`, `llvm` = `build-exe --no-incremental`, both on the same
source. Full raw results: `seg98-scratch/final/fixture-report.json`; extracted
evidence: `seg98-scratch/logs/evidence.txt`.

| K | fixture path | exact command (key steps) | actual | expected | verdict |
|---|---|---|---|---|---|
| K1 | `tests/k_fixtures/k1_undef_expand.sa`, `k1_bad_line.sa`, `k1_target_jobs.sa` | `SA build-asm <f> -o out.s`; `SA build-exe --no-incremental <f> -o out.exe`; `SA --json build-asm <f> -o out.s`; `SA --json build-exe …`; `SA build-asm [--target x86_64-unknown-linux-gnu --jobs 1] k1_target_jobs.sa -o out.s` | unknown `EXPAND`: build-asm rc=0 and runs rc=0, build-exe rc=1 `UndefinedMacro`; `--json build-asm` stderr is plain text (`… UnsupportedLine`) while `--json build-exe` emits a JSON diagnostic; target/jobs rc=0 and `.s` byte-identical to plain | verifier/JSON/options honoured on the asm route as on build-exe | **REPRODUCED** |
| K2 | `tests/k_fixtures/k2_unknown_slot.sa`, `k2_unknown_field.sa` | `SA build-asm k2_unknown_slot.sa -o out.s` | emitted `movq 0(%rbp), %rax`; asm-run rc=0 (build-exe rejects the unknown name) | no slot-0 fallback; unknown name rejected or assigned a real slot | **REPRODUCED** |
| K3a | `tests/k_fixtures/k3a_bool_liveout.sa` | `SA build-asm … -o out.s`; `SA build-asm --asm-driver=zigcc … -o out.exe`; `SA build-exe --no-incremental … -o ref.exe` | fused `cmpq %rcx,%rax; jl L_T` with no `setcc`; `L_T` reads unmaterialised `-24(%rbp)`; asm rc=0, llvm rc=1 | bool materialised when live-out; rc=1 on both | **REPRODUCED** |
| K3b | `tests/k_fixtures/k3b_skip_next.sa` | same as K3a | emitted stream contains the fused `jl` **and** an extra unfused `cmpq $0,-24(%rbp); jne …` (the `!i` ownership marker was eaten by `skip_next`); runtime rc=1 on both (extra branch is dead after the unconditional `jmp`) | `skip_next` consumes only the fused `br`; no duplicate branch | **REPRODUCED** (emitted-code evidence; no runtime divergence) |
| K4 | `tests/k_fixtures/k4_dead_store.sa` | same as K3a | both stores to `-8(%rbp)` dropped, then `-8(%rbp)` read; asm rc=0, llvm rc=7 | live donor store retained; rc=7 | **REPRODUCED** |
| K5 | `tests/k_fixtures/k5_lsra_spill_unit.zig`, `k5_lsra_spill.sa` | `zig test --dep lsra -Mroot=tests/k_fixtures/k5_lsra_spill_unit.zig -Mlsra=src/emit_x86/lsra.zig`; plus asm/llvm of `k5_lsra_spill.sa` | unit test FAILS: 6 concurrent intervals → 1 spill but `slot_reg[0]` still `0` (two slots claim `%rbx`); end-to-end wire fixture rc=21 on both routes (RA never activates under the monotone `raIsBefore` gate) | victim's `slot_reg` cleared on spill | **REPRODUCED** at unit level; end-to-end shape NOT-REPRODUCED (narrow reachability) |
| K6 | `tests/k_fixtures/k6_sharing_alias.sa` | asm/llvm pair | asm rc=19, llvm rc=19; no `UnsoundSlotSharing` build failure | verify failure should have a safe fallback | **NOT-REPRODUCED** — on non-loop shapes `verifyPreciseSharing` uses the same `liveSetsDisjoint` fixpoint that proposed the sharing, and loop shapes fall back before verification; no input in this fixture class reached the failure |
| K7 | `tests/k_fixtures/k7_realloc_demo.sa`, `k7_heap_unchecked.sa`, `k7_free_noop.sa`, `k7_pthread_sync.sa` | `SA build-asm <f> -o out.s`; inspect generated `sa_std_runtime.s.*`; asm/llvm pair | stub emits `sa_mem_free: ret`, `sa_mem_realloc: movq %rdi,%rax; ret`, three unchecked `addq $4194304,__sa_heap_off(%rip)` against an 8 MiB `.lcomm`, `pthread_spawn: call *%r11` (synchronous); `sy_pthread` corpus prints `5` via the stub. The runnable 963 realloc demo fails to link on both asm drivers (`undefined symbol: sa_fmt_u64`) | real realloc/free growth, checked heap, asynchronous spawn | **REPRODUCED** (stub assembly); runnable realloc comparison NOT-FIXTURABLE on this head without adding a missing stub symbol (source change) |
| K8 | `tests/k_fixtures/k8_unannotated.sa`, `k8_annotated.sa` | `SA build-asm <f> -o out.s`; asm/llvm pair | unannotated `sgt` emits `jg main_L_T` (signed); control with `as u32` emits `ja main_L_T` (unsigned); both fixtures run rc=0 / rc=1 on the two routes respectively | unannotated u32 compare emits unsigned `ja` | **REPRODUCED** (emitted-instruction evidence; no runtime oracle divergence at wire level) |
| K9 | `tests/k_fixtures/k9_fallible_recursive.sa`, `k9_fallible_isolation.sa` | asm/llvm pair on each | recursive `rec(4)`: asm rc=0, llvm rc=3; isolation: asm rc=0, llvm rc=1 | 3 and 1 respectively (static `__sa_fallible_buf` clobbered) | **REPRODUCED** (matches the prior e1c7cec8 measurement) |
| K10 | `tests/k_fixtures/k10_panic_var.sa`, `k10_panic_add.sa`, `k10_panic_literal.sa` | asm/llvm pair; emitted `.s` grep `movq $…, %rdi` | `panic(x)` and `panic(1+1)` emit `movq $0,%rdi` and exit 0; literal `panic(7)` emits `movq $7,%rdi` and exits 7; LLVM prints `PANIC: code=7` (rc=135 shell-style signal) | 7 and 2 / 7 respectively | **REPRODUCED** |
| K11 | `tests/k_fixtures/k11_cache_probe.py` | `python3 tests/k_fixtures/k11_cache_probe.py` | `compared fields: [mtime, path, size]`; content absent; two files with different bytes, equal size and equal `mtime_ns` accepted as the same fingerprint | content-sensitive fingerprint; no stale digest | **NOT-FIXTURABLE** end-to-end: the structural collision precondition is confirmed, but driving a stale build deterministically needs a std-tree edit plus a build-cache seam that would require a build.zig/source change. Verdict-hash-only, concurrent-entry deletion and non-atomic store remain source-inspection findings only |
| K12 | `tests/k_fixtures/k12_atomic_narrow.sa`, `k12_rmw_narrow.sa`, `k12_seq.sa`, `k12_relaxed.sa` | `SA build-asm <f> -o out.s`; `cmp` seq vs relaxed `.s`; asm/llvm pair | `atomic_store` → plain `movl %eax,-16(%rbp)` with no `lock`/`mfence`; i32 `atomic_rmw_add` → `lock addq %rcx,-16(%rbp)` (qword); `seq_cst.s` and `relaxed.s` byte-identical; runtime rc=7/3 on both routes | fenced/ordered store-load, width-correct RMW, ordering observed | **REPRODUCED** (emitted-instruction evidence; no single-thread runtime divergence) |
| K13 | `tests/k_fixtures/k13_vzeroupper.sa`, `k13_print_i64.sa`, `k13_dyn_stack.sa`, `k13_returns_ptr.sa` | asm/llvm pair; emitted `.s` inspection | `vzeroupper` appears only under `main_scan_0_miss:`; asm `stdout='5'` for an empty user-defined `@sa_print_i64` while llvm stdout is empty (builtin used); dynamic `stack_alloc` emits `subq %rax,%rsp` inside the loop with no alignment; `.global main` always emitted. `returnsPtr`: asm rc=-11, llvm rc=-11 (no divergence) | vzeroupper on all vector exits, user body honoured, aligned/non-growing dynamic stack, no unconditional global `main` | **REPRODUCED** (4 of 6 latent items: vzeroupper, print override, dynamic stack, global main); `returnsPtr` NOT-REPRODUCED with this fixture; daemon-parallel emitter globals NOT-FIXTURABLE (needs a daemon harness, not a corpus fixture) |

## 3. Honest gaps

- K3b, K8 and K12 are reproduced by emitted-instruction evidence; their
  single-thread program outputs are unchanged, so no runtime miscompile is
  claimed for those rows.
- K5's end-to-end wire fixture is honest NOT-REPRODUCED: linear scan never
  activates on it, and the defect is demonstrated only by the direct unit
  fixture over `lsra.allocate`.
- K6 was probed with a frame-address-alias shape and a legacy-fallback shape;
  neither reached the verification failure. No fixture was altered to force a
  failure.
- K7's realloc corpus cannot currently link on either asm driver because the
  embedded runtime lacks `sa_fmt_u64`; the stub divergence itself is still
  directly visible in the generated runtime assembly.
- K11 and the daemon-parallelism half of K13 need source/build-harness seams
  that this "fixtures and evidence only" segment cannot add.
- The baseline name set is this environment's set; it was not re-run after
  fixtures were staged (the stage happened only after the baseline process
  exited). No push was performed.
