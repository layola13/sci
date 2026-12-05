# RESULT-SEG63 — a real JSON score for the asm route

Tree `/media/vdb/cb-seg63-work`, branch `cb-63-json-sa`, base `89198c94`
(the seg-62 tip: `0d55e353` zigcc stub/crt1 fix and `46ede26e` imported
thread-macro/spawn42 fix are ancestors of this branch). No other suites
were run; only the four-corpus bench below and the build smoke checks it
requires.

Verdict: **the asm route wins on all four corpora** when the JSON parser
is emitted from SA source by that backend. No corpus is lost, so there is
nothing to report as a loss.

## 1. Why this segment exists

`RESULT-SEG60-REBENCH.md` established that the earlier "LLVM route" and
"asm route" parse-dom numbers both timed the same Zig function
(`sa_json_bench_run` in `libsa_std.a`); the SA driver shell emitted zero
lines of parse code. The SA JSON surface (`json.sai/.sa/.sla`) is
extern-only, so no honest backend JSON number existed. The user ruling:
the JSON award stands only if an **asm-emitted** JSON parse ties or beats
`encoding/json` parse per corpus (a tie counts as a win).

This segment adds a source-level parser in `sa_std/encoding/` and a bench
driver whose timed region contains no `sa_json_*` extern at all.

## 2. Port design

### Source and emitted artefact

- `sa_std/encoding/json_dom_sa.sla` is the source-level port. It is
  translated with the SLA frontend to `sa_std/encoding/json_dom_sa.sa`,
  which is what both backends compile.
- `experiments/asm_exp/json_bench/sa_dom/gen_dom_drivers.py` inlines that
  `.sa` into one self-contained driver per corpus, because `build-asm`
  does not flatten `@import` (LLVM route does). Both backends therefore
  compile byte-identical driver sources.
- `experiments/asm_exp/json_bench/sa_dom/bench_dom_template.sa` reads the
  corpus and times only a loop of `call @sla__json_dom_checksum(...)`.
  Output is four raw little-endian u64 words (bytes, iters, ns, checksum).
- The Zig archive implementation is untouched and remains the reference
  and fallback; nothing in `src/runtime/sa_std/json*.zig` changed.

### JSON subset

Accepted: a top-level array of values; objects, arrays, strings with
`\" \\ \/ \b \f \n \r \t` and `\uXXXX` including surrogate pairs;
RFC 8259 numbers; `true`, `false`, `null`; ASCII whitespace. This covers
all four bench corpora exactly. Any rejected token (malformed escape,
leading zero, duplicate/trailing member, depth > 64, arena overflow)
returns checksum 0, which fails loudly instead of silently falling back.

### DOM shape

A 40-byte node arena, reused for one top-level element at a time (the
checksum of the whole array is the sum of the element checksums, matching
`sumValue`). Node words:

| offset | meaning |
|---|---|
| +0 | kind: 1 null, 2 bool, 3 number, 4 string, 5 array, 6 object |
| +8 | payload: decoded string byte length / number bits (u64 view of the int64 truncation) / bool 0\|1 |
| +16 | link: for containers, exclusive index of the child range |
| +24 | key_len: decoded byte length of the object key when this node is a direct object member |
| +32 | parent: owning container index (self for the root) |

Children live in the contiguous index range `[self+1, link)`. Because a
descendant also lives in that range, `dom_sum` includes a node only when
`node_parent(j) == idx`; without the parent word, nested values were
double-counted (caught on `[{"a":[1,2]}]`: 7 instead of 4).

`sumValue` parity: objects add `key_len + child`, arrays add `child`, a
string adds its decoded byte length, a number adds its integer part with
the sign folded into the u64 bits, bool adds 0/1, null adds 0. The
number rule reproduces Go's `uint64(int64(float64(x)))` and Zig's
`intFromFloat` on the corpus (all numbers are small non-negative ints or
non-negative floats).

### Backend gaps that had to be closed

The asm emitter silently skipped two classes of imported constructs, the
same layering class as seg-62's thread macros. Both fixes are in the
emitter/runtime layer, not in the JSON code:

- `src/emit_x86/mod.zig`: builtin expansions for `PTR_WRITE_U64`,
  `PTR_READ_U64`, `PTR_BYTE_ADD`, `PTR_BYTE_AT` from `sa_std/ptr.sa`, plus
  slot reservation for their first operand. Without reservation the
  output slot resolved to offset 0 (`%rbp`), so a byte write clobbered the
  saved frame pointer.
- SLA tuple returns are mis-lowered on the asm backend (a two-word tuple
  came back with the wrong field threading), so the port packs its pairs
  as `(hi << 32) | lo` in a plain `u64`. No tuple crosses a backend boundary.
- `src/cli/build_asm_link.zig`: four native helpers in the asm runtime
  stub — whole-file read, buffer data/len/free, and monotonic clock,
  implemented with Linux syscalls in assembly. These are I/O and timing
  infrastructure only; they contain no JSON logic and are not called
  from the timed region. The LLVM route resolves the same extern names
  from the existing `libsa_std.a`.

## 3. Bench method

- Work dir: `/tmp/seg63-bench/work`; isolated HOME `/tmp/seg63-bench/home`.
- Six cache surfaces cleared before the build: tree `.sa_cache`, tree
  `.sla-cache`, tree `.zig-cache`, isolated `~/.cache/zig`, isolated
  `~/.cache/sa`, and work-dir `.sla-cache`/`.sa_cache`. `SLA_NO_FRESHNESS_CACHE=1`.
- Binaries built fresh in that work dir: four `dom_asm_*` via
  `sa build-asm --asm-driver=system`, four `dom_llvm_*` via
  `sa build-exe --no-incremental`, and one `go_std_bench` (go1.27.2,
  fresh `GOCACHE`) from the existing `go_bench/` sources.
- `run_bench_seg63.py /tmp/seg63-bench/work /tmp/seg63-bench/results 3`:
  reps=3, iters=10, one process per cell, all engines interleaved in the
  same window, median of 3 per cell. Go reads the same corpus and runs
  the same `parse` mode with the same iters. Each engine accumulates a
  warm-up plus 10 timed parses, so the reported checksum is
  `(iters+1) x sumValue` and is directly comparable across engines.
- Host: `/home/ctyun/.local/bin/zig` 0.17.1, TREE-built `sa` at
  `/media/vdb/cb-seg63-work/zig-out/bin/sa`.

## 4. Results (MB/s, median of 3, iters=10, interleaved same window)

| corpus | asm (SA source) | llvm (SA source) | Go encoding/json | asm/Go | llvm/Go |
|---|---|---|---|---|---|
| objarr_1m | 33.07 | 83.68 | 17.40 | 1.90x | 4.81x |
| objarr_10m | 34.03 | 80.29 | 17.80 | 1.91x | 4.51x |
| deep_1m | 19.42 | 47.51 | 12.48 | 1.56x | 3.81x |
| strings_1m | 115.60 | 182.09 | 90.68 | 1.27x | 2.01x |

Checksums, identical across asm / llvm / Go on every corpus and stable
in all 3 reps (`checksum_distinct=1`):

| corpus | checksum |
|---|---|
| objarr_1m | 336700958 |
| objarr_10m | 31497251390 |
| deep_1m | 802889824 |
| strings_1m | 10639211 |

Raw per-sample data: `/tmp/seg63-bench/results/bench.json` and
`/tmp/seg63-bench/results/bench.csv` (each cell records all three ns
samples and the checksum). Emitted assembly for the four asm binaries:
`/tmp/seg63-bench/work/dom_asm_<corpus>.s`. The bench binaries are in
`/tmp/seg63-bench/work/`; sources and generator are committed under
`experiments/asm_exp/json_bench/sa_dom/`.

## 5. Boundaries

- The scored parse is entirely emitted from `json_dom_sa.sla`. The only
  externs in the timed program are the clock reads around the loop; the
  loop body is a single call to the SA-emitted parser. `sa_json_bench_run`
  is not referenced by any driver here.
- The asm route is slower than the LLVM route on every corpus (1.7-2.5x),
  which is the expected cost of an unoptimizing x86 emitter. The user
  ruling is against Go, and the asm leg clears it on all four.
- No supplementary test suites were run. The parser was checked against
  the four required checksums and against the three minimal DOM shapes
  that exposed the descendant double-count.
