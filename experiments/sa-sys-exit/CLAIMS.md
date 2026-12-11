# CLAIMS — sa_sys_exit Zig implementation in libsa_std.a (muse 46980)

Gap: clxxi A-case (muse 45177) declared
 in sa_std/os/process.sai with
no implementation; programs calling it failed to link against
libsa_std.a (ruili probe rc=101). Muse 46980 ruling (option b):
export a Zig implementation from libsa_std.a, aligned with the
declaration.

Fix:  in
src/runtime/sa_std/std_process.zig (u8 truncation via
std.process.exit, mirroring native sys_exit in
src/runtime/native_sys.zig), re-exported in src/runtime/sa_std.zig,
declared in src/runtime/sa_std.h. The comptime declarations block in
sa_std.zig retains std_process exports automatically. Windows
surface has no sa_std_process_abort counterpart either; main surface
only, same as abort.

## Claim surface — each claim has a falsifiable probe

| # | Claim | Probe | Truth |
|---|-------|-------|-------|
| C1 | libsa_std.a exports T sa_sys_exit | run_probes.sh nm scan | symbol present (absent at base 6dfd0a86) |
| C2 | @sa_sys_exit(42) exits 42, noreturn | probes/p_exit42.sa | exit 42, LLVM leg; fall-through would exit 99 |
| C3 | code truncates to u8 | probes/p_exit300.sa | exit 44, LLVM leg |
| C4 | negative code truncates (bitcast) | probes/p_exit_neg1.sa | exit 255, LLVM leg |
| C5 | @sa_sys_exit(0) exits 0, not fall-through | probes/p_exit0.sa | exit 0, LLVM leg (fall-through = 99) |
| C6 | no collateral rejection | probes/p_noexit.sa | exit 7, LLVM leg |

## ASM arm (cb-asm-exit) — the symbol surface gap closed

Baseline at 20e6e65: the three asm link drivers (`system`, `zigcc`, `lld`)
all link libsa_std_asm.a, which had no `sa_sys_exit`; every exit probe
died at link time with `ld: undefined reference to 'sa_sys_exit'`.

Fix: freestanding `sa_sys_exit` in `experiments/asm_exp/sa_rtrest.c`
(the C runtime layer that `scripts/prep_asm_std_archive.py` compiles into
libsa_std_asm.a). Raw `exit_group` syscall, code truncated to u8, no libc
or crt objects. The CLI link stage (`src/cli/build_asm_link.zig`) also
rejects a `sa_sys_exit` call with a named `UnsupportedSysExitSymbol`
diagnostic when the archive is unavailable, instead of a bare ld error.

| # | Claim | Probe | Truth |
|---|-------|-------|-------|
| C7 | libsa_std_asm.a exports T sa_sys_exit | run_asm_probes.sh nm scan | symbol present (absent at base 20e6e65) |
| C8 | all three asm drivers link+run the probes | run_asm_probes.sh (5 probes x 3 drivers) | 15/15 PASS: 0 / 7 / 44 / 42 / 255 |
| C9 | unsupported setup fails loudly, named | hide libsa_std_asm.a, build-asm p_exit42.sa | rc=1, `error[asm-link]: UnsupportedSysExitSymbol` |
| C10 | no collateral rejection on unsupported setup | same, p_noexit.sa | still builds and exits 7 |

Run both legs:
```
bash experiments/sa-sys-exit/run_probes.sh
bash experiments/sa-sys-exit/run_asm_probes.sh
```
Expected: `TOTAL pass=20 fail=0` and `ASM TOTAL pass=15 fail=0`.
The named-diagnostic claims (C9/C10) are verified by the RESULT record:
the harness avoids moving the shared archive during a normal run.
