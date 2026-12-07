# SEG-96 RESULT — guard-threshold hygiene in sci

Branch `cb-96-guard-hygiene`, base `5fc281210081e65a8079da63deacea46222befa9`.
Scope: remove the disagreement between the DEF-BUILDEXE-MEM light-path
threshold and the 51d/51d2 function-size guard error tier. No guard tier and
no rejection decision was changed. No push.

## 1. Where the 20000 threshold lived (task 1)

- Kit commit `51519e9e` introduced `DEF_BUILDEXE_MEM_INSN_THRESHOLD 20000UL`
  in `src/emit_llvm_llvmc_shim.c`. On this base it was the literal at
  `src/emit_llvm_llvmc_shim.c:312` (now the fallback at lines 319-320).
  The only other literal 20000 in `src/`/`build/` was the prose comment
  above it; no other source file referenced the value.
- Single use site of the constant: `module_has_oversized_function` at
  `src/emit_llvm_llvmc_shim.c:323-329`, via
  `count_function_instructions` (lines 305-311).

Characterisation of the light path:

- Measurement unit: **LLVM IR instructions** in one function, counted by
  walking every basic block and every instruction
  (`LLVMGetFirstFunction`/`LLVMGetFirstBasicBlock`/`LLVMGetFirstInstruction`).
- Granularity: **per function to decide, whole module to act**. If any
  function in the module has `> threshold` IR instructions, `oversized` is
  set once (`src/emit_llvm_llvmc_shim.c:379`) and the *entire module* takes
  the light path at every opt level.
- What is skipped when `oversized`: `InstCombine` (level-0 promotion core,
  the fpm and mpm copies, and the internal ones driven by
  `sa_rf_populate_function_pm`/`sa_rf_populate_module_pm`, which are not
  called at all), `AlwaysInliner`, `GVN`, `SCCP`, and `IPSCCP`.
- What is kept: SROA, mem2reg, reassociate, CFG simplification, function
  attrs, global optimiser, tail-call elimination, loop rotate/LICM/loop
  deletion/loop idiom/indvar simplify/memcpyopt, level>=3 unroll and
  loop vectorise, final CFG simp, aggressive/global DCE and strip-dead-
  prototypes. This is the committed light path; the previously tried
  "skip everything including mem2reg" variant was rejected for worse peak
  memory and was not re-enabled (comment at lines 372-378).

The guard (`src/fn_size_guard.zig:18-20`) counts **flattened SA
instructions** per function span at flattener output (before hash/verify/
emission): 2000 info / 3000 warn / 10000 error; `> 10000` traps with
`FnSizeLimitExceeded` (code 1063). Its error tier is `DEFAULT_ERROR` at
`src/fn_size_guard.zig:20`; tiers and `check()` were not touched.

## 2. Alignment form chosen and why (task 2)

**Single source of truth by build-time injection.** A probe confirmed
`build.zig` can import `src/fn_size_guard.zig` directly (its transitive
imports contain no `build_options` dependency), so no new constant file or
generated header was needed:

- `build/llvm.zig:6` imports `fn_size_guard`.
- `build/llvm.zig:147-148` adds
  `-DDEF_BUILDEXE_MEM_INSN_THRESHOLD={d}UL` with
  `fn_size_guard.DEFAULT_ERROR` to the C shim's compile flags (all four
  `addLlvmcSupportToModule` call sites get it).
- `src/emit_llvm_llvmc_shim.c:319-320` keeps an `#ifndef` fallback of
  `10000UL` with a comment naming `fn_size_guard.DEFAULT_ERROR` as the
  owning definition; it only serves standalone translation of the TU.
  The compiled toolchain sees the injected value, not the fallback.

The detached fixed build log shows the flag actually reaching the C
translation unit (`-cflags -DDEF_BUILDEXE_MEM_INSN_THRESHOLD=10000UL --
src/emit_llvm_llvmc_shim.c`), so the two values cannot drift in normal
builds. Guard tiers, CLI overrides, diagnostic/trap shape, and which
functions are rejected are unchanged (diff is limited to `build/llvm.zig`
and `src/emit_llvm_llvmc_shim.c`).

## 3. Behaviour proofs (task 3)

Toolchain: `/home/ctyun/.local/zig-0.17.1/zig` 0.17.1. Base binary copied
aside before any source edit (sha256
`7ae55f07aa11a67dd41cddbc4548310bb8b664170747fe1c9b858a273b3a6e5a`);
fixed binary sha256
`020220178c409117212899d31635112f288b7a20594a605c20e6e5d5f3499544`.
The binary hash necessarily changes: the compiled macro value is the fix.

### 3a. fnsize acceptance: 8/8 on both trees

Both runs report `acceptance: 8 pass, 0 fail`; the `fail-before` cell is
SKIP because the optional pre-guard baseline binary is absent on this box.
Logs: `seg96-scratch/logs/base_acceptance.log`,
`seg96-scratch/logs/fixed_acceptance.log`. Both trees pass the same cells:
info 2104, warning 3104, 9999 pass / 10001 reject, custom 100/154,
three invalid-spec cells, and the env-var non-bypass cell.

### 3b. Function in the 10000-20000 band: rejected identically on both

Generated with `gen_minim.py --count 15000` (flattened size 15004), checked
with `sa check`:

- Base (`seg96-scratch/base-sa/sa`), rc=1:
  `error[FnSizeLimitExceeded]: fn-size-guard: error: function 'fnsize_band15k' has 15004 instructions (limit 10000; effective thresholds info=2000/warn=3000/error=10000); split the function into smaller units, or replace mechanical repetition with a loop or a shared helper`
  plus `in function fnsize_band15k` and the JSON trap record
  (`"trap_code":1063`).
- Fixed (`zig-out/bin/sa`), rc=1: **byte-identical** output to base;
  `cmp` of the two logs is clean.

Logs: `seg96-scratch/proof/base_band15k.log`,
`seg96-scratch/proof/fixed_band15k.log`.

### 3c. Mid-size program byte-identical output

`demos/rosetta/964_multipart_checksum/main.sa` built with each binary from
the same source tree and project root:

| | base | fixed |
|---|---|---|
| `sa build-exe` rc | 0 | 0 |
| emitted exe sha256 | `4bf3d7b1eb79e9a5b19d01aec84ef89def804b3ac305370be0c5a419c34c58ac` | same |
| run rc / stdout | 0 / `ok\n` | 0 / `ok\n` |
| stdout sha256 | `dc51b8c96c2d745df3bd5590d990230a482fd247123599548e0632fdbf97fc22` | same |

`cmp` confirms both the executables and their stdout are byte-identical.

Additional near-band probe (not required, run for honesty): a runnable
program with a 4004-instruction function (accepted at the warning tier,
pre-optimisation LLVM IR above 10000) produced byte-identical executables
on both trees (sha256 prefix `e566ce41bae47172`) and identical stdout
`ok`. The intermediate `.bc` differs there (base 181 vs fixed 4177
`llvm-dis` lines) because the two thresholds count different units —
flattened SA instructions vs LLVM IR instructions — so aligning the IR
threshold to the SA-based guard tier makes the light path fire for some
*accepted* functions. This changes intermediate optimisation only; the
required final output is byte-identical and no rejection decision changed.

## 4. Canary: GREEN (task 4)

`~/workspace/prepush-gate` is absent on this box. Per seg-95, the tree-local
kit `seg96-scratch/canary-kit/run_canary_local.sh` (writable copy of
`cb-seg95-work/seg95-logs/canary-kit`, same gate logic, logs under `$KIT/logs`)
was used. Environment: `SLA_TREE=/media/vdb/cb-seg95-work`,
`SCI_TREE=/media/vdb/cb-seg96-work`, `HOME=/home/ctyun/cb-perf-home`,
`CANARY_SAB=sealed` (valve file also sealed, unchanged), node `v24.20.0`
(>=22), wasmtime `/content/tools/wasmtime/wasmtime`. The wasm32-wasi
`libsa_std.a` was staged into the tree's gitignored `artifacts/` from the
local prebuilt copy, as the kit requires.

Result (log `seg96-scratch/logs/canary.log`, `CANARY_RC=0`):

```
CANARY PASS: thread_spawn [sa]
CANARY SKIP: thread_spawn [sab] (SAB sealed by master valve)
CANARY PASS: go_spawn [sa]
CANARY SKIP: go_spawn [sab] (SAB sealed by master valve)
CANARY PASS: barrier123 [sa]
CANARY SKIP: barrier123 [sab] (SAB sealed by master valve)
CANARY PASS: exe spawn42
CANARY PASS: exe hello
CANARY PASS: exe barrier123_exe
CANARY PASS: js vec_mem_free
CANARY PASS: wasm fib
CANARY SKIP: mandel_sab_eq [wasm-sab] (SAB sealed by master valve)
CANARY SKIP: push_rec32 [wasm-sab] (SAB sealed by master valve)
CANARY GATE: GREEN
```

8 PASS, 0 FAIL, 5 SKIP (all SAB-route cells). The canary ran against the
fixed `zig-out/bin/sa` built from this tree.

## 5. Build discipline / logs

Every build and the canary ran detached with `setsid nohup ... > log 2>&1 <
/dev/null &` and were polled via their logs; no build ran in a command
window that could time out. No step failed and none stalled past the
20-minute stop threshold.

- Base build: START 2026-12-07T07:55:24+08:00, BUILD_RC=0, END
  08:09:39+08:00 (~14m15s cold). `seg96-scratch/logs/base-build.log`.
- Fixed build: START 2026-12-07T08:10:40+08:00, BUILD_RC=0, END
  08:11:40+08:00 (incremental). `seg96-scratch/logs/fixed-build.log`.
- Canary: START 08:12:49+08:00, END 08:15:24+08:00, rc 0.

## 6. Honest gaps / residual risk

- The two thresholds are in different units (see §3c). The task's premise
  that the 10000-20000 band is unreachable holds only if one treats the
  counts as the same metric; in the code the light path counts LLVM IR and
  the guard counts flattened SA instructions. Aligning the constants as
  instructed removes the configuration disagreement but does move the
  light path earlier for some accepted functions. Final emitted binaries
  tested here stay byte-identical.
- The C fallback literal must be kept equal to the guard tier for
  standalone TU compiles; normal builds always inject the guard constant.
- The optional `fail-before` acceptance cell and the SAB canary cells are
  SKIP by design (missing optional baseline binary; sealed master valve).

## 7. Deliverables

- Code change: `build/llvm.zig`, `src/emit_llvm_llvmc_shim.c` (one commit).
- This RESULT (separate commit), plus a `seg96-scratch/` .gitignore entry
  so scratch evidence stays out of the deliverable.
- Branch `cb-96-guard-hygiene`; **not pushed** — the steward verifies and
  lands.
