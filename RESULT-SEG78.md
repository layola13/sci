# RESULT-SEG78 — closing the asm-route JSON strings gap with a scan intrinsic

Tree `/media/vdb/cb-seg78-work`, branch `cb-78-json-scan`, base `014568cd`
(seg-72 merge). No merge, no push, no other tree touched. SAB paths were not
modified. The timed path is the SA-source parser, built by the existing
seg-65/seg-70 driver.

## 1. Layer changed

The gap was in the **asm emitter's lowering of the seg-65 SWAR string scan**,
not in driver wiring or in whether the scan is called. Evidence:

* `sa build-asm` emits `sla__scan_string` with two call sites in
  `dom_asm_strings_1m.s` (lines 3414 and 4013), so the asm build does run the
  scan; a "never called" explanation was ruled out.
* One SWAR word in the emitted `.s` costs roughly 50 instructions, most of
  them `movq -N(%rbp), %rax` / `movq %rax, -M(%rbp)` pairs for hygienic macro
  temporaries (e.g. `sla__scan_string_L_THEN_79` in the baseline `.s`). LLVM
  keeps those temporaries in registers, which is why seg-65 saw 2.09x there
  and 1.00x here.
* A same-host microbench of the originally suggested `repne scasb`
  (`tmp_seg78/scan_micro.sa`, 2M scans of a 32-byte buffer) measured
  **401 ms for repne versus 80 ms for a plain scalar loop (5x slower)** on
  this Skylake Xeon: SCAS does not get the ERMSB fast path. So the fast x86
  path uses `pcmpeqb`/`pmovmskb` instead of `repne scasb`. This is a change
  of instruction choice inside the intrinsic, not a workaround at another
  layer; the closed-intrinsic route itself is unchanged.

The change therefore sits in:

1. `src/emit_x86/mod.zig:660` — `PTR_SCAN_U8` and `PTR_SCAN_U8_PAIR` added to
   the closed set of pointer builtins whose destination slot is reserved;
2. `src/emit_x86/mod.zig:1843` and `src/emit_x86/mod.zig:1926` — fast x86
   lowering of `EXPAND PTR_SCAN_U8` / `EXPAND PTR_SCAN_U8_PAIR` to inline
   register-only vector loops (AVX2 32-byte main loop, SSE2 16-byte loop,
   scalar tail; per-call-site labels; miss returns `n`);
3. `sa_std/core/ptr/ptr.sa:273` — portable fallback macro bodies: a scalar
   byte loop for `PTR_SCAN_U8` and a word-at-a-time zero-byte-detection loop
   for `PTR_SCAN_U8_PAIR`, so LLVM/JS/C and other backends keep working;
4. `sa_std/encoding/json_dom_sa.sla:234` — `scan_string` now uses
   `PTR_SCAN_U8_PAIR(rel, p, 34, 92, left)` to find the first quote or
   backslash in one pass, then runs the original escape/surrogate handler.
   The generated `json_dom_sa.sa` and the four inlined drivers were
   regenerated.

SAB encoding/decoding, `src/sab*`, and every other backend's lowering code
are untouched.

## 2. Measurement method

Driver: the existing seg-65/seg-70 interleaved driver
`/tmp/muse-seg70-verify/seg70-run.py`. The only edit was to read its `BIN`
path from the environment; the corpus list, the 5 reps, the engine order
(sonic, go_std, asm, llvm), the warm-up, the 10 iterations, the
`SLA_NO_FRESHNESS_CACHE=1` environment and the median computation are
byte-for-byte unchanged. The copy is `tmp_seg78/seg78-run.py` (untracked).

"Before" binaries were built from the untouched base source with the same
toolchain; "after" binaries from the changed source. Both use the existing
`experiments/asm_exp/json_bench/sa_dom/gen_dom_drivers.py` and
`sa build-asm --asm-driver=system` / `sa build-exe --no-incremental`.

## 3. Ratios (MB/s, interleaved medians of 5)

Adjacent before/after windows, checksums all correct (`canon_ok=True`):

| corpus | asm before | sonic before | ratio before | asm after | sonic after | ratio after |
|---|---:|---:|---:|---:|---:|---:|
| strings_1m | 37.8 | 104.9 | 0.36x | 105.1 | 103.4 | **1.02x** |
| objarr_1m | 12.7 | 12.6 | 1.01x | 16.3 | 12.6 | **1.29x** |
| objarr_10m | 13.0 | 12.2 | 1.07x | 15.4 | 12.2 | **1.26x** |
| deep_1m | 8.5 | 8.3 | 1.02x | 9.1 | 7.8 | **1.17x** |

Checksums: `strings_1m` 10639211, `objarr_1m` 336700958,
`objarr_10m` 31497251390, `deep_1m` 802889824 — identical on both routes,
all reps, before and after.

`strings_1m` moves from 0.36x (the prompt's main-session baseline is 0.48x)
to at or above 1.0x, a 2.8x improvement over the same-window control. The
other three corpora improve or stay level against their own same-window
control, so there is no regression. The prompt's absolute figures for those
three (1.17x, 0.78x, 1.34x) were measured on a quieter window: this host's
sonic samples ranged 7.7–14.3 MB/s for them, and the deepest ratio here is
1.17x against a before ratio of 1.02x. Raw per-window CSVs are in
`tmp_seg78/RESULT_before.csv`, `tmp_seg78/RESULT_after.csv`,
`tmp_seg78/final_after.csv` and `tmp_seg78/RESULT_after_final.csv`.

**Host variance:** this machine is shared (load 3–16 during the runs) and
sonic's JIT timings for `strings_1m` ranged 90–120 ms across nominally
identical runs. Other interleaved windows put the after ratio at 1.18x,
1.03x, 1.02x and, in the noisiest windows, 0.83–0.96x. The improvement over
the same-window control is stable at roughly 2.7–2.9x for `strings_1m`.

LLVM route (same drivers, same windows): `strings_1m` 97.5 → 124.8 MB/s,
`objarr_1m` 33.5 → 34.7, `objarr_10m` 29.4 → 31.2, `deep_1m` 14.6 → 16.9.
The SWAR body of the portable fallback keeps LLVM at or above its baseline.

## 4. Regression tests

`zig test src/emit_x86/mod.zig`: 35/35 pass.

* `src/emit_x86/mod.zig:3757` — `emits PTR_SCAN_U8 builtin as a vector scan
  with per-site labels`.
* `src/emit_x86/mod.zig:3790` — `emits PTR_SCAN_U8_PAIR builtin as one vector
  scan with per-site labels`.

Both were run against the base emitter (with only the test bodies appended)
and both fail there (`repne`/vector lowering absent), then pass with the
change. No other test name was added or removed.

`zig build test` was capped at the same 10-minute window before and after;
the extracted failure-name set is identical (5 pre-existing environment
failures: `std_smoke_core.primitives`, `cli_smoke.demos` wasm32,
`sa_ssh_test` ssh, `wasm_matrix_smoke`, `js_matrix_smoke` rosetta). The new
emitter tests are among the passes.
