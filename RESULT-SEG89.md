# RESULT-SEG89 — frontend compile-speed cluster (TCC-parity stage 3)

Tree `/media/vdb/cb-seg89-work` only; branch `cb-89-frontend-speed`, base
`sci main dacf7ea4` (same as the sweep tree). Code commit is recorded at
the end; this RESULT is the tip commit of the same branch.

## 1. What was measured first (own profile, not the sweep's numbers)

ReleaseFast build of the untouched base, isolated HOME, `--profile --json`,
verdict cache cleared. Mid `964_multipart_checksum --no-incremental`:
`load ~0, setup ~1, flatten ~152 ms, verify ~26 ms, emit ~10, link ~86`;
`flatten` is the dominant frontend phase. The four `sa_dom` drivers showed
`flatten ~313-333 ms, verify ~95-104 ms`; `macro_hell` showed
`flatten ~216 ms, verify ~1295 ms`. The verify stage marker for the JSON
drivers put ~107 ms in `parallel_merge`; for 964 it was ~26 ms total.
`sa build-asm` (which does not use this frontend) was left untouched.

This agrees with SG-ANALYSIS2.md Q3: `packageTreeHash` on first std import
is the dominant cold frontend cost. The profile also showed a second,
independent cost: `--no-incremental` forced the global warm-cache bypass
and disabled the disk caches that would otherwise serve std imports.

## 2. Changes and per-component effect

All numbers are median phase/wall ms from the harness in §5, cold mode.

| component | before | after | evidence |
|---|---:|---:|---|
| `--no-incremental` global bypass removed (`src/cli/options.zig`, `warm_cache_bypass.zig`) | 964 flatten 152; JSON 313-333 | 964 flatten 105; JSON 148-158 | intermediate build `fix1`; `--no-incremental` now looks up/stores tree-digest and expanded-import entries. `options.incremental_cache = false` still skips the project build cache. |
| precomputed `sa_std` tree digest + in-process memo + read-only-mirror skip (`build/precomputed_tree_digest.zig`, `build/steps_options.zig`, `src/pkg/tree_fingerprint.zig`, `src/pkg/resolver.zig`) | 964 flatten 105; JSON 148-158 | 964 flatten 20; JSON 46-55 | intermediate build `fix2`. The first std import no longer walks/hashes 678 files; later imports in the same process reuse the memo. Runtime digest verified equal to the base compiler's disk-cache digest (`0a5cc5…35799a7f9f`). A synthetic read-only mirror with a `.sa-tree-digest` marker built and ran the demo correctly. |
| verify dispatch (`src/verifier/free_annotated_slice.zig`) | 964 verify 26; JSON 95-104 | 964 verify 5; JSON 48-51 | final build `fix3`. `chooseVerifyWorkerCount` now forces serial for >=8 chunks with mean chunk size <=410 (measured loss zone); serial is ~6 ms vs ~26 ms parallel on 964 and ~55 ms vs ~107 ms on a JSON driver. Large chunks remain parallel. |
| expanded-import cache hits for std | warm flatten 2 ms (964) / 16 ms (JSON) already; cold `--no-incremental` was bypassed | cold `--no-incremental` now uses the same warm path | `--no-incremental` no longer calls `setWarmCacheBypass`; the existing keyed cache is used. Warm/cold flatten difference is the hit evidence. |
| stat-walk memo | per std import | once per build process | `packageTreeHash` memo stores the fingerprint hash from the first lookup for the canonical build-time root; subsequent imports return without a stat walk. |
| `macro_hell` verify | ~1295-1343 ms | ~1336-1363 ms | **honest negative**: the heuristic already selects serial there (2001 chunks, mean ~34 instructions), so SEG-89's dispatch change does not help. No safe verify-internal rewrite was attempted; the emitted program/`.s` contract rules out speculative changes. |
| `sa build-asm` | ~86 ms | unchanged | no emitter changes; verified byte-identical `.s` on all seven shapes. |

## 3. Cache-key coverage (explicit)

- **Precomputed tree digest** (`sa_std_tree_digest`): digest is sha256 over
  the exact `packageTreeHash` stream — every included file's normalized
  relative path, `0`, file bytes, `0`, in sorted path order. Included set:
  regular files under the canonical root, excluding symlinks, ignored
  dirs (`.git`, `.codex`, `.mimir`, `.kiro`, `.code_index`, `.zig-cache`,
  `dist`, `artifacts`, `zig-out`, `zig-cache`) and precompiled artifacts
  (`.so/.dll/.dylib/.a/.lib/.whl/.node`). Build-time helper mirrors the
  runtime walker and exclusions exactly.
- **Fingerprint authorising reuse** (`sa_std_tree_fingerprint`): sha256 over
  every included file's (path, `mtime_ns`, `size`). Any added, removed,
  renamed, resized or touched file invalidates the precomputed digest and
  falls back to the original disk/compute path. An equal-length rewrite
  with restored mtime is the same pre-existing limitation as the original
  tree-digest disk cache; this is documented in `tree_digest_cache.zig`.
  The key also includes the canonical root identity: the injected value is
  only used for `realpath(build_options.repo_root ++ "/sa_std")`.
- **Read-only mirror marker**: `<root>/.sa-tree-digest` must be read-only
  (no write bits) and contain the magic plus the precomputed digest hex.
  The marker asserts the installed mirror is immutable and its contents
  are the shipped tree; no per-file stat is done on this path. This is
  deliberately restricted to a marker-carrying read-only mirror — the
  development tree has no marker, so it still uses fingerprint validation.
- **In-process memo**: key is the canonical root path; valid only while the
  tree is unchanged during one build process. Fingerprint mismatch at
  first lookup prevents a bad memo; memo hits assume process-lifetime
  immutability of `sa_std`.
- **Tree-digest disk cache** (unchanged): namespace (`package-tree` /
  `std-tree`) + hash of canonical root + exact ordered file list with
  path/mtime/size. Store only on successful compute; corrupt or
  mismatched entry is a miss. The two namespaces never share values
  (their exclusion sets differ).
- **Expanded-import disk cache** (unchanged key, now reachable under
  `--no-incremental`): sha256 of `"sa-expanded-import-v1"` + compiler
  version + (base dir, import path, project/home/std roots, offline flag,
  max file bytes, entry candidates, plugin/stable roots, dependencies,
  materialization target, package identity), plus stored hashes, mtimes
  and sizes of every dependency file; the payload hash is rechecked on
  load. Explicit global `setWarmCacheBypass()` (tests, explicit no-cache
  callers) still forces misses and skips stores, unchanged.

## 4. Correctness evidence

- **Byte identity**: for 964, `macro_hell`, `arith` (p1_arith) and the four
  JSON `sa_dom` drivers, emitted `.s` sha256 and program output (stdout
  for 964/arith, 16-byte dlen/iters prefix + 8-byte checksum for the JSON
  drivers; the in-between ns timing field is runtime-variable and excluded)
  are identical between base `dacf7ea4` and the final tree. Seven of seven
  shapes match; raw captures in `/tmp/seg89-base-out/capture.json` and
  `/tmp/seg89-fix3-out/capture.json`.
- **Failure name sets** (`zig build test`, `zig build asm-backend-test`,
  `tests/cli_smoke`): base and final both fail exactly these seven names;
  `comm`/`diff` on extracted names is empty both ways. A `sa_pty` timeout
  appeared once under load and disappeared on an isolated rerun (the
  canonical final run is `/tmp/seg89-final-unittests2.log`).
  ```
  cli_smoke.demos.test.wasm32 ptr slot convention: MAP_FAILED sentinel checks fire (DEF-WASM32-PTR-REPR)
  js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node
  runner.macro_suite.test.native unit framework covers sa_std macro surface suites
  sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip
  sa_std_runtime.c_abi.test.sa_std dynamic loading helpers are usable from C
  std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable
  wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset
  ```
  `zig build asm-backend-test` passes (rc 0) both before and after.
- **Six cache surfaces** cleared before every pass-after claim: tree
  `.zig-cache`, tree `.sa_cache`, tree `.sla-cache` (recursively), isolated
  `~/.cache/zig`, isolated `~/.cache/sa`, and work-dir cache dirs; host and
  compiler builds used `env -u SA_PLUGIN_DEV`. Final `zig-out/bin/sa`
  rebuilt with `env -u SA_PLUGIN_DEV`; plugin/host rebuilds used the same.
- **Canary**: writable kit copy `/tmp/seg89canary-kit` (stock `/tmp/canary-`
  prefixes rewritten to `/tmp/seg89canary-`), writable SLA tree
  `/tmp/seg89-sla2`, `SCI_TREE=/media/vdb/cb-seg89-work`, node v22.22.0 on
  PATH, wasm prerequisite built via `zig build -Dtarget=wasm32-wasi
  sa-std-static`. Verdict: **CANARY GATE: GREEN**, 8 PASS
  (`thread_spawn [sa]`, `go_spawn [sa]`, `barrier123 [sa]`, `exe spawn42`,
  `exe hello`, `exe barrier123_exe`, `js vec_mem_free`, `wasm fib`), 0 FAIL,
  5 SKIP (all SAB-route cells; `SAB_VALVE=sealed`, correct skips). Log:
  `/tmp/seg89-canary4.log`.

## 5. Timings

Both trees built with `zig build -Doptimize=ReleaseFast` from their own
sources; isolated `HOME=/tmp/seg89-home`. **Macro-index cache warmed first**:
one full `sa build-exe` of every acceptance shape before timing (and again
after the six-surface clear), because its key is the std path and a cold
index rebuild pollutes timings. Interleaved order (reversed every rep),
5 reps per cell, medians below. `cold` = six surfaces cleared once,
`--no-incremental` and toolchain caches cleared before each rep; `warm` =
toolchain caches (tree-digest + expanded-import) kept hot, verdict and
project caches cleared before each rep so flatten+verify actually run.
Phases are the compiler's own `--profile --json` medians; wall includes
process startup and the project-cache precheck.

| shape | cold wall before → after | cold flatten before → after | cold verify before → after | cold link before → after | warm wall before → after | warm flatten before → after | warm verify before → after |
|---|---:|---:|---:|---:|---:|---:|---:|
| 964_multipart_checksum | 299 → 154 | 152 → 19 | 26 → 5 | 86 → 86 | 182 → 161 | 2 → 2 | 25 → 6 |
| macro_hell | 1889 → 1964 | 216 → 236 | 1295 → 1336 | 74 → 80 | 2001 → 1989 | 221 → 228 | 1343 → 1363 |
| arith (p1_arith) | 115 → 122 | 0 → 0 | 0 → 0 | 81 → 86 | 145 → 139 | 0 → 0 | 0 → 0 |
| objarr_1m | 540 → 229 | 322 → 50 | 95 → 49 | 70 → 73 | 295 → 232 | 16 → 16 | 107 → 56 |
| objarr_10m | 563 → 228 | 333 → 47 | 104 → 50 | 73 → 68 | 297 → 227 | 16 → 16 | 112 → 53 |
| deep_1m | 544 → 234 | 326 → 50 | 102 → 51 | 70 → 69 | 308 → 224 | 17 → 16 | 110 → 51 |
| strings_1m | 542 → 227 | 313 → 51 | 104 → 48 | 68 → 70 | 295 → 222 | 16 → 16 | 105 → 52 |

Raw: `/tmp/seg89-baserf-{cold,warm}.json`, `/tmp/seg89-fix{1,2,3}-cold.json`,
`/tmp/seg89-fix3-warm.json`. `arith` is a verdict-cache hit (no flatten or
verify work), so there is nothing to cut there; its wall time is link +
startup noise. `macro_hell` is verify-bound and its verify path was
already serial, hence no change (honest negative above).

### Milestone status (measured truth)

- Frontend target met for the mid-size shape: `flatten + verify` on 964 is
  now ~24 ms cold / ~8 ms warm (was ~178 ms cold / ~27 ms warm), under the
  ~50 ms frontend target. `packageTreeHash` first-import cost is gone
  (~110-160 ms → ~0; it no longer appears in the profile).
- **End-to-end `sa build-exe` <= 100 ms is NOT reached**: 964 cold ~154 ms,
  warm ~161 ms. The residual floor is ~86 ms `zig cc` link plus ~30 ms
  process startup plus ~5 ms verify; removing that requires changing the
  build-exe linker, which is outside this frontend work shape and was not
  attempted. `sa build-asm` remains ~86 ms and is unchanged.
- No output, name-set or canary regression was accepted.

## 6. Branch head

`cb-89-frontend-speed` @ `8ad3ce36` (code changes: precomputed digest,
memo, scoped bypass, verify dispatch), followed by this RESULT commit at
the tip.
