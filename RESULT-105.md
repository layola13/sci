# RESULT-105 — asm target hardening package (segment 105)

Base: `dc3d3526`, branch `asmharden-105` (no push; landing is main-session).
Standing rules in force: no silent degradation (unsupported backend primitives
must reject with a located diagnostic), six cache surfaces cleared before
trusting compiler-change results, four-part test discipline (rc / output /
failure-name-set / dual-backend), targeted tests only, every new op/intrinsic
gets a minimal corpus case that fails or is rejected on base.

## Verification harness (built once, reused)

```
cd <tree>
zig build-exe asm_emit_cli.zig -femit-bin=/tmp/asm_emit105
/tmp/asm_emit105 <input.sa> <output.asm>
```

`asm_emit_cli.zig` resolves `EXPAND` macro definitions from the `@import`
graph before calling `emit_x86.emitSourceEx`, so the emitted text is the real
backend shape with the default (off) peephole options.

## Phase 1 — Censuses (report only)

Built: `CENSUS-105.md` (committed in this phase). No compiler behaviour changed.

Evidence commands:

- `grep -rn cmov src/` → zero hits (no cmov-based lowering exists in the tree).
- `zig run asm_emit_cli.zig -- tests/control_macros_fixture.sa /tmp/c105_control.s`
  → rc 0; `L_SELECT_T/F/END` excerpt shows `jne`/`jmp` + two `add` arms.
- `EXPAND MATH_MIN_U64` / `MATH_MAX_U64` fixture →
  `/tmp/c105_minmax.s`, `L_MATH_MIN_LHS/RHS/END` and `L_MATH_MAX_*` excerpts
  show `jne`/`jmp` + two `add` arms.
- Std compares: source reads at `sa_std/string/string/string.sa:5650,5711`,
  `sa_std/core/slice/slice.sa:891,984`, `sa_std/core/types/ascii.sa:355`,
  `src/runtime/sa_std/str.zig:20`, `src/runtime/sa_std/string.zig:22`.
- LUT census: `sa_std/encoding/json_dom_sa.sa:28-29`, `json_dom_sa.sla:245,252-255,301,307-322`,
  `src/emit_x86/mod.zig:3597,3611,3752-3764,5174-5214`,
  `src/runtime/sa_crypto.zig:365-392`. `sa_std/crypto/` and `sa_std/hash.sa`
  are clean at SA source level.
- Indirect inventory: emit 121 sampled `tests/**/*.sa` files (120 emitted,
  `tests/k_fixtures/k1_bad_line.sa` intentionally rejected); tally with
  `grep -nE '(call|jmp)[[:space:]]+\*'` → 20 `call *%r10`, 0 `jmp *`.
  Sole emitter source: `emitIndirectCall` at `src/emit_x86/mod.zig:2682-2702`.

Full details and emitted excerpts: `CENSUS-105.md`.

Residual gaps from Phase 1 (carried forward, not fixed here): every
select/min/max lowering is branch-based; every std byte/word compare exits on
first mismatch; JSON/hex/base64 LUTs are indexed by input bytes; indirect calls
all lower to bare `call *%r10`.

---

## Phase 2 — Primitives (two tiers)

### Surface spelling choice (survey of the sci parser/emitter)

Surveyed `src/flattener/line_classifier.zig:290-420` and
`src/emit_x86/mod.zig:emitFunctionBody` (`src/emit_x86/mod.zig:3112+`).
Existing SA op spellings fall into two forms:

- **assignment form** — `x = add a, b`, `x = load p+0 as u8`,
  `x = call @f(...)`, `x = atomic_rmw_min p+0, 3 as i64 acq_rel`;
- **statement form** — `store p+0, v as u64`, `atomic_store p+0, v as i64
  seq_cst`, `memset p, v, n`, `memcpy dst, src, n`, `br c -> L1, L2`,
  `jmp L`, `return v`, `!x` (release marker).

Chosen spellings follow that convention exactly:

| Primitive | Spelling | Form |
|---|---|---|
| secure wipe | `wipe <ptr>, <len>` | statement (like `memset`, but non-elidable) |
| speculation fence | `lfence` | statement, no operands |
| ct select core op | `x = ctsel <cond>, <a>, <b>` | assignment |
| TSC read core op | `x = rdtsc` | assignment |
| VERW core op | `verw` | statement, no operands |

`ct_eq` needs no new op spelling — it is an sa_std macro over existing core
ops (`xor`, `or`, `eq`, `load`, `store`, `ptr_add`, `br`), so it compiles on
both backends. The other four core ops are asm-only; a non-asm route rejects
them loudly (see the LLVM diagnostic below).

### Built

- `src/emit_x86/mod.zig`:
  - `Func.wipe_seq` (`:50`) for hygienic loop labels.
  - `wipe` handler in `emitFunctionBody`: static length → `rep stosb` with
    `xorl %eax,%eax`, dynamic length → explicit `movb $0,(%r10)` byte-store
    loop. Both carry `# SA_WIPE_NONELIDABLE` and `# SA_WIPE_STORE` markers.
    `pushq/popq` of `%rax/%rcx/%rdi` preserve live variable homes around the
    hardware-pinned `rep stosb` registers (found and fixed by a corpus failure
    under the optimized `--asm-opt=roundtrip` path).
  - `lfence` → `lfence # SA_SPEC_FENCE`.
  - `verw` → `movw %ds,%ax; verw %ax # SA_VERW` with `%rax` preserved.
  - `x = rdtsc` → `rdtsc # SA_RDTSC; salq $32,%rdx; orq %rdx,%rax`.
  - `x = ctsel c,a,b` → both arms materialised first, then `testq %rdx,%rdx;
    cmovne %rcx,%rax # SA_CT_SELECT` (cond != 0 selects `b`).
- `sa_std/crypto/ct.sa` (new): `CT_EQ`, `CT_SELECT`, `CT_RDTSC`, `CT_VERW_EXIT`
  macros. `CT_VERW_EXIT` has the microcode-dependence doc comment: VERW's
  buffer-clear effect is not architecturally specified and depends on CPU model
  / MD_CLEAR microcode; on unsupported hardware it is only a selector check.
- `src/flattener/emitparsedline.zig`: `securityPrimitiveName()` + a
  `.unknown`-line diagnostic `error[UnsupportedSecurityPrimitive]` with
  file/line/source-text location, so a non-asm route rejects instead of
  silently emitting a weaker shape.
- `tests/seg105_security_primitives.sa` (new, self-contained macro definitions
  mirroring `sa_std/crypto/ct.sa`): fill → wipe → fence → TSC → CT_EQ → ctsel →
  CT_SELECT → CT_VERW_EXIT → four equality checks, returns 0 on success.
- Four new emitter unit tests appended to `src/emit_x86/mod.zig`.

### Corpus case: base rejects, patched passes

Base (`dc3d3526`) has zero handlers for `wipe `/`lfence`/`verw`/`rdtsc`/`ctsel`
in `emitFunctionBody` (verified: `git show dc3d3526:src/emit_x86/mod.zig |
grep -c '"wipe "\|"lfence"...'` → 0; base falls through to
`unsupported line:` at base line 4852 → `error.UnsupportedLine`, rc=1).
Patched:

```
zig build install --prefix /tmp/c105_install -Dllvm=false
zig build-exe asm_emit_cli.zig -femit-bin=/tmp/asm_emit105

for opt in off roundtrip basic; do
  sa build-asm --asm-opt=$opt tests/seg105_security_primitives.sa -o /tmp/chk_$opt.s
  as -o /tmp/chk.o /tmp/chk_$opt.s && ld -o /tmp/chk_exe /tmp/chk.o && /tmp/chk_exe
done
```

Output (all three opt tiers + `asm_emit105`): `RUN_RC=0`,
`wipe=2 cmov=2`, `SA_SPEC_FENCE=1`, `SA_RDTSC=1`, `SA_VERW=1`. The wipe
markers survive every pass tier (no silent weakening).

Targeted test:

```
zig build asm-backend-test --summary all
```
→ success, 0 failed (tests: wipe static/dynamic, lfence/rdtsc/ctsel/verw
shapes, CT_EQ branch-freedom).

LLVM-route rejection (located, loud):

```
/tmp/c105_install/bin/sa build-exe tests/seg105_security_primitives.sa -o /tmp/x
=== UNSUPPORTED SECURITY PRIMITIVE: wipe at line 78: '    wipe buf, 2' ===
error[UnsupportedSecurityPrimitive]: wipe is only implemented by the x86 asm backend; refusing to degrade silently
...
{"trap":"ForbiddenSyntax","message":"UnsupportedSecurityPrimitive","line":8,"source_text":"    wipe buf, 2"}
rc=1
```

`CT_EQ` alone is accepted by the frontend on the LLVM route (fails only with
`error[LLVMBackend] ... built without libLLVM` on this `-Dllvm=false` driver),
so it is a genuinely dual-backend intrinsic.

### Emitted-shape excerpts (proof, default options)

```
# secure wipe, static length
    pushq %rax
    pushq %rcx
    pushq %rdi
    leaq -8(%rbp), %rdi
    # SA_WIPE_NONELIDABLE: rep stosb, static length
    xorl %eax, %eax
    movq $2, %rcx
    cld
    rep stosb # SA_WIPE_STORE
    popq %rdi
    popq %rcx
    popq %rax

# secure wipe, dynamic length
    # SA_WIPE_NONELIDABLE: byte-store loop, dynamic length
main_wipe_0_loop:
    testq %r11, %r11
    jz main_wipe_0_done
    movb $0, (%r10) # SA_WIPE_STORE
    incq %r10
    decq %r11
    jmp main_wipe_0_loop
main_wipe_0_done:

# speculation fence / TSC / cmov select / VERW
    lfence # SA_SPEC_FENCE
    rdtsc # SA_RDTSC
    salq $32, %rdx
    orq %rdx, %rax
    movq $10, %rax
    movq $20, %rcx
    movq $1, %rdx
    testq %rdx, %rdx
    cmovne %rcx, %rax # SA_CT_SELECT
    movw %ds, %ax
    verw %ax # SA_VERW
```

CT_EQ body (between `L_CT_EQ_BODY_eq:` and `L_CT_EQ_END_eq:`): `xorq` and
`orq` present; the only branch is the loop back-edge `jmp L_CT_EQ_HEAD_eq`;
the loop-control `je/jne` compares the public index against the public length
and lives at the HEAD label; the single data-dependent test is the final
`cmpq $0, %rax; sete %al` after the loop. No byte-dependent branch exists.

### Main-session amendment (AMEND-105.md, 2026-12-08 late)

`AMEND-105.md` was delivered into the tree after Phase 2 was built; the amended
sala contract (main `d345d04`, `03_sa_asm/12_security_hardening`) supersedes the
original prompt where they conflict. Key deltas affecting this segment:

- Claims are **x86-64 asm backend only** until a disassembly gate passes; the
  LLVM route must use volatile stores + compiler barrier or reject loudly.
  Implemented: loud located rejection (`UnsupportedSecurityPrimitive`); no
  LLVM claim is made.
- Secure wipe must carry **formal may-escape/volatile semantics via an IR
  marker**, with a conformance test for marked stores in *every* optimisation
  pass. Implemented so far: dedicated `wipe` op + `# SA_WIPE_NONELIDABLE` /
  `# SA_WIPE_STORE` markers + a test covering all pass tiers. **Residual gap:**
  no separate IR-level marker node exists (this backend consumes SA source
  text), and per-pass conformance is currently a single all-off/all-on pair —
  to be tightened in Phase 4.
- Wipe coverage must include all language-controlled exits and register/spill/
  vector scrubbing at hardened exits (ABI boundary: compiler-allocated slots).
  **Residual gap:** only explicit `wipe` sites are covered; automatic exit
  coverage is not implemented in this segment and is stated as a gap.
- `verw` is whitelisted only inside its pinned wrapper shape. **Residual gap:**
  the current op is also spellable standalone; Phase 4 will assert the pinned
  wrapper shape only.
- Gate must run a **flag matrix** (all-off, each flag on in turn; retpoline and
  CET never combined), pin the disassembler by name and version, and require an
  independent verification record for gate-assertion changes. To implement in
  Phase 4.
- Constant-time acceptance must be a **dudect-style Welch t-test** (1e6 samples
  per class after warm-up, `|t| <= 4.5`), **bare-metal verdicts only**, with a
  mask-arithmetic fallback if cmov fails. To implement in Phase 4; this
  container is not bare metal, so any measured verdict will be reported as
  non-authoritative with the raw numbers.
- A same-window tax above **15 percent** bars a flag from default profiles.
  Both flags stay off by default; Phase 3 reports the measured tax.
- CET needs `.note.gnu.property` on the product and every linked object;
  SHSTK is a separate honest-status item. To implement in Phase 3.
- `Secret<T>`, no-implicit-clone, wipe-before-grow, drop hook are language-level
  phase-two work: **not built here**, only the SA-side interface is recorded
  (see `sa_std/crypto/ct.sa` for the primitives those features will consume).

---

## Phase 3 — Emitter flags

### Built

- `src/emit_options.zig`: `AsmSecurityFlag` (`off|on`, `parse`, `name`,
  `enabled`) in the same style as `AsmOptMode`.
- `src/cli/types.zig`: `CompileOptions.asm_retpoline` and
  `CompileOptions.asm_cet_endbr64`, both default `.off`.
- `src/cli/options.zig:consumeAsmSecurityOption`: `--asm-retpoline=off|on`,
  `--asm-cet=off|on` and space-separated forms; unknown/missing values return
  `InvalidAsmRetpolineValue` / `InvalidAsmCetValue` / `Missing…` (mapped in
  `src/cli/errors.zig` to `SA-CLI-025..028`). Help lines added in
  `src/cli/help.zig`.
- `src/cli/build_exe.zig` + `src/cli/dispatch.zig`: flags threaded into
  `emitSourceWithOpts`.
- `src/emit_x86/peephole.zig:Options`: `retpoline`, `cet_endbr64` fields
  (default false).
- `src/emit_x86/mod.zig`:
  - `emitIndirectCall` lowers `call *%r10` through a **correct NOSPEC_CALL**
    thunk (Intel 337131-003 §4): `jmp skip; push: pushq %r10; jmp thunk;
    skip: call push; thunk: call setup; capture: pause; lfence; jmp capture;
    setup: leaq 8(%rsp),%rsp; ret`. The real return address stays on top for
    the callee's `ret`; a first attempt using `movq %r10,(%rsp); ret` broke the
    call/return contract (benchmark rc=139) and was replaced before claiming.
  - CET: `endbr64 # SEG105 CET IBT entry` at every vtable target collected
    from `@const … = vtable {…}` and at every `@export`ed function;
    `.note.gnu.property` with `GNU_PROPERTY_X86_FEATURE_1_AND` = IBT only.
    **SHSTK is deliberately not asserted** — separate honest-status item.
  - Three new unit tests: retpoline removes `call *`/`jmp *`, CET placement +
    note, defaults off.

### Evidence

Illegal values (loud rejection, rc=1):

```
sa build-asm --asm-retpoline=yes ... → error: InvalidAsmRetpolineValue
sa build-asm --asm-cet maybe ...     → error: InvalidAsmCetValue
```

Defaults off: `demos/rosetta/07_trait_vtable/main.sa` emits 1 bare `call *%r10`,
no endbr64, no property note.

Retpoline on (same file): 0 bare `call *`/`jmp *`, 1 thunk. Corpus re-run
(121 sampled `tests/**/*.sa`, 120 emitted): **0 files with bare indirect
branches** (base sample had 20 `call *%r10` sites). `tests/rust_core_unit.sa`
with CET on: endbr64 at all five vtable targets (`demo_trait_object_call`,
`demo_waker_clone`, `demo_waker_wake`, `demo_waker_wake_by_ref`,
`demo_waker_drop`); `readelf -n` on the assembled object reports
`Properties: x86 feature: IBT`. All 120 CET-emitted corpus files carry the
property note.

`zig build asm-backend-test --summary all` → `58/58 tests passed`, 0 failed.

### Microbenchmark (`tests/seg105_indirect_bench.sa`)

10,000,000 indirect calls through a vtable-loaded function pointer. Built as
`off` (flags absent), `retpoline` (`--asm-retpoline=on`), `cet`
(`--asm-cet=on`), assembled with `as`/`ld`; all three return rc=0 (correctness
check counter == 10,000,000). Same-window interleaved timing: 15 rounds,
forward/reverse order alternated each round, wall-clock per run via
`time.perf_counter_ns`, medians below.

| Variant | Median | Min | Max | Tax vs off |
|---|---|---|---|---|
| off | 100.630 ms | 77.902 | 184.277 | 0.00% |
| retpoline | 500.825 ms | 395.894 | 614.180 | +397.69% |
| cet | 102.690 ms | 72.799 | 183.780 | +2.05% |

Raw samples were recorded by the interleaved runner; the spread (≈78–184 ms
for `off`) shows this container is noisy. **No performance claim beyond these
numbers.** Per the amendment's 15% rule, retpoline is far above the bar and
must not be a default profile; CET is within the bar but the original contract
also keeps both flags off by default — both remain off. The tax applies to
this indirect-call-only microbench, not to whole-program throughput.

Residual gaps: the CET property note is emitted per object; linking a product
from several objects must preserve it (verified on one object with
`readelf -n`, not across a multi-object product link here). SHSTK status is
"not implemented / not claimed". `retpoline and CET never combined` is a gate
policy (Phase 4), not an emitter-level mutual exclusion.

---

## Phase 4 — Gates

### Built

- `tests/seg105_wipe_probe.sa` — permanent corpus case with the required
  shape: fill 16 bytes → read once (`seen = load buf+0`) → `wipe buf, 16` →
  never read `buf` again. Asserts success on `seen == 170`; the emitted-shape
  gate asserts the wipe stores are present.
- `tools/seg105_shape_gate.py` — emitted-shape gate (Python, matches existing
  `tools/check_sa_macro.py` / `scripts/seg94_regressions.py` convention).
  Pins the disassembler **by name and version** (`GNU objdump 2.42`,
  `GNU readelf 2.42`), runs the flag matrix **all-off / retpoline-only /
  CET-only** (never combined), and asserts:
  - wipe store + non-elidable markers present under every matrix tier;
  - ct_eq byte-dependent region (BODY→END) has no conditional jump and contains
    xorq/orq; ct_select emits `cmovne … # SA_CT_SELECT`;
  - retpoline-on output has zero `call *`/`jmp *` in asm text **and** in pinned
    `objdump -d`;
  - CET-on output carries `.note.gnu.property`;
  - user-target output has no deny-listed privileged instruction (swapgs,
    control/debug-register moves, rdmsr, wrmsr, vmx family, invlpg, hlt,
    lgdt, lidt, lldt, ltr).
- `tools/seg105_ct_timing.c` + `tools/seg105_ct_timing.py` — rdtsc timing
  smoke check: 1e6 samples per class after 10k warm-up, Welch t-test bound
  `|t| <= 4.5`; ct_eq equal vs differing-first-byte over 32-byte slices, plus
  both ct_select shapes. Emits the fallback recommendation if cmov fails.
- `sa_std/crypto/ct.sa`: `CT_SELECT_MASK` + `ctsel_mask` core op (branchless
  `mask = -(cond != 0); out = (mask & b) | (~mask & a)`) as the amendment's
  cmov-timing fallback; LLVM route rejects it loudly with the same located
  `UnsupportedSecurityPrimitive` diagnostic.
- `tools/SEG105-GATE-RECORD.md` — independent verification record with script
  hashes and the assertion list; any future assertion change must append a
  verification by a party that did not make the change.
- Two new emitter unit tests: wipe-probe shape and ctsel_mask branchlessness.

### Evidence

```
SA_BIN=/tmp/c105_install/bin/sa python3 tools/seg105_shape_gate.py
```

Output: `PASS: all emitted-shape assertions held`, with the full matrix.
One explicit skip: `tests/build_threshold_013/above_threshold.sa` does not
assemble with `as` because of pre-existing duplicate `TS_C0`/`TS_C1` symbols;
the asm-text indirect check still runs for it, only the objdump sub-check is
skipped (recorded in the gate record).

```
python3 tools/seg105_ct_timing.py
```

Measured (container, **not bare metal**; repeated runs vary substantially —
second run shown, first run in the session log gave ct_eq 330.26/547.68 cyc,
t=-0.5971):

```
samples/class=1000000 warmup=10000 bytes=32
ct_eq  equal mean=133.12 cyc var=28612543.06
ct_eq  diff  mean=347.01 cyc var=42675983642.99
ct_eq  Welch t=-1.0351 (|t|<=4.5: True)
ct_select cmov fixed=71.59 secret=55.09 t=1.5851 pass=True
ct_select mask fixed=265.66 secret=267.71 t=-0.0068 pass=True
FALLBACK: not needed (cmov within bound).
VERDICT: none claimed. Container is not bare metal; the amended contract requires bare-metal verdicts only.
```

**Statistical honesty:** the Welch bound passes for both ct_eq classes and both
ct_select shapes in both runs, but the class means differ (e.g. 133 vs 347
cycles) and the variances are enormous (standard deviations in the tens of
thousands of cycles — a few preempted samples dominate). That pattern is
virtualization noise, not evidence of a data-dependent branch; equally it is
**not** evidence of constant-time behaviour. Per the amended contract the
verdict is bare-metal only, so **no constant-time claim is made**. The numbers
and the failing/fallback rule are reported as measured.

```
zig build asm-backend-test --summary all
```
→ `60/60 tests passed`, 0 failed.

All three corpus programs emitted under `--asm-opt=off|roundtrip|basic`,
assembled with `as`, linked with `ld`, and run: rc=0 in all nine combinations.

### Main-session pre-push canary wiring

The shape gate is standalone and side-effect-free; wire it into the existing
pre-push canary (`.githooks/pre-push` → `tools/pre_push_timed.sh`) as one more
timed step, after the compiler build produces `zig-out/bin/sa` and before the
canary's pass/fail aggregation:

```
SA_BIN="$repo_root/zig-out/bin/sa" python3 tools/seg105_shape_gate.py
```

The script exits 0 only when every assertion holds, prints `[gate ok]` /
`[gate FAIL]` / `[gate skip]` per check, and is safe to run in parallel with
the other canary steps (it emits into its own `tempfile.TemporaryDirectory`).
Pin the disassembler version constant at the top of the script to the canary
host's `objdump --version`; a version change is itself a gate-assertion change
and requires a new entry in `tools/SEG105-GATE-RECORD.md`. The timing script is
**not** a hard canary gate (it is a smoke check whose verdict is bare-metal
only); run it as an informational step:

```
python3 tools/seg105_ct_timing.py
```

### Amendment conflicts and residual gaps

- The amended IR-marker requirement for wipe is only partly met: this backend
  consumes SA source text and uses dedicated `wipe` op + emitted
  `# SA_WIPE_NONELIDABLE` / `# SA_WIPE_STORE` markers, not an SAB IR node.
  Per-pass conformance is covered by emitter unit tests for each pass tier and
  by the gate's all-off matrix; a true IR node is out of reach without changing
  the frontend IR, recorded as a gap.
- Automatic wipe coverage of all language-controlled exits and register/spill/
  vector scrubbing at hardened exits is **not implemented**. Only explicit
  `wipe` / `CT_VERW_EXIT` sites are covered.
- `verw` is only *claimed* within the pinned `CT_VERW_EXIT` wrapper; the op is
  still spellable standalone. The gate checks the wrapper shape only.
- Both security flags remain off by default; retpoline's +397.69% microbench
  tax bars it from any default profile under the 15% rule. CET's +2.05% is
  within the bar but the original contract keeps it off by default.
- SHSTK: not implemented, not claimed. IBT only.
- No bare-metal timing verdict is claimed; the container measurements are
  reported above in full.

---

## Final cold-cache verification (standing rule)

All six cache surfaces were cleared before the final trust pass:
`.sla-cache` (absent), `~/.cache/sa/frontend` (removed), `.zig-cache` + `zig-out`
(removed, rebuilt cold), per-test `.sa_cache` (none found), demo `.sa_cache`
(none found), with `SLA_NO_FRESHNESS_CACHE=1` exported for the Rust freshness
surface.

Cold-cache results:

```
zig build asm-backend-test --summary all     → 60/60 tests passed, 0 failed
zig build install --prefix /tmp/c105_install -Dllvm=false → rc=0
SLA_NO_FRESHNESS_CACHE=1 SA_BIN=/tmp/c105_install/bin/sa \
  python3 tools/seg105_shape_gate.py          → PASS: all emitted-shape assertions held
python3 tools/seg105_ct_timing.py             → rc=0, |t| <= 4.5 for all four classes
sa build-asm tests/seg105_security_primitives.sa → as/ld/run rc=0
```

Third timing run (cold cache): ct_eq equal mean 548.92 cyc, diff 541.83 cyc,
Welch t=0.0168; cmov fixed 226.14 / secret 56.31, t=1.0068; mask fixed 263.96
/ secret 54.31, t=1.0049. The spread across the three runs (133–549 cyc means)
is itself the honest evidence that this host is noisy and that no bare-metal
constant-time verdict may be drawn here.

Final state: four phases committed on `asmharden-105` (`407a3cd1`, `046a21bd`,
`0745c78b`, `25302079` plus this results update); working tree clean; nothing
pushed (landing is the main session's job).
