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

Run:  from the repo root
with a ReleaseFast  built in this tree. Expected TOTAL pass=5
fail=0. System-driver asm leg is reported only: asm drivers link
libsa_std_asm.a, which has no sa_sys_exit (stub archive gap, separate
surface); main 6dfd0a86 has no hosted asm driver (invalid
--asm-driver; hosted lives in the unmerged dot stack).
