# RESULT-SEG83 — AVX2-legal JSON string-scan tail/index tightening

Tree `/media/vdb/cb-seg83-work`, branch `cb-83-strings-scan2`, base
`8ce06e4a` (seg-82 head). No merge, no push, no other tree changed.
Committed files: `src/emit_x86/mod.zig`, the two emitter-test bodies in that
file, `experiments/asm_exp/json_bench/minim/seg83_scan_tail.sa`, its
`verify_seg83_scan_tail.sh`, and this RESULT.

## 1. Change

Two strictly instruction-reducing edits to the two closed scan intrinsics in
`src/emit_x86/mod.zig` (`PTR_SCAN_U8` and `PTR_SCAN_U8_PAIR`):

1. **Masked SSE2 tail.** With 8..15 bytes left, one `movdqu`/`pcmpeqb`/
   `pmovmskb` compare plus a `(1 << remaining) - 1` lane mask replaces up to
   15 iterations of the 1-byte scalar loop. The mask uses `%cl`, `%edx`, and
   `%eax` only, all already scratch. The 1..7-byte scalar path is retained.
2. **Folded hit index.** The old four-instruction
   `movq %rdi,%rdx; subq %r8,%rdx; addq %rax,%rdx; movq %rdx,%rax` becomes
   `subq %r8, %rdi; addq %rdi, %rax`. `%rdi` is dead after the intrinsic
   (the caller reloads every live value from its stack slot), so the copy to
   `%rdx` was redundant.

Nothing else changed. In particular the VEX-256 main loop, the two VEX
byte-broadcasts introduced by seg-82, the legacy-SSE 16-byte loop, and the
`vzeroupper` on the miss path are untouched. No EVEX encoding is introduced;
see the census below.

## 2. Emitted bytes

From the final `dom_asm_strings_1m.s`, pair scan loop
(`sla__scan_string_scanpair_0_vec32` … `_end`):

```
  vpbroadcastb %xmm1, %ymm1        c4 e2 7d 78 c9     VEX
  vpbroadcastb %xmm2, %ymm2        c4 e2 7d 78 d2     VEX
  vpcmpeqb %ymm1, %ymm0, %ymm0     c5 fd 74 c1        VEX
  vpmovmskb %ymm0, %eax            c5 fd d7 c0        VEX
  pcmpeqb %xmm1, %xmm0             66 0f 74 c1        SSE2
  pmovmskb %xmm0, %eax             66 0f d7 c0        SSE2
  shll %cl, %edx                   d3 e2              (1 << n) - 1 mask
  subq %r8, %rdi                   4c 29 c7           folded index
  addq %rdi, %rax                  48 01 f8           folded index
```

The removed sequence `movq %rdi,%rdx / movq %rdx,%rax` (and the redundant
copy) is absent; the new test asserts both the text and these bytes.

## 3. EVEX byte-census (hard constraint)

Measured on the final binaries in `/tmp/seg83-verify/`:

| target | bytes | `0x62` occurrences | EVEX-prefixed disasm lines |
|---|---:|---:|---:|
| pair scan loop region (assembled `.text`) | 188 | **0** | **0** |
| whole `dom_asm_strings_1m` binary | — | — | **0** |

`objdump -d … | grep -E '^[0-9a-f]+:\s+62\s'` returns zero lines for the whole
strings driver. The loop contains no literal `0x62` opcode byte either (the
seg-82 `punpckldq` trap), so the census is zero both as a prefix and as a raw
byte. The only `vzeroupper` in the binary is the retained one on the miss
path. All vector instructions are VEX (`c4`/`c5`) or legacy SSE (`f3 0f`,
`66 0f`). This is AVX2/SSE2-legal; nothing here depends on AVX-512.

## 4. Bench (25027, seg-82 protocol)

Same drivers, same interleaved 5-rep medians of 10 iterations, same four
canonical checksums in every rep. "Before" is this tree at untouched
`8ce06e4a`; "after W1/W2" are two runs of the final tree, each a fresh build
with all cache surfaces cleared. Sonic is the prebuilt
`/tmp/seg82-verify/bin/go_sonic_bench` used by seg-82.

| corpus | before asm | before sonic | before ratio | after W1 asm | after W1 sonic | W1 ratio | after W2 asm | after W2 sonic | W2 ratio |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| objarr_1m | 51.0 | 44.9 | 1.14x | 54.8 | 42.7 | 1.28x | 54.3 | 43.7 | 1.24x |
| objarr_10m | 54.1 | 44.9 | 1.20x | 55.3 | 43.7 | 1.27x | 53.9 | 45.5 | 1.18x |
| deep_1m | 31.4 | 28.9 | 1.09x | 31.8 | 30.0 | 1.06x | 29.6 | 29.1 | 1.02x |
| **strings_1m** | 321.5 | 318.8 | 1.01x | **324.5** | **296.6** | **1.09x** | **316.9** | **313.0** | **1.01x** |

All four corpora are at or above 1.0x in both final windows. Checksums
`336700958`, `31497251390`, `802889824`, `10639211` matched canon in every
rep of every run (`canon_ok=True`). Seg-82's published same-protocol window
had strings at `283.2 / 308.1 = 0.92x`; our untouched-base window in this
session measured `321.5 / 318.8 = 1.01x`, so that 0.92x is largely a
different-noise window rather than a stable 8% deficit.

A controlled interleaved A/B (base seg-82 drivers and new drivers run in the
same five-rep loop against the same sonic binary) gave `new/base` ratios of
1.037/1.010/1.001/1.052 (objarr_1m/objarr_10m/deep/strings) in one window and
1.015/0.995/0.941/0.939 in another. The spread itself is the finding: the
change is at the noise floor, not a step function.

## 5. Honest account of what did **not** improve

* The strings ratio is **not robustly above 1.0x**. Two final protocol
  windows give 1.09x and 1.01x; earlier exploratory windows of this same
  work gave values down to ~0.998x. The margin is smaller than the
  run-to-run variance of sonic on this shared host (strings sonic samples
  262–318 MB/s across sessions). I did not tune the bench or the driver to
  flatter the number.
* Two more aggressive variants were built and rejected because the
  interleaved A/B did not support them: memory-operand `vpbroadcastb` from
  the needle stack slots (saves four instructions/call but measured slower),
  and converting the 16-byte loop to VEX-128 plus dropping `vzeroupper`
  (measured 2–6% slower on objarr/deep). Only the two edits in §1 survived.
* No corpus shows a *consistent* regression from the committed change; the
  two final windows keep all four at or above parity. The single worst
  interleaved A/B cell (strings `new/base = 0.939`) is reported above rather
  than omitted.

## 6. Why the remaining gap is not in the scan intrinsic

A scan-only microbenchmark of the emitted `sla__scan_string`
(`/tmp/seg83-verify/micro/harness.c` calling the extracted function directly)
measured:

| corpus | per `scan_string` call |
|---|---:|
| real `strings_1m.json` (many `\u`/`\n` escapes) | ~172 ns |
| synthetic escape-free 1 MB string array | ~19 ns |

So roughly **150 ns of the ~172 ns per call is the generated SLA escape and
surrogate handling** (`read_hex4`, `utf8_len`, and the frame traffic around
them), not `PTR_SCAN_U8_PAIR`. The intrinsic contributes of the order of
10–20 ns. The corpus has 24,003 strings but 52,843 backslashes; 56% of the
38,539 scan passes find their needle within 8 bytes and 86% within 32, so
wider/dual-accumulator vectors and a faster tail have little to act on.
Closing a real sonic deficit therefore requires changing the generated
escape handler, which is outside the permitted `PTR_SCAN_U8`/`PAIR` sequence
redesign. The best ratio achieved with legal encodings here is **1.09x**;
the stable state is parity within noise, and the AVX2-only 25024 re-run is
the decisive check.

## 7. Tests and corpus regression

`zig test src/emit_x86/mod.zig`: **36/36 before, 37/37 after**. The two
existing scan tests were extended to assert the masked tail and folded
index. The new test
`emits PTR_SCAN_U8_PAIR masked SSE2 tail and 2-instruction hit index with no
EVEX prefix` fails on the untouched base emitter (`36 passed; 1 failed`,
at `cmpq $8, %rcx`) and passes after the change; it assembles the emitted
loop and asserts zero `0x62` bytes plus the specific VEX/SSE2/index bytes in
§2. `zig build asm-backend-test` also passes.

`experiments/asm_exp/json_bench/minim/seg83_scan_tail.sa` prints five u64
indices covering a masked-tail hit at lane 5, a second-needle hit, a hit in
the second 32-byte block (index folding), the single-byte form and the miss:
`5, 8, 32, 25, 10`. `verify_seg83_scan_tail.sh <sa> [workdir]` builds it with
`sa build-asm --asm-driver=system` and checks the raw bytes. It produces the
same five indices on the untouched base emitter, i.e. the change preserves
behaviour; the byte-level test above is the fail-before/pass-after evidence
for the emitted sequence.

## 8. Cache discipline

Before every build/bench: removed tree `.sla-cache`, `.sa_cache`,
`.zig-cache` (and `zig-out` on rebuild), all nested `.sla-cache`/`.sa_cache`,
and `~/.cache/sa/frontend` for the active HOME (`/tmp/seg83-verify/home`),
and exported `SLA_NO_FRESHNESS_CACHE=1`. Host `sa` was built with
`env -u SA_PLUGIN_DEV zig build`; the drivers were built with
`sa build-asm --asm-driver=system`. No `sla` subcommand was used, so
`SA_PLUGIN_DEV=1` was not required. The SLA frontend/plugin was not rebuilt:
only the host emitter changed, and the bench inputs are pre-generated `.sa`
files, so no stale `.so` can affect the result.

Raw outputs are outside the tree under `/tmp/seg83-verify/` and are not part
of the commit.
