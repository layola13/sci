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
