#!/usr/bin/env python3
"""Segment 52 regression — minimal corpus for the t100k asm-route SIGSEGV.

Corpus: programs/sy_vec_realloc_arena.sa (16384 incremental sa_vec_push
u64 elements -> ~256 KiB of sa_mem_realloc demand).

Before the runtime fix (64 KiB realloc arena): asm route rc=139 / zero stdout.
After the fix (8 MiB arena): asm route rc=42, stdout byte-identical to LLVM.

Requires prepared link objects in out_t5_link (link_model.py --prep),
a source-built standalone emitter (ASM_EMIT_BIN) and the sa CLI (SA_BIN).
"""
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import link_model as lm  # noqa: E402

ROOT = HERE.parents[1]
SRC = HERE / "programs" / "sy_vec_realloc_arena.sa"
EMIT = pathlib.Path(os.environ.get("ASM_EMIT_BIN", "/tmp/asm_emit_t5"))
SA = pathlib.Path(os.environ.get("SA_BIN", ROOT / "zig-out" / "bin" / "sa"))
EXPECT_RC = 42


def run(argv, **kw):
    return subprocess.run([str(a) for a in argv], stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, **kw)


def main():
    with tempfile.TemporaryDirectory(prefix="t100k_segv_") as td:
        work = pathlib.Path(td)
        # Rebuild the runtime object from the *current* link_model.py source,
        # so this check tracks the fixed runtime rather than a stale .o.
        rt_s = work / "sa_std_runtime.s"
        rt_s.write_text(lm.RUNTIME_STUB)
        rt_o = work / "sa_std_runtime.o"
        r = run([lm.AS_BIN, "--64", "-o", rt_o, rt_s])
        if r.returncode:
            print("AS runtime failed:", r.stderr.decode()[:400])
            return 2

        asm_s = work / "min.s"
        asm_o = work / "min.o"
        r = run([EMIT, SRC, asm_s])
        if r.returncode:
            print("emit failed:", (r.stderr or r.stdout).decode()[:400])
            return 2
        r = run([lm.AS_BIN, "--64", "-o", asm_o, asm_s])
        if r.returncode:
            print("as failed:", r.stderr.decode()[:400])
            return 2

        asm_exe = work / "min.asmexe"
        r = lm.do_link(asm_exe, [lm.OUT / "entry_stub.o", rt_o, asm_o])
        if r.returncode:
            print("ld failed:", r.stderr.decode()[:400])
            return 2

        env = dict(os.environ, HOME="/home/ctyun/cb-perf-home",
                   SA_PLUGIN_DEV="1", SLA_NO_FRESHNESS_CACHE="1")
        llvm_exe = work / "min.llvmexe"
        r = run([SA, "build-exe", SRC, "-o", llvm_exe, "--no-incremental"], env=env)
        if r.returncode:
            print("llvm build failed:", (r.stderr or r.stdout).decode()[:400])
            return 2

        a = run([asm_exe], timeout=20)
        b = run([llvm_exe], timeout=20)
        ok = (a.returncode == b.returncode == EXPECT_RC and a.stdout == b.stdout)
        print("asm rc=%d stdout=%dB | llvm rc=%d stdout=%dB | %s" % (
            a.returncode, len(a.stdout), b.returncode, len(b.stdout),
            "PASS" if ok else "FAIL"))
        return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
