# RESULT — JSON bench (CB seg-55 verification, main session on 25024)

Venue: Colab box 25024 (8 cores, 50 GB RAM), 2026-12-05.
Code under test: sci branch cb-backlog-20261205 at 84ed2826 (seg-55 commit
fd2962cc included). Plugin: sa_plugin_sla master 1525ab3b, isolated HOME
/content/cbtest/plhome. Go: go1.27.0 linux/amd64.
Method: experiments/asm_exp/json_bench/run_bench.py, 3 reps, median of 3,
10 iterations per run. Corpora: the committed generated corpus
(objarr_1m, objarr_10m, deep_1m, strings_1m).

## Numbers (MB/s, median)

| corpus     | sa parse-dom | sa scan-std | sa scan-scalar | sa scan-simd | go parse | go scan |
|------------|-------------:|------------:|---------------:|-------------:|---------:|--------:|
| objarr_1m  | 6.54         | 35.45       | 14.50          | 12.99        | 15.04    | 61.21   |
| objarr_10m | 6.37         | 35.54       | 14.44          | 12.93        | 15.38    | 67.07   |
| deep_1m    | 5.28         | 31.15       | 15.40          | 13.05        | 10.54    | 49.18   |
| strings_1m | 34.55        | 51.39       | 92.35          | 61.15        | 82.07    | 135.81  |

Full data: bench.json / bench.csv produced by this run (24 cells);
the committed results/bench.* from CB's partial 25027 run show the
same SIMD-vs-scalar ordering (88.2 vs 96.5 on objarr_1m).

## Correctness

- parse-dom checksums equal go-stdlib parse checksums on all 4 corpora.
- scan-scalar and scan-simd checksums are identical on all 4 corpora
  (the SIMD scanner agrees with the scalar scanner).
- scan-std uses a different checksum definition; not directly comparable.

## Verdict

1. The seg-55 SIMD structural scanner does NOT beat the scalar scanner
   on any corpus (it is 10–35% slower everywhere). It must not become
   the default scanner. The scalar loop and the existing scan-std both
   beat it; scan-std is fastest of the sa scanners on objarr/deep,
   scalar fastest on strings.
2. sa_std parse-dom is 2–3x slower than go-stdlib parse on objarr/deep
   and 2.4x slower on strings. Go's scanner is the fastest scanner on
   every corpus (49–136 MB/s).
3. Next step before any schema-specific decoder work: diagnose why the
   SIMD path is slower than scalar (per-chunk setup overhead, emitted
   code not actually vectorising, or bounds-check cost), with a
   minimised scanner loop benchmark. The schema decoder segment stays
   queued behind that diagnosis.
