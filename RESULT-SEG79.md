# RESULT-SEG79 — asm-route JSON objarr_10m, stage two

Tree `/media/vdb/cb-seg79-work`, branch `cb-79-json-objarr`, base `014568cd`
(seg-72). No merge, no push, no other tree touched. SAB encoding/decoding and
every `src/sab*` path are untouched. The timed path is the SA-source parser,
built by the existing seg-65/seg-70 driver and harness.

## 1. Profile (measured before any code change)

Toolchain: this tree's `zig-out/bin/sa` built with zig 0.17.1. Drivers:
`experiments/asm_exp/json_bench/sa_dom/bench_dom_*.sa`, built with
`sa build-asm --asm-driver=system` (asm) and `sa build-exe --no-incremental`
(LLVM). Harness: copy of `/tmp/muse-seg70-verify/seg70-run.py` (via
`seg78-run.py`), with only its `BIN` path read from the environment; corpus
list, 5 interleaved reps, engine order, warm-up, 10 iterations,
`SLA_NO_FRESHNESS_CACHE=1` and median computation unchanged. Raw CSVs are in
`tmp_seg79/results/` (untracked).

Baseline on this host, interleaved medians of 5 (MB/s):

| corpus | asm | sonic | ratio | checksum |
|---|---:|---:|---:|---:|
| objarr_1m | 12.7 | 12.6 | 1.01x | 336700958 |
| objarr_10m | 13.3 | 12.6 | 1.06x | 31497251390 |
| deep_1m | 8.3 | 9.1 | 0.91x | 802889824 |
| strings_1m | 49.4 | 119.4 | 0.41x | 10639211 |

(The main-session window is quieter and reports 1.17x / 0.78x / 1.34x /
0.48x. This shared host has load 3–16 and sonic's JIT timings move between
windows; all before/after comparisons below are adjacent same-window pairs.)

### Shape scaling — allocation/growth/realloc ruled out

Same driver and timing method on prefixes of `objarr_10m.json`:

| objects | bytes | ns / 10 iterations | MB/s |
|---:|---:|---:|---:|
| 1,000 | 129,605 | 93,591,128 | 13.85 |
| 7,680 | 1,009,501 | 781,506,709 | 12.92 |
| 20,000 | 2,641,306 | 1,904,751,194 | 13.87 |
| 50,000 | 6,619,943 | 4,993,677,664 | 13.26 |
| 75,520 | 10,003,988 | 7,413,322,328 | 13.49 |

Throughput is flat from 1k to 10m objects: there is no superlinear cost, and
the 1 MB arena is allocated once outside the timed region and reused per top
-level element. Allocation, growth, reallocation and bounds checks are ruled
out (the emitted loads are plain `movzbl`/`movq`, with no length checks).

### Differential phase profile

One phase at a time was stubbed in a copy of the generated parser, rebuilt
with the same driver, 10 iterations, median of 5 (objarr_10m, ns):

| variant | ns | saved | share |
|---|---:|---:|---:|
| base | 7,480,211,629 | — | — |
| no `skip_ws` | 5,891,348,236 | 1,588,863,393 | **21.2%** |
| no `put_node` | 6,015,478,116 | 1,464,733,513 | 19.6% * |
| no `dom_sum` | 6,377,752,025 | 1,102,459,604 | 14.7% |
| no `put_link` | 6,597,020,201 | 883,191,428 | 11.8% * |

The `put_node` / `put_link` stubs also empty the DOM, so their numbers include
the `dom_sum` walk that then stops early; they are upper bounds. The
`skip_ws` stub preserves the parse flow and the exact checksum, so its number
is the trustworthy single-phase cost. On objarr_1m the same stub saves
132 ms of 719 ms (18.4%). Per-byte `skip_ws` cost is 0.159 ns/B (10 MB) versus
0.131 ns/B (1 MB) — the only measured phase whose cost grows with the shape.

Static census of the emitted `dom_asm_objarr_10m.s`: 4,824 instructions,
2,927 `movq`, 1,016 frame-slot loads, 1,225 slot stores, 414
`movq $C,%rax; movq %rax,-N(%rbp)` constant-store pairs, 450
`movq $0,%rcx; addq %rcx,%rax` zero-copy sequences. `skip_ws`'s first-byte
check alone is ~106 emitted instructions for one byte load and four compares;
its SWAR loop body is 222 instructions.

### Single top cost, named before changing code

**Per-object `skip_ws` overhead on the asm route** — the unoptimising emitter
lowers this tiny whitespace check into a call plus roughly one hundred
stack-slot round-trip instructions, for what is one byte load and four
compares on these corpora. It is the largest single measured phase (21.2% of
the timed region) and the only phase whose per-byte cost grows from the 1 MB
to the 10 MB shape. Bounds checks and allocation/growth are not present in
the measurements.

## 2. Layer changed

The cost is in the **asm emitter's lowering of closed pointer builtins**, not
in driver wiring, not in whether the parser runs. The fix therefore adds
register-only asm faces for the hot builtins at that layer, with portable
macro bodies for the other backends; the parser calls the same builtins.

1. `src/emit_x86/mod.zig` — `EXPAND PTR_SKIP_WS`, `EXPAND PTR_WRITE_NODE` and
   `EXPAND PTR_SCAN_U8_PAIR` added to the closed builtin set
   (`collectVarNames`, `emitFunctionBody`):
   * `PTR_SKIP_WS` lowers to a register-only byte loop (`rdi` base, `rax`
     index, `r10` length) with per-site labels; four whitespace bytes are ORed
     (`je next` chain), a non-whitespace byte ends the scan;
   * `PTR_WRITE_NODE` lowers to one `idx*40` base computation and five stores
     at offsets 0/8/16/24/32;
   * `PTR_SCAN_U8_PAIR` lowers to a register-only SSE2 `pcmpeqb`/`pmovmskb`
     scan that finds quote-or-backslash in one 16-byte pass, with a scalar
     tail and per-site labels. No `repne scasb`: seg-78 measured it 5x slower
     on this Skylake host.
2. `sa_std/core/ptr/ptr.sa` — portable scalar/word-at-a-time fallback bodies
   for the three builtins, so LLVM/JS/C keep working and the contract is
   identical on every backend.
3. `sa_std/encoding/json_dom_sa.sla` — `skip_ws`, `put_node` and `scan_string`
   now call those builtins. The generated `json_dom_sa.sa` and the four
   inlined `bench_dom_*.sa` drivers were regenerated from the source.

After fixing the named top cost, a second differential pass showed node
writes and the string scan as the remaining costs on the same layer; the same
closed-builtin mechanism was applied to them. No change to any SAB path, no
extern added, no workaround at the driver/timing layer.

## 3. Before/after ratios (interleaved medians of 5, adjacent windows)

`before` binaries were built from the untouched base source with the same
toolchain; `after` binaries from the changed source. Full raw CSVs:
`tmp_seg79/results/before3_final.csv` and `tmp_seg79/results/after3_final.csv`.

| corpus | before asm | before sonic | before ratio | after asm | after sonic | after ratio | gain |
|---|---:|---:|---:|---:|---:|---:|---:|
| objarr_1m | 12.7 | 12.6 | 1.01x | 17.7 | 12.5 | **1.42x** | 1.39x |
| objarr_10m | 13.3 | 12.5 | 1.06x | 19.2 | 12.5 | **1.54x** | 1.44x |
| deep_1m | 8.2 | 8.3 | 0.99x | 10.2 | 8.2 | **1.24x** | 1.24x |
| strings_1m | 50.1 | 101.1 | 0.50x | 104.1 | 105.6 | **0.99x** | 1.98x |

All four checksums are correct in every rep on both routes:
`objarr_1m` 336700958, `objarr_10m` 31497251390, `deep_1m` 802889824,
`strings_1m` 10639211 (`canon_ok=True` in all CSVs). No corpus regressed:
each asm throughput increases. Relative to the main-session reference ratios
(1.17x / 0.78x / 1.34x / 0.48x), the measured gains project to about
1.63x / 1.13x / 1.66x / 0.95x.

LLVM route, same drivers and windows (MB/s): objarr_1m 32.9 → 34.9,
objarr_10m 31.4 → 35.5, deep_1m 17.4 → 17.2, strings_1m 109.0 → 117.7 —
neutral-to-faster, checksums unchanged.

## 4. Regression coverage

`zig test src/emit_x86/mod.zig`: **36/36** pass. `zig build asm-backend-test`:
**36/36** pass. Three new tests were appended:

* `emits PTR_SKIP_WS builtin as a register-only loop with per-site labels`
* `emits PTR_WRITE_NODE builtin as one base computation and five stores`
* `emits PTR_SCAN_U8_PAIR builtin as one vector scan with per-site labels`

With only the test bodies added to the base emitter, all three fail
(`33 passed; 3 failed`); with the change they pass. No other test name was
added or removed.

The four corpora contain no structural whitespace, so a correctness shape
was checked explicitly: a JSON file with leading/trailing whitespace,
indentation and spaces before commas was parsed on the asm route. The new
parser returns the same checksum for the whitespace form and the compact
form (264 = 264); the base parser returns 0 on the whitespace form. A direct
probe on `[1, 2]` shows `skip_ws(3) == 4` after the fix versus `3` before —
the first implementation of the intrinsic had an OR-chain bug that this
check caught and the emitter test now pins down.

`zig build test` was run under the same cap before and after; the observed
failure-name set is unchanged (the 5 pre-existing environment failures:
`std_smoke_core.primitives`, `cli_smoke.demos` wasm32, `wasm_matrix_smoke`,
`js_matrix_smoke` rosetta, `sa_ssh_test` ssh). No new failure and no asm or
SAB test in that set.

## 5. Scope

Changed files: `src/emit_x86/mod.zig`, `sa_std/core/ptr/ptr.sa`,
`sa_std/encoding/json_dom_sa.sla`, the regenerated
`sa_std/encoding/json_dom_sa.sa`, and the four regenerated
`experiments/asm_exp/json_bench/sa_dom/bench_dom_*.sa` drivers. Work files
and raw measurements are under the untracked `tmp_seg79/`.
