# SEG-101 RESULT — slim driver: cut `sa` startup cost on the asm route

Branch `cb-101-slim-driver`, base `dd603fe4`. Zig 0.17.1. No push, no merge.
All scratch, binaries, logs and the canary kit live outside the repo under
`/media/vdb/cb-seg101-work/seg101-scratch/` (`env.sh` pins `HOME`,
`ZIG_GLOBAL_CACHE_DIR`, `TMPDIR` there and unsets `SA_PLUGIN_DEV`).

## 1. Step 1 — LD_DEBUG attribution, before any source change

Stock binary from this tree: `zig build -Doptimize=ReleaseFast -j4`
(sha256 `4069d0ecfee717a5b32d98efe23c5a91c8dfd9e559096ffd05c0d47436cb3421`,
33,931,008 B). `readelf -d` gives `NEEDED libLLVM-14.so.1, libc.so.6,
ld-linux-x86-64.so.2`; `ldd` resolves 16 shared objects.

`LD_DEBUG=statistics` on `sa-stock --version`, three samples:

| sample | total loader (cycles) | relocation | load objects | relocations | relative relocs |
|---|---:|---:|---:|---:|---:|
| 1 | 5,642,661 | 5,144,358 (91.1%) | 304,693 (5.3%) | 11,681 | 347,618 |
| 2 | 6,047,370 | 5,531,211 (91.4%) | 332,385 (5.4%) | 11,681 | 347,618 |
| 3 | 6,916,836 | 5,535,374 (80.0%) | 913,551 (13.2%) | 11,681 | 347,618 |

(The `cycles` figure is glibc's TSC-derived loader counter, not wall ns;
use the ratios, not the absolute values.)

`LD_DEBUG=files` on the same command: 15 link maps generated, 16 `calling
init` entries, the last one being `/usr/lib/llvm-14/lib/libLLVM-14.so.1`;
libLLVM pulls in libffi, libedit, libm, libz, libtinfo, libxml2,
libstdc++, libgcc_s, libbsd, libicuuc, liblzma, libmd and libicudata.

Relocation ownership (`readelf -r`): the `sa` executable itself has **0**
`R_X86_64_RELATIVE` and 3 `GLOB_DAT`/`JUMP_SLOT`; `libLLVM-14.so.1` has
**335,496** relative and 3,307 `GLOB_DAT`/`JUMP_SLOT`. So at least 96.5%
of the 347,618 relative relocations reported by `LD_DEBUG` are libLLVM's,
and relocation is 80–91% of loader startup.

**Decision: LLVM loading is the dominant startup cost. Proceed** (the
stop-and-report branch was not taken).

## 2. Prototype design — five lines

1. Build `sa-slim` from the same `src/main.zig` module graph as stock `sa`, installed side by side by `zig build`.
2. Swap only LLVM-C support: `addLlvmcSupportToModule(..., false, ...)` links `emit_llvm_llvmc_stub.c`; never call `linkLLVMToCompile` for slim.
3. The stub defines all six `sa_llvmc_*` entry points; each returns non-zero with a message naming the missing LLVM capability.
4. `build_options.llvm_enabled` stays at the build default so LLVM routes take the LLVM path and surface that error, never the `!llvm_enabled` C fallback.
5. The asm route (`build-asm`, `--asm-driver=*`, `--lib`) uses only the pure-Zig emitter and is byte-identical to stock.

Resulting `sa-slim` sha256 `40e1c0d7e2eeda879b1f146aadcf0dd4b291a0d10e376a9f23b44dbc4ff46df4`;
`readelf -d` lists only `libc.so.6` and `ld-linux-x86-64.so.2`; `ldd` resolves
2 objects. `LD_DEBUG=statistics` on `sa-slim --version`: 163,892–187,108
total loader cycles, 197 relocations, **0** relative relocations, 1 link
map and 2 `calling init` entries (ld-linux + libc). Stock `sa` in
`zig-out/bin/` was rebuilt and is byte-identical to the Step 1 binary
(same sha256 above).

Loud-failure check (slim, rc=1 each):

```
$ sa-slim build-exe demos/rosetta/01_hello_world/main.sa -o /tmp/x
error[LLVMBackend]: llvmc backend: LLVM backend unavailable: this driver is built without libLLVM. The route requires LLVM; use the stock 'sa' binary (built with -Dllvm=true) or the LLVM-free asm route 'sa build-asm'.
$ sa-slim build-wasm demos/rosetta/01_hello_world/main.sa -o /tmp/x.wasm --target wasm32
error[LLVMBackend]: llvmc backend: LLVM backend unavailable: ... (same text)
```

No silent fallback: `build_wasm.zig` is the only `!llvm_enabled` fallback
site, and the slim driver keeps `llvm_enabled` at its default, so that
branch is not compiled in for the default build.

## 3. Step 3 — cold/hot timing, byte comparison

Exact timed command (one `build-asm` per rep, unique `-o`; parse → flatten
→ verify → emit → assemble → link all inside the stopwatch):

```
$SA build-asm $SRC --asm-driver=lld -o $OUT
```

`$SRC` = `demos/rosetta/01_hello_world/main.sa` (hello) or
`demos/rosetta/964_multipart_checksum/main.sa` (964); `$SA` = stock
`bin/sa-stock` or slim `bin/sa-slim`. Env identical for both:

```
HOME=$S/home  ZIG_GLOBAL_CACHE_DIR=$S/global-cache  TMPDIR=$S/tmp
SA_STD_DIR=$T/sa_std
SA_ASM_STD_ARCHIVE=$S/prep-archive/libsa_std_asm.a
SA_ASM_RUNTIME_STUB=<full text of $S/prep-archive/runtime_stub_full.s>
env -u SA_PLUGIN_DEV
```

The 288-object asm std archive was regenerated from **this** tree's
`sa_std` with this tree's stock `sa build-asm --lib` (no inherited archive).

Protocol: one warm-up per (demo, driver); 5 measured reps, stock/slim order
alternated; **cold** = `posix_fadvise(POSIX_FADV_DONTNEED)` on the driver
binary, all 16 of its shared libraries, the source and the std archive
immediately before the invocation; **hot** = immediate repeat with no
eviction. Stopwatch = Python `time.perf_counter_ns()` around the whole
process. Medians of 5, same window, ms:

| demo | condition | stock | slim | Δ (slim − stock) |
|---|---|---:|---:|---:|
| hello | cold | 155.876 | 49.056 | −106.820 (−68.5%) |
| hello | hot | 129.023 | 40.750 | −88.273 (−68.4%) |
| 964 | cold | 164.508 | 51.585 | −112.923 (−68.6%) |
| 964 | hot | 134.631 | 43.063 | −91.568 (−68.0%) |

Raw reps (ms):

- hello stock cold `161.732 155.876 175.751 153.500 147.632`; slim cold `42.520 42.725 58.780 49.056 57.439`.
- hello stock hot `129.023 73.610 141.077 81.843 178.016`; slim hot `39.018 32.297 42.253 42.265 40.750`.
- 964 stock cold `164.508 167.703 144.500 194.358 145.406`; slim cold `50.142 50.186 51.585 68.778 62.448`.
- 964 stock hot `140.078 77.864 134.631 88.946 149.711`; slim hot `49.947 42.659 44.040 43.063 42.342`.

All 40 measured invocations returned rc=0; per-rep stdout/exe hashes are in
`seg101-scratch/evidence/timing-seg101.json`.

Honesty note: this 5-rep window was noisy for stock-hot (73–178 ms).
A separate 10-rep interleaved **hot-only** hello check in a quieter window
gave stock median **68.095 ms** vs slim **38.469 ms** (−29.6 ms), which
matches the pure-startup cross-check below. The full end-to-end gap in the
table above is therefore not claimed to be LLVM loading alone: cold
eviction also re-reads libLLVM's much larger working set.

Pure-startup cross-check, `$SA --version`, 10 hot reps each: stock median
**34.488 ms**, slim **2.956 ms** (−31.5 ms), in line with the ~27 ms
background figure.

**Byte-compare verdict: IDENTICAL.** Every measured rep produced the same
sha256 for both drivers:

| artifact | sha256 |
|---|---|
| hello executable (20 reps: 10 stock + 10 slim, cold + hot) | `6a18fd32c5110f53bb851be0e2ff44ca9ba88c1a7f717b5b19b0b5ff4150a714` |
| 964 executable (20 reps: 10 stock + 10 slim, cold + hot) | `18b3d227d3240472d576b390cb2137ec8e1af6c0b7ca4226123ff4a97a3eaeae` |

Additional targeted asm-route checks, stock vs slim: plain `build-asm`
source output `97a5bba63b968d47581c415f285731b061150dffd5fa25f14bbcf503009e4d42`,
`build-asm --lib` output
`caf35b621b394072f937303a46d76af304402c9706c91fa231785e26ce0eade1`, and
the linked hello all byte-identical; built hello runs and prints
`hello, saasm` under both.

## 4. Step 4 — canary

The prepush kit (`run_canary.sh`, writable copy under
`seg101-scratch/canary-kit`) hardcodes `SA="$SCI_TREE/zig-out/bin/sa"`:
**it supports no driver override**, so the canary cannot be pointed at
`sa-slim`. Per instructions, the stock canary was run to prove the tree
itself is green.

Env: `SLA_TREE=$S/canary-sla` (writable copy of the plugin sibling
`/media/vdb/cb-seg100-work/sa_plugin_sla`), `SCI_TREE=/media/vdb/cb-seg101-work/sci`,
`HOME=$S/canary-home` (writable copy of the prior segmented home, with the
plugin installed), `SLA_NO_FRESHNESS_CACHE=1`, SAB valve sealed. The first
attempt was RED for environment reasons only (root-owned `.sla-cache`
entries in the uncopied SLA tree and an unwritable wasmtime cache dir);
with writable copies: `CANARY_RC=0`, **CANARY GATE: GREEN**, 8 PASS / 0 FAIL
/ 5 SKIP (all SAB cells). Log: `seg101-scratch/logs/canary2.log`.
A wasm32-wasi `libsa_std.a` was built into scratch and staged under the
gitignored `artifacts/sa_std/wasm32-wasi/` for the gate.

## 5. Discipline

Targeted tests only (asm route, loud-failure routes, canary); no full suite.
Commits on `cb-101-slim-driver`: prototype source changes and this RESULT,
separately. In-tree `.zig-cache/` and `zig-out/` were cleared after the
final verification; the staged wasm archive is gitignored and was left in
place only because the canary needs it, with all other build caches under
the scratch tree.
