# SEG-99 RESULT — asm route direct ld.lld link (PLAN-ASM-SPEED-SG A.1)

Branch `cb-99-direct-link`, base `f92eca56` (`SEG-98 RESULT`). Code commit
`0070e7a5`; this RESULT is the second and final commit. **No push. No merge.
No land.** Only four tracked source files changed by the code commit; this
RESULT is the only other tree change.

## 1. Change (link step only)

`src/cli/build_asm_link.zig` gains a third `AsmDriver`, `lld`, next to the
unchanged `system` and `zigcc` values:

- `parseAsmDriver` accepts `--asm-driver=lld`; invalid values still fail loudly.
- `linkAsmExe` dispatches `.lld` to `linkLld`, which assembles the emitted
  `.s` plus the entry/runtime stubs with `as --64` (the existing assembler
  from `linkSystem`) and links the resulting objects with `zig ld.lld`,
  appending `SA_ASM_STD_ARCHIVE` as the same final input the zigcc path uses.
- `src/driver/zigcc.zig:argvForLldExe` builds the argv from the exact command
  line `zig cc -v` prints for its bundled linker (captured in
  `seg99-scratch/evidence/zigcc-lld-argv.txt`):
  `--error-limit=0 -mllvm -float-abi=hard --entry _start -z stack-size=16777216
  --build-id=none --image-base=16777216 --eh-frame-hdr -znow -m elf_x86_64
  -static -no-pie -o <out> <objects...> --as-needed -L/`.
- `src/cli/dispatch.zig` error text and `src/cli/help.zig` list the new value.
- No emitter, frontend, cache or runner code was touched.

The `zigcc` path is unchanged and still available; the `lld` path starts no
`zig cc` process.

### ld.lld availability

There is no standalone `ld.lld` in `PATH`. The zig toolchain bundles the same
linker and exposes it as `zig ld.lld`: `zig ld.lld --version` prints
`LLD 22.1.8 (compatible with GNU linkers)`, and `zig cc -v` shows that the
`zig cc` route hands its link to exactly that `ld.lld` with the flags above.
So this segment invokes the *same* LLD directly, not a substituted linker;
it merely skips the `zig cc` driver in front of it. A Rust-toolchain LLD
23.1.5 binary exists on the box but was deliberately **not** used (different
linker build). Five-rep driver startup medians: `zig cc --version` 79.33 ms,
`zig ld.lld --version` 8.98 ms — this is the driver cost the segment removes.

## 2. Build protocol

Every build/test ran detached (`setsid nohup … > log 2>&1 < /dev/null &`)
and was polled through its log. Every invocation used `env -u SA_PLUGIN_DEV`,
`HOME=/media/vdb/cb-seg99-work/seg99-scratch/home`,
`ZIG_GLOBAL_CACHE_DIR=/media/vdb/cb-seg99-work/seg99-scratch/global-cache`,
`TMPDIR=/media/vdb/cb-seg99-work/seg99-scratch/tmp`. Zig 0.17.1; nothing
cached on the root disk. Evidence/logs: `seg99-scratch/`.

- Baseline ReleaseFast `zig build -j4` from pristine `f92eca56`:
  `BUILD_RC=0`, `bin/base/sa` sha256
  `63a4936283509121f97b6bafd6e89b314dac2c95ddc0cb10436ddf1d89188116`.
- Final ReleaseFast `zig build -j4` after code commit: `BUILD_RC=0`,
  `bin/final/sa` sha256
  `d750e23a69346dd5636a8122777f525114676bac8cfcded54c0ba48aad834706`.

Asm-route setup for the 964 timings (both routes, identical inputs):
`SA_ASM_STD_ARCHIVE` = `seg99-scratch/prep-archive/libsa_std_asm.a`
(288 objects prepared by `prep_asm_archive.py`, mirroring
`link_model.py --prep`), `SA_ASM_RUNTIME_STUB` = the full 16,466 B stub text
from `link_model.py` (env value is stub *source*, not a path, per the CLI).
The native `artifacts/sa_std/libsa_std.a` cannot be used here: it duplicates
the embedded runtime symbols. No wasm32 artifact was present in the tree
during either `zig build test` run, matching seg-98.

## 3. Timings (medians of 5 interleaved reps)

Raw reps, per-rep rc/output hashes and all JSON are in
`seg99-scratch/evidence/`.

### 3.1 Baseline — current build-asm wall time, zigcc driver

`baseline` column = `bin/base/sa`, `zigcc` driver, 5 interleaved reps:

| demo | baseline median (ms) | raw reps (ms) |
|---|---:|---|
| hello | **86.135** | 79.225 80.746 90.685 96.441 86.135 |
| 964 | **106.446** | 81.783 101.576 106.446 118.053 108.767 |

### 3.2 Link step — zigcc driver vs direct ld.lld, identical `.s` inputs

`linkbench.py` times `zig cc … <3 .s> <archive> -o out` against
`as --64` ×3 + `zig ld.lld … <3 .o> <archive> -o out`. Two 5-rep interleaved
runs (box load varied between them, so both are reported):

| run | demo | zigcc median | lld median | Δ |
|---|---|---:|---:|---:|
| first | hello | 42.577 ms | 33.321 ms | −9.256 ms |
| first | 964 | 34.638 ms | 33.995 ms | −0.643 ms |
| second | hello | 69.770 ms | 44.631 ms | −25.139 ms |
| second | 964 | 70.009 ms | 69.487 ms | −0.522 ms |

All 20 link-step invocations rc=0. The 964 link cell overlaps because its
728 KB archive dominates both links; the hello cell and the driver-startup
probe above are the clearer link-cost signal. Raw reps are in
`evidence/linkbench.json` and `evidence/linkbench-final-summary.txt`.

### 3.3 End-to-end — final binary, zigcc vs lld interleaved

Same `bin/final/sa`, same sources, same env, output path unique per rep;
5 interleaved reps (`evidence/timing-compare.json`):

| demo | zigcc median (ms) | lld median (ms) | Δ |
|---|---:|---:|---:|
| hello | 123.692 | 95.149 | **−28.543 ms (−23.1%)** |
| 964 | 174.153 | 130.182 | **−43.971 ms (−25.2%)** |

Raw reps: hello zigcc `97.839 107.776 128.272 123.692 138.061`, lld
`90.219 95.149 91.407 97.988 110.236`; 964 zigcc
`143.840 176.171 206.310 174.153 137.050`, lld
`98.405 113.339 130.182 146.738 143.534`. No rep failed.

Sanity check — the zigcc path itself did not change: base vs final binaries
interleaved *on the zigcc driver* gave hello 98.322 / 100.957 ms and
964 117.323 / 114.188 ms (noise, no systematic shift). Standalone lld 5-rep
medians on the final binary were hello 77.014 ms and 964 77.216 ms. Absolute
numbers move with box load; the interleaved zigcc-vs-lld cells above are the
comparable result.

**Did the end-to-end 964 time move? Yes.** In the interleaved comparison it
dropped from 174.153 ms (zigcc) to 130.182 ms (lld), −43.971 ms (−25.2%).
Against the earlier pristine-baseline zigcc measurement (106.446 ms) the
absolute numbers are not directly comparable because the box load differed
between runs; the paired interleaved comparison is the measurement to use.

## 4. Acceptance gates

- **Byte-identical outputs / binary behaviour**: `make_identity.sh` built
  both demos with both drivers from the final binary; `verify_identity.py`
  ran all four executables. hello rc=0, stdout
  `fffc6e5b0d7f23b9bf7614adb08e4d96fa8c96c2b4dc1bd19fdeb3047d824636`
  (`hello, saasm\n`) on both; 964 rc=0, stdout
  `dc51b8c96c2d745df3bd5590d990230a482fd247123599548e0632fdbf97fc22`
  (`ok\n`) on both; stderr empty on both. The ELF files themselves are not
  byte-identical (different assembler/debug sections: hello 8576 vs 5208 B,
  964 45088 vs 39312 B), which is expected — the gate is stdout and produced
  binary behaviour, both identical. Evidence: `evidence/identity.json`.
- **Canary**: `CANARY GATE: GREEN`, 8 PASS / 0 FAIL / 5 SKIP (SAB sealed),
  against the final ReleaseFast `zig-out/bin/sa`. Log: `logs/canary.log`.
- **`zig build test` failure name set**: detached `zig build test --summary
  all` under the exact seg-98 isolated-HOME protocol, before and after the
  code commit. Both report `76/84 steps succeeded (7 failed); 570/581 tests
  passed (4 skipped, 7 failed)`. Extracted name sets (`evidence/base-failnames.txt`,
  `evidence/final-failnames.txt`) are **byte-identical, name by name**:
  no new name, no removed name, no count change.

## 5. Honest gaps

- The seg-98 locked baseline has **8** names; both runs here produced **7**.
  The single missing name is `sa_pty.test.pty: winsize applies at spawn and
  on resize; stty reports it`, which is a 600×50 ms (30 s) `WaitTimeout` in
  `src/runtime/sa_pty.zig::waitDone` and is load-dependent: it fired in
  seg-98 but not in either run here. Every other name matches exactly, and
  the baseline→final name set is identical. No test was altered to force the
  pty timeout, and no new failure appeared.
- The box carried unrelated concurrent builds; several timing cells overlap
  (notably the 964 link-step cell). Medians and raw reps are both recorded;
  no claim of a separated population is made for the 964 link-step delta.
- No push, merge or land was performed. Two commits only: `0070e7a5`
  (implementation) and this RESULT.
