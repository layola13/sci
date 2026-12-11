# asm ownership gate (muse 48662)

Finding (48605 census): hosted asm route accepted MemoryLeak /
UseAfterMove / BorrowConflict shapes the LLVM checker rejects, because
executeBuildAsm never called compileSource and emit_x86 consumed raw
source text.

Fix: program-mode build-asm (not --lib) runs compileSource first and
prints the same trap report as other backends, rc=1, before emitting.
--lib module fragments skip the gate (sa_std archive prep emits one
module at a time; a lone module is not a whole program).

Harness: run.sh checks the four demos/support trap cases pinned in
tests/golden/trap_baseline.zig against LLVM truth on both hosted and
plain build-asm, plus one good program (p18, exit 7 both routes).
