# RESULT-SEG72 — DEF-ASM-BARRIER123-FMT-LINK (CLAIMS xcvi)

Tree: `/media/vdb/cb-seg72-work` · branch: `cb-72-barrier-fmt` · base: `main` at
`5dfcaa76` (HEAD at task start) · canary expectation: stdout `3\n`, exit code 3.
Only code on this branch was written and committed; nothing was merged or
pushed, and no other tree was modified.

## Environment (all commands below)

- TREE: `/media/vdb/cb-seg72-work`
- `zig`: 0.17.1 (`/home/ctyun/.local/bin/zig` resolved by the compiler)
- BEFORE binary: `zig-out/bin/sa` built from the untouched base in this tree
  (`zig build install`, rc=0) before any source edit
- AFTER binary: the same path rebuilt after the fixes
- work dir: `/tmp/seg72-repro`; targets under that dir only
- canary sources: `/media/vdb/canary-kit/hello.sa`, `/media/vdb/canary-kit/spawn42.sa`
- The debug-built `sa` prints `error(DebugAllocator) ... leaked` traces on stderr
  for link paths; this is pre-existing, changes no exit code or stdout, and is
  omitted from excerpts except where noted.

The acceptance shape is the unmodified
`tests/unit_test_arc_barrier123.sa`. A link-producing asm invocation needs an
explicit final driver (`--asm-driver=zigcc|system`); bare `sa build-asm` only
emits `.s`. Both drivers and both `--asm-opt` tiers were exercised.

## Fail-before

```
$ cd /media/vdb/cb-seg72-work
$ zig-out/bin/sa build-asm tests/unit_test_arc_barrier123.sa \
    -o /tmp/seg72-repro/b123_zigcc_off.exe --asm-driver=zigcc --asm-opt=off
error[asm-link]: zig cc failed zig cc -fno-sanitize=all -O0 -nostdlib \
  /tmp/seg72-repro/b123_zigcc_off.exe.s <entry_stub> <runtime_stub> -o ...
ld.lld: error: undefined symbol: sa_fmt_i64
>>> referenced by b123_zigcc_off.exe.s:820
ld.lld: error: undefined symbol: sa_fmt_buffer_data
>>> referenced by b123_zigcc_off.exe.s:823
ld.lld: error: undefined symbol: sa_fmt_buffer_len
>>> referenced by b123_zigcc_off.exe.s:826
ld.lld: error: undefined symbol: sa_fmt_buffer_free
>>> referenced by b123_zigcc_off.exe.s:836
rc=1; test -x b123_zigcc_off.exe -> false (no executable)
```

`--asm-driver=system` fails at the same four symbols (`ld: ... undefined
reference to sa_fmt_i64` etc., rc=1). With `--asm-opt=basic` the base binary
never reaches the linker: GNU as / zig cc reject doubled register sigils
(`movq %%rax, %%r10`, "invalid register name"), a separate pre-existing
defect fixed on sibling branch `cb-71` (commit `dcb67105`) but not present in
this base; see layer 4b below.

Controls on the same binary and source:

```
$ zig-out/bin/sa build-exe tests/unit_test_arc_barrier123.sa -o /tmp/seg72-repro/b123_exe.exe
build_rc=0; stdout bytes 33 0a ("3\n"); run_rc=3
$ zig-out/bin/sa test tests/unit_test_arc_barrier123.sa
[PASS] barrier123 three workers drop Arc once
test result: ok. 1 passed; 0 failed; 0 skipped; rc=0
```

## Layering evidence

1. **Emitter references the symbol correctly — not layer 1.** The emitted
   assembly uses plain, unmangled names matching the `@extern` declarations in
   `sa_std/fmt/fmt.sai`:

   ```
   820:    call sa_fmt_i64
   823:    call sa_fmt_buffer_data
   826:    call sa_fmt_buffer_len
   836:    call sa_fmt_buffer_free
   ```

   The same call names are what the LLVM route resolves from the runtime. No
   emitter change was needed to *produce* the references (a different emitter
   issue is recorded in layer 4a).

2. **The link step does omit an object the LLVM route includes — layer 2, but
   not a viable drop-in fix.** `src/driver/zigcc.zig::argvForExe` always passes
   `sa_std_archive_path`; `argvForAsmExe` (used by `build_asm_link.linkZigcc`)
   passes only the emitted `.s`, entry stub and runtime stub, with `-nostdlib`
   and an *opt-in* `SA_ASM_STD_ARCHIVE` (`build_asm_link.zig:354`). Control
   experiment with `SA_ASM_STD_ARCHIVE=artifacts/sa_std/libsa_std.a`:

   ```
   ld.lld: error: duplicate symbol: sa_fs_read_buffer_free
   ld.lld: error: duplicate symbol: sa_time_instant_ns
   ld.lld: error: duplicate symbol: pthread_spawn
   ld.lld: error: duplicate symbol: sa_pthread_join
   ld.lld: error: duplicate symbol: pthread_drop
   lc=1
   ```

   The archive does contain all four fmt symbols (`nm -g` shows
   `sa_fmt_i64`, `sa_fmt_buffer_data/len/free` as `T`), but the archive's
   `sa_std.o` also defines symbols the self-contained asm runtime stub already
   provides, so linking it wholesale is rejected. The omission is therefore a
   deliberate runtime-model difference, not an accidental dropped input.

3. **The runtime source lacks the symbols under the asm configuration — this
   is the root layer of the link failure.** `src/runtime/sa_std/fmt.zig:24,103,115,154`
   has real exports and they are in the archive, but the embedded
   `runtime_stub` in `src/cli/build_asm_link.zig` (before: 2307 bytes) had only
   `sa_mem_*`, bench I/O/clock and the pthread shims. The asm route has no
   archive by default, so those calls were unresolvable. Fixed at this layer.

4. **Two further asm-only layers surfaced after the link was repaired; both had
   to be fixed for the shape to print `3`:**
   - **4a — pointer-returning call table.** After the link fix, rc was already 3
     but stdout was byte `8f` instead of `3`. `sa_fmt_buffer_data` returns `&ptr`
     (`sa_std/fmt/fmt.sai`), yet it was absent from
     `src/emit_x86/mod.zig::ptr_returning_calls`. `evalOperand` `.addr`
     (`mod.zig:801`) therefore emitted `leaq slot(%rbp), %rsi` for
     `sa_print_bytes(&tmp_96, ...)` — the address of the u64 slot holding the
     pointer, whose low byte is `0x8f` — instead of the pointer value. Adding
     the call to the documented table makes the pointer copy propagate through
     `tmp_96 = tmp_94` and prints the formatted byte.
   - **4b — basic-tier peephole sigil.** `src/emit_x86/peephole.zig:185` formatted
     `movq %{s}, %{s}` while `parseMovRegToMem`/`parseMovMemToReg` already return
     operands with their leading `%`, producing `movq %%rax, %%r10`. This blocked
     `--asm-opt=basic` for barrier123 *and* for the spawn42 canary before any
     link attempt. The one-line fix and its regression test from sibling branch
     `cb-71` (`dcb67105`, same base) were ported here; that branch was not
     merged, pushed or otherwise touched.

5. **Not the "known no-semantics stub" stop case.** The missing symbols are real
   `sa_std` runtime exports with real formatting/registry semantics
   (`src/runtime/sa_std/fmt.zig`, in `libsa_std.a`), not no-op stubs such as the
   embedded `sa_mem_free`/`pthread_join` shims. The stop condition in the task
   therefore does not apply. The asm-host implementation added here formats the
   actual integer into a static buffer and exposes it via a handle; its
   documented limit is one live fmt handle at a time (the shape uses exactly
   one), matching the existing host-symbol style recorded in
   `RESULT-ASM-SYMBOLS.md` §2.

## Fix

- `src/cli/build_asm_link.zig:162-235` — add `sa_fmt_i64`,
  `sa_fmt_buffer_data`, `sa_fmt_buffer_len`, `sa_fmt_buffer_free` to the
  embedded asm runtime stub. `sa_fmt_i64` writes base-N digits (decimal for the
  shape; negative values handled) into a 64-byte static buffer and returns
  handle 1; `sa_fmt_buffer_data` returns `buf+64-len`, `sa_fmt_buffer_len`
  returns the stored length, and `sa_fmt_buffer_free` releases the static
  handle (returns 0). Works for both `system` and `zigcc` drivers since both
  write the same stub source.
- `src/emit_x86/mod.zig:1282-1286` — add `sa_fmt_buffer_data` to
  `ptr_returning_calls` so `&<fmt data>` lowers to the pointer value.
- `src/emit_x86/peephole.zig:185-188` and regression test at `:331` — emit the
  register operands verbatim (single `%`) in store-load forwarding.

## Pass-after

```
$ zig-out/bin/sa build-asm tests/unit_test_arc_barrier123.sa \
    -o /tmp/seg72-repro/b123_<drv>_<opt>_after.exe \
    --asm-driver=<drv> --asm-opt=<opt>
$ /tmp/seg72-repro/b123_<drv>_<opt>_after.exe
```

| driver | `--asm-opt` | build rc | stdout bytes | run rc |
| --- | --- | ---: | --- | ---: |
| zigcc | off | 0 | `33 0a` (`3\n`) | 3 |
| zigcc | basic | 0 | `33 0a` (`3\n`) | 3 |
| system | off | 0 | `33 0a` (`3\n`) | 3 |
| system | basic | 0 | `33 0a` (`3\n`) | 3 |

LLVM control after the fix: `build-exe` rc=0, stdout `33 0a`, run rc=3;
`sa test` rc=0, 1 passed / 0 failed. The asm route now matches the canary
expectation for `build-exe`.

## Canary recheck (same AFTER binary)

| shape | driver | `--asm-opt` | build rc | stdout | run rc |
| --- | --- | --- | ---: | --- | ---: |
| hello | zigcc | off | 0 | `hello=42` | 0 |
| hello | zigcc | basic | 0 | `hello=42` | 0 |
| spawn42 | zigcc | off | 0 | `spawn42=42` | 0 |
| spawn42 | zigcc | basic | 0 | `spawn42=42` | 0 |
| hello | system | off | 0 | `hello=42` | 0 |
| hello | system | basic | 0 | `hello=42` | 0 |
| spawn42 | system | off | 0 | `spawn42=42` | 0 |
| spawn42 | system | basic | 0 | `spawn42=42` | 0 |

## Test boundary

- `zig test src/emit_x86/peephole.zig`: 1/1 passed —
  `store-load forward emits a single-percent register-to-register mov`.
- `zig build test --summary all`: 6 pre-existing environment failures
  (missing `wasm32-wasi` sa_std archive; JS/node matrix; ssh client vs system
  sshd; two fn-size guard limits; unix-socket sa_std tests); no asm-backend or
  fmt-related failure. Summary `77/84 steps succeeded (6 failed); 356/364 tests
  passed (2 skipped, 6 failed)`.
- No new files other than this report; no merge, no push, no other tree touched.
