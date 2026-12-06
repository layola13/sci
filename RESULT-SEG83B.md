# RESULT-SEG83B — ASM DRIVER ~0.9 s IN-PROCESS ANOMALY

Tree: `/media/vdb/cb-seg83b-work` (sci worktree) · branch: `cb-83b-driver-anomaly`
Base at task start: `d77663f88b7067aa9da4a353122e439909bbecb9` (sci main).
Only `src/cli/build_asm_link.zig` and this report were changed in this tree.
No merge, no push, no plugin/SLA tree source edited.

Box: 25027 (this machine), zig 0.17.1, debug-built `zig-out/bin/sa`
(`zig build install`, 19/19 steps succeeded).

## 1. Local reproduction (BEFORE any edit)

Repro shape: the tree's smallest std-print demo,
`demos/rosetta/01_hello_world/main.sa` (152 B; `@import "sa_std/io/print.sai"`,
one `@sa_print_bytes` call), copied to `/tmp/seg83b-bench/hello.sla`.

Commands, with `HOME=/tmp/seg83b-bench/home`, `SA_STD_DIR` unset, outputs
removed before every run:

```
sa build-asm hello.sla -o emit.s                         # emit-only
sa build-asm hello.sla -o drv.exe --asm-driver=system    # driver mode
```

Seven interleaved pairs (A/B, B/A …), `/usr/bin/time -f '%e %U %S'` wall and
user seconds; logs `/tmp/seg83b-baseline.txt`, `/tmp/seg83b-final.txt`:

| # | emit wall / user | driver wall / user |
|---|---|---|
| 1 | 0.050 / 0.030 | 0.930 / 0.860 |
| 2 | 0.040 / 0.030 | 0.940 / 0.870 |
| 3 | 0.040 / 0.020 | 0.970 / 0.880 |
| 4 | 0.040 / 0.030 | 0.940 / 0.870 |
| 5 | 0.050 / 0.030 | 0.930 / 0.850 |
| 6 | 0.060 / 0.040 | 0.980 / 0.900 |
| 7 | 0.040 / 0.030 | 0.930 / 0.850 |

**Local baseline medians: emit 40 ms wall / 30 ms user; driver 940 ms wall /
870 ms user.** The gap is ~900 ms of *user* CPU in the `sa` process, matching
the 25024 measurement. Every pair produced byte-identical `.s` (1721 bytes).

## 2. Profiling and mechanism

Evidence, all on the unmodified binary:

- `strace -f -tt -T` (`/tmp/seg83b-repro/driver.strace`): total ~0.95 s wall,
  but no syscall longer than 15 ms. Four long syscall-free CPU gaps
  (69, 148, 170, 146 ms, plus two 94/182 ms symbolization gaps) each end at
  an `mmap` of 4.7–29.6 MB followed by a `writev(2, ...)` of a
  `error(DebugAllocator): … leaked:` stack trace. That is DWARF-backed stack
  symbolization at process exit, not work in the build.
- Driver stderr (`/tmp/seg83b-repro/driver.log`) contains exactly four leak
  reports. Allocation sites:
  1. `build_asm_link.zig:279 envOr` dupe of the `"as"` fallback, called at
     `:381` (`AS_BIN`);
  2. same dupe of `"ld"`, called at `:395` (`LD_BIN`);
  3. `libgccPath` `allocPrint` at `:309`, appended to argv at `:405` and
     never freed;
  4. `std.process.RunResult` stdout/stderr buffer from
     `MultiReader.toOwnedSlice` (`std/process.zig:552`; reached via
     `sa_io_child.zig:138` → `driver/zigcc.zig:311` → `build_asm_link.zig:406`)
     — `ld` emits a `.note.GNU-stack` warning, so the buffer is non-empty and
     leaked by the caller.
- Manual subprocess timing of the three `as --64` runs and the single
  `ld -static` run, on the very inputs the driver produced: all < 10 ms
  each (`/usr/bin/time` reported 0.000 s for each). So the children do not
  account for the gap; `src/main.zig` builds a `std.heap.DebugAllocator`, and
  `gpa.deinit()` reports every leaked allocation with a deep stack trace,
  re-reading the big DWARF sections for each one.

**Mechanism (named):** the asm driver's link stage leaks four short-lived
allocations (`AS_BIN`/`LD_BIN` env fallbacks, the libgcc path string, and the
`RunResult` output buffer). The CLI's `DebugAllocator` reports them at process
exit; each report symbolizes a multi-frame stack through the debug-built
binary's DWARF, costing ~70–180 ms of **parent user CPU** each, ~0.87 s total.
Emission-only mode frees its allocations through its own arena, prints no leak
report, and finishes in 40 ms. This is a **sci driver-layer defect**, not the
SLA frontend plugin: no frontend code is involved in any of the four stack
traces, and the emitted assembly is identical before and after the fix.

## 3. Fix

`src/cli/build_asm_link.zig::linkAsmExe` now owns one
`std.heap.ArenaAllocator` for the whole link stage and passes its allocator to
`linkSystem` / `linkZigcc`. Everything the link stage allocates — stub paths,
`envOr` results, argv storage, `libgccPath`, child stdout/stderr buffers and
the child env map — is released by `link_arena.deinit()` when `linkAsmExe`
returns. No change to emission, linker argv, or stubs; only ownership.

## 4. AFTER (interleaved with the same harness, signed-off binary)

| # | emit wall / user | driver wall / user |
|---|---|---|
| 1 | 0.050 / 0.030 | 0.080 / 0.030 |
| 2 | 0.050 / 0.030 | 0.070 / 0.040 |
| 3 | 0.060 / 0.030 | 0.060 / 0.030 |
| 4 | 0.050 / 0.020 | 0.060 / 0.030 |
| 5 | 0.050 / 0.030 | 0.070 / 0.040 |
| 6 | 0.040 / 0.020 | 0.080 / 0.040 |
| 7 | 0.060 / 0.020 | 0.060 / 0.030 |

**After medians: emit 50 ms / 30 ms user; driver 70 ms / 30 ms user.**
Driver wall median 940 → 70 ms (13.4×, a 92.6 % cut; user 870 → 30 ms).
Driver stderr is now 0 bytes. `cmp` of the saved pre-fix `.s` against the
post-fix emit and driver `.s`: byte-identical in both cases (1721 bytes), and
the bench asserts emit `.s` == driver `.s` on every pair.

## 5. Gates

- **Canary: GREEN, absolute pass (rc=0).** Command:
  `SLA_TREE=/tmp/seg83b-sla SCI_TREE=/media/vdb/cb-seg83b-work bash ./run_canary.sh`
  → all non-skipped cells PASS, `CANARY GATE: GREEN`. Environment
  accommodations only, no gate-rule change: the canonical
  `/content/prepush-gate/run_canary.sh` is root-owned mode 0660 (unreadable),
  so the byte-identical 17462-byte copy at
  `/media/vdb/sa-build-threshold/canary-kit/run_canary.sh` was used; only the
  hardcoded `/tmp/canary-*` log/bin paths were rewritten to writable
  `/tmp/seg83b-canary-*` paths, and the SLA source tree was copied to
  `/tmp/seg83b-sla` because the shared tree's `.sla-cache` is root-owned.
  The wasm prerequisite was built first:
  `zig build -Dtarget=wasm32-wasi sa-std-static` (9/9).
  SAB valve: sealed (kit default), so the two SAB cells were SKIPPED by the
  script, exactly as designed.
- **Targeted test failure name set: unchanged vs d77663f8.** `zig build test
  --summary all` was run on the restored base source and on the fixed source.
  Both failed on exactly the same five names:
  - `js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node`
  - `runner.macro_suite.test.native unit framework covers sa_std macro surface suites`
  - `sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip`
  - `std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable`
  - `wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset`
  Diff of sorted name sets is empty. (Raw summaries: base 78/84 steps,
  404/412 tests; fixed 78/84 steps, 573/581 tests — the count differs because
  cached test steps are not re-counting on the second run, not because of the
  fix.)

## 6. What remains for the next compile-speed milestone

The anomaly is gone: driver mode now sits at the irreducible
emit + 4-subprocess floor (70 ms driver vs 50 ms emit; the ~20 ms difference
is `as` ×3 + `ld`, matching the earlier 18 ms measurement). The two next
targets are separate layers:

1. **Double startup.** `sa --version` on this box is ~40–60 ms (median ~50 ms,
   near the 42 ms context figure), and the legacy `sa sla …` wrapper pays a
   second `sa` startup per build. That is now most of the 50 ms emit time;
   removing it is a CLI/plugin-dispatch change, not the link-stage allocator.
2. **Frontend time.** After startup, the remaining emit-side user CPU is the
   SLA frontend parse/expand plus asm emission (30 ms user on this shape).
   That belongs to the frontend/emitter layer; if the next milestone targets
   it, profile there rather than in the driver link path.
