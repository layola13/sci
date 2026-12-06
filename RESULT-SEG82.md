# RESULT-SEG82 — VEX-encodable broadcast for PTR_SCAN_U8_PAIR

Tree `/media/vdb/cb-seg82-work`, branch `cb-82-broadcast-vex`, base
`0402d0de` (seg-78 head). No merge, no push, no other tree changed.
Only `src/emit_x86/mod.zig` and this RESULT are committed. The defect is the
seg-78/seg-79 `vpbroadcastb %r9d, %ymm` GPR->YMM form: GNU as and LLVM IAS
both encode it as EVEX (`62 ...`), which needs AVX-512BW; on the AVX2-only
25024 host the four JSON bench drivers die with SIGILL.

## 1. Fix

`src/emit_x86/mod.zig:1884` (PTR_SCAN_U8) and `:1953-1954`
(PTR_SCAN_U8_PAIR) now broadcast with a VEX-encodable pair:

```
vmovd %r9d, %xmm1        ; GPR -> xmm, VEX
vpbroadcastb %xmm1, %ymm1 ; xmm -> ymm, VEX (AVX2)
```

The old `movd` + `punpcklbw/lwd/dq/qdq` chain is removed. That is not just
cosmetic: `punpckldq %xmm2, %xmm2` assembles to `66 0f 62 d2`, so keeping it
would leave a literal `0x62` byte inside the scan loop even after the EVEX
prefix is gone. After this change the loop contains **no** `0x62` byte at all.

## 2. Emitted bytes, before and after

Measured by emitting `minim_pair.sa` with `asm_emit_cli.zig`, assembling with
GNU as 2.42 and disassembling with objdump.

Old (seg-78 base, pair scan):

```
  be: 62 d2 7d 28 7a c9   vpbroadcastb %r9d,%ymm1     <-- EVEX prefix 0x62
  c4: 62 d2 7d 28 7a d2   vpbroadcastb %r10d,%ymm2    <-- EVEX prefix 0x62
```

(the single-byte PTR_SCAN_U8 path emitted the same `62 d2 7d 28 7a c9` GPR
form from `vpbroadcastb %r9d, %ymm1`.)

New (this fix, pair scan):

```
  94: c4 c1 79 6e c9      vmovd %r9d,%xmm1
  99: c4 e2 7d 78 c9      vpbroadcastb %xmm1,%ymm1    <-- VEX prefix 0xc4
  9e: c4 c1 79 6e d2      vmovd %r10d,%xmm2
  a3: c4 e2 7d 78 d2      vpbroadcastb %xmm2,%ymm2    <-- VEX prefix 0xc4
```

New (single-byte PTR_SCAN_U8 path):

```
  74: c4 c1 79 6e c9      vmovd %r9d,%xmm1
  79: c4 e2 7d 78 c9      vpbroadcastb %xmm1,%ymm1
```

Objdump evidence — pair scan loop (`main_scanpair_0_vec32` through
`main_scanpair_0_end`) and single scan loop (`main_scan_0_vec32` through
`main_scan_0_end`):

```
  ae: c5 fe 6f 07          vmovdqu (%rdi),%ymm0
  b2: c5 fd 6f d8          vmovdqa %ymm0,%ymm3
  b6: c5 fd 74 c1          vpcmpeqb %ymm1,%ymm0,%ymm0
  ba: c5 e5 74 da          vpcmpeqb %ymm2,%ymm3,%ymm3
  be: c5 fd eb c3          vpor %ymm3,%ymm0,%ymm0
  c2: c5 fd d7 c0          vpmovmskb %ymm0,%eax
  ...
 12f: c5 f8 77             vzeroupper
```

Byte census of the scanned loop region (all instruction bytes from the first
broadcast through the end label): **0 occurrences of `0x62`** in both loops.
All vector instructions are VEX (`c4`/`c5`) or legacy SSE (`f3 0f`/`66 0f`).
The rebuilt whole bench binary `/tmp/seg82-verify/bin/dom_asm_strings_1m`
likewise has 0 EVEX broadcasts; the corresponding seg-78 binary in
`/media/vdb/cb-seg78-work/tmp_seg78/after/dom_asm_strings_1m` has exactly 2
(`62 d2 7d 28 7a c9` and `62 d2 7d 28 7a d2`).

## 3. Audit of every seg-78/seg-79 AVX2-intended path

| path | where | encodings found | action |
|---|---|---|---|
| `PTR_SCAN_U8` | present at base (`:1861`) | GPR->YMM `vpbroadcastb` = EVEX; `punpckldq` carries 0x62 opcode byte | fixed to `vmovd` + xmm->ymm VEX, punpck chain removed |
| `PTR_SCAN_U8_PAIR` | present at base (`:1928`) | two GPR->YMM `vpbroadcastb` = EVEX; punpck chain with 0x62 opcode byte | fixed to two `vmovd` + xmm->ymm VEX, punpck chain removed |
| `PTR_SKIP_WS` | **not at base** — seg-79 commit `b702ca83` (branch `cb-79-json-objarr`), audited from its emitter diff | scalar byte loop only: `cmpq`, `movzbl`, `je`, `incq`, `decq`, `jmp`; no vector or EVEX-only encoding | none needed |
| `PTR_WRITE_NODE` | **not at base** — same seg-79 commit, audited from its emitter diff | scalar only: `leaq`, `shlq`, `addq`, five `movq` stores; no vector or EVEX-only encoding | none needed |
| seg-79 `PTR_SCAN_U8_PAIR` | same seg-79 commit (SSE2-only variant) | legacy `movd`/`punpck*`/`pcmpeqb`/`por`/`pmovmskb`; no EVEX-only encoding (`punpckldq`'s 0x62 is an opcode byte, not a prefix) | none needed in seg-79 tree; ours removes the punpck chain anyway |

No other EVEX/AVX-512-only mnemonic (`%zmm`, `kmov`, `vpternlog*`,
`vmovdqa64`, etc.) exists in `src/emit_x86/mod.zig` or in the seg-79 emitter
diff. The audit found exactly the two defects fixed above.

## 4. Regression tests

`zig test src/emit_x86/mod.zig`: **35/35 before, 36/36 after**. New test:
`emits PTR_SCAN_U8_PAIR broadcast as VEX-encoded bytes with no EVEX prefix`
(`:3821`). It asserts the emitted text uses xmm sources, then assembles the
emitted broadcast lines and asserts the `.text` bytes contain no `0x62` and
do contain `c4 e2 7d 78 c9` / `c4 e2 7d 78 d2`.

Fail-before (test body added to the untouched base emitter):
`35 passed; 0 skipped; 1 failed`, failing at the first
`vpbroadcastb %xmm1, %ymm1` expectation with `TestUnexpectedResult`.
Pass-after: `All 36 tests passed`. `zig build asm-backend-test` also passes.

Test name set before (35):

```
test ", "
test "emits a minimal integer program"
test "emits a multi-function chain with independent frames"
test "emits atomic min/max as a locked cmpxchg retry loop"
test "emits atomic stores, locked RMW and two-result cmpxchg"
test "emits borrow of locals and global const symbols"
test "emits br_null with null target first"
test "emits f64 ops through xmm registers"
test "emits fallible wire aggregate and ? payload unwrap"
test "emits fpext as a float-domain widen"
test "emits fptrunc rounding and all fcmp predicates"
test "emits indirect calls through a function-pointer slot"
test "emits InstKind.assign single-operand copies"
test "emits logical and arithmetic right shifts"
test "emits nested loops with distinct function-scoped label pairs"
test "emits panic(code) as a direct exit syscall"
test "emits pointer, take and cast forms"
test "emits PTR_SCAN_U8 builtin as a vector scan with per-site labels"
test "emits PTR_SCAN_U8_PAIR builtin as one vector scan with per-site labels"
test "emits recursive self-call with function-scoped branch labels"
test "emits sitofp f32 with float32 rounding"
test "emits string Slice macros from rosetta 15"
test "emits the full integer op and comparison families"
test "emits uitofp with high-bit handling"
test "emits vtable @const as a rodata function-pointer array"
test "emits width-aware f32 bitcasts"
test "emits width-correct narrow stores and signed/unsigned loads"
test "expands hygiene macros and dereferences heap pointer targets"
test "ignores EXPAND macro-prefix calls but reserves their dest slot"
test "ignores !tmp release and bare ^tmp move markers"
test "parses full-width u64 immediates"
test "quoted name"
test "stack_alloc reserves the declared size and array offsets stay below rbp"
test "stripComment keeps // inside string literals and strips real comments"
test "treats % registers as slots and strips % from symbol addresses"
```

Test name set after (36) = the above plus exactly one addition, no removals:

```
+ test "emits PTR_SCAN_U8_PAIR broadcast as VEX-encoded bytes with no EVEX prefix"
```

## 5. Corpus regression (minim SLA program)

`/tmp/seg82-verify/minim_pair.sa` calls
`EXPAND PTR_SCAN_U8_PAIR out, &DATA, 34, 92, 19` on
`utf8:"abcdefg\"hijklmnop"` and prints an eight-byte index.

* Before: emitted code contains the two EVEX broadcasts
  (`62 d2 7d 28 7a c9`, `62 d2 7d 28 7a d2`) — it would SIGILL on 25024.
* After: emitted code contains the VEX broadcasts (`c4 e2 7d 78 c9`,
  `c4 e2 7d 78 d2`); `sa build-asm --asm-driver=system` built and ran it,
  printing `07 00 00 00 00 00 00 00` (the quote's index), correct.

A single-byte control `/tmp/seg82-verify/minim_single.sa` prints `12` for
`PTR_SCAN_U8` finding `m`, also with zero 0x62 bytes in its loop.

## 6. Bench honesty check (25027, this tree)

Rebuilt from this tree with `zig-out/bin/sa` (zig 0.17.1), prebuilt sonic
baseline `/tmp/muse-seg70-verify/bin/go_sonic_bench`, same interleaved
seg-70/seg-78 driver (5 reps, 10 iterations, medians) and all four canonical
checksums. Raw output: `/tmp/seg82-verify/bench_raw.csv`.

| corpus | asm (MB/s) | sonic (MB/s) | asm/sonic |
|---|---:|---:|---:|
| objarr_1m | 54.4 | 42.1 | 1.29x |
| objarr_10m | 54.1 | 44.0 | 1.23x |
| deep_1m | 29.3 | 28.8 | 1.02x |
| **strings_1m** | **283.2** | **308.1** | **0.92x** |

**strings_1m ratio: 0.92x** (283.2 / 308.1). This is below 1.0 and below
seg-78's 1.02x from a noisier window; reported as measured. The VEX form was
not retained or altered to improve this number. Checksums for all four
corpora matched canon in every rep (`canon_ok=True`). This host's absolute
throughputs are much higher than seg-78's window (e.g. strings asm 283 vs
105 MB/s), so only the same-window sonic ratio is comparable.

## 7. Cache discipline

Before every build/verification run: removed tree `.sla-cache`, `.sa_cache`,
`.zig-cache` and all nested `.sla-cache`/`.sa_cache`; removed
`~/.cache/sa/frontend` for the active HOMEs (`/tmp/seg82-verify/home` and
`/tmp/muse-seg65-home`); exported `SLA_NO_FRESHNESS_CACHE=1`. The bench was
run in the same isolated HOME as seg-78. The SLA frontend/plugin was **not**
rebuilt (only the emitter in the host `sa` binary changed, and the bench
drivers are pre-generated `.sa` inputs), so no plugin reinstall was due and
no stale `.so` could affect the result; the change is verified in the
rebuilt `zig-out/bin/sa` output and in the rebuilt driver binaries by
objdump (VEX `c4 e2 7d 78` present, EVEX `62 d2 7d 28` absent).

Artifacts are outside the tree under `/tmp/seg82-verify/` and are not part
of the commit.
