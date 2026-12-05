# RESULT-SEG71 — DEF-ASM-OPT-BASIC-DOUBLE-PERCENT (CLAIMS xcv)

Tree: `/media/vdb/cb-seg71-work`, branch `cb-71-peephole-pct`, base
`main` `5dfcaa76`. Only this tree/branch was written to; no merge, no push.

## Defect and fix

`src/emit_x86/peephole.zig:185` rebuilt the store→load forwarded line as

```zig
std.fmt.bufPrint(&self.rewrite, "    movq %{s}, %{s}\n", .{ st.reg, ld.reg })
```

but `parseMovRegToMem` / `parseMovMemToReg` return operands that **already
carry their `%` sigil** (they reject operands whose first byte is not `%`).
The format string added a second one, so `--asm-opt=basic` emitted lines like
`movq %%rax, %%r10` and GNU `as` rejected them.

Fix: emit the operands verbatim (`"    movq {s}, {s}\n"`).

Audit of the whole `src/emit_x86/` directory: line 185 was the only site with
this pattern. The other `%{s}` sites in `src/emit_x86/mod.zig` (lines 794,
798, 800, 808, 810, 812, 816, 818, 899, 901, 1409) all pass **bare** register
names (`"rax"`, `"rdi"`, `"r10"`, `argregs[i]`, …) and must keep the literal
`%`. No other rewrite site in `emit_x86` re-emits a parsed register operand.

Regression test: `test "store-load forward emits a single-percent
register-to-register mov"` in `src/emit_x86/peephole.zig`. It drives a real
`Filter` (store `%rcx,-8(%rbp)` then load `-8(%rbp),%rax`) and asserts the
forwarded line is `movq %rcx, %rax`. Verified to fail on a scratch copy with
the old format string (`movq %%rcx, %%rax`) and to pass on the fixed file.

## Environment

- zig `/home/ctyun/.local/bin/zig` 0.17.1; `zig build` rc=0.
- Canary sources `/media/vdb/canary-kit/{hello,spawn42}.sa`.
- JSON drivers `experiments/asm_exp/json_bench/sa_dom/bench_dom_*.sa`.
- `SA_STD_DIR=/media/vdb/landing-sci`, isolated HOME, work dir
  `/tmp/seg71-repro/work` (asm) and `/tmp/seg71-repro/json` (JSON).
- All builds: `sa build-asm --asm-driver=system --asm-opt=<tier>`; every
  binary was assembled, linked and executed.

## Before the fix

Unfixed compiler, named canary:

```
$ sa build-asm --asm-driver=system --asm-opt=basic spawn42.sa -o spawn42_basic
error[asm-link]: as failed as --64 -o spawn42_basic.s.o spawn42_basic.s
spawn42_basic.s: Assembler messages:
spawn42_basic.s:38: 错误： bad register name `%%rax'
spawn42_basic.s:43: 错误： bad register name `%%rax'
spawn42_basic.s:79: 错误： bad register name `%%rax'
spawn42_basic.s:90: 错误： bad register name `%%rax'
build_rc=1
```

The emitted stream contained four double-percent lines (`movq %%rax, %%r10`,
`movq %%rax, %%rdi`, …). The same source with `--asm-opt=off` built and ran
fine, isolating the failure to the basic-tier store→load rewrite.

## After the fix

### hello / spawn42 (asm route, both tiers)

| program | off lines | basic lines | basic stdout | off stdout | `%%` in .s |
|---|---|---|---|---|---|
| hello | 139 | 136 | `hello=42` | `hello=42` | 0 |
| spawn42 | 348 | 333 | `spawn42=42` | `spawn42=42` | 0 |

All four builds rc=0, all four runs rc=0, off/basic stdout byte-identical.
The 139→136 and 348→333 reductions match VERIFY-F exactly.

### Four JSON bench drivers (asm route, basic enabled)

Each driver was built with both tiers, linked, run, and its 32-byte output
decoded (`bytes, iters, ns, checksum` as little-endian u64). Checksums are
identical across tiers and to the required values:

| corpus | checksum (off = basic) | required |
|---|---|---|
| objarr_1m | 336700958 | 336700958 |
| objarr_10m | 31497251390 | 31497251390 |
| deep_1m | 802889824 | 802889824 |
| strings_1m | 10639211 | 10639211 |

All eight builds rc=0, all eight runs rc=0, zero `%%` in the emitted `.s`.

Emitted line counts (off → basic):

- Committed drivers on this base (post-seg-65 SWAR parser): each
  **6069 → 5178** (891-line reduction).
- VERIFY-F's reference drivers (pre-seg-65 parser, recovered from
  `6f1e9493:sa_std/encoding/json_dom_sa.sa` and regenerated with the
  checked-in template): each **4915 → 4284** (631-line reduction), reproduced
  exactly on the fixed compiler. Their checksum is also 336700958 on both
  tiers.

The two count sets differ only because seg-65 enlarged the inlined parser;
the fix itself is line-count neutral (it changes one operand's spelling, not
the number of emitted lines), so both reductions are preserved.

## Verification commands / results

- `zig test src/emit_x86/peephole.zig` — 1/1 passed.
- Scratch copy with old `%{s}` string — 0 passed, 1 failed (catches the bug).
- `zig build asm-backend-test` — rc=0.
- `zig build` — rc=0 (only the pre-existing skipped wasm cache prewarm note).

## Boundaries

- The code change is one format string plus one regression test in
  `src/emit_x86/peephole.zig`. No behavioural change to the `off` tier.
- No merge, no push, no other tree touched. Repro artefacts live under
  `/tmp/seg71-repro/`, outside the repository.
- DebugAllocator leak traces emitted by the debug-built `sa` on link paths
  are pre-existing and do not affect rc, stdout or the emitted assembly.
