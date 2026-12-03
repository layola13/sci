#!/usr/bin/env python3
"""SLA full-output verification (asm-only) with a freshly built sa_std archive.

The archive in out_t5_link may have been built by a different emitter version;
rebuild it with ASM_EMIT_BIN so the main program and sa_std share one semantics.

Usage: ASM_EMIT_BIN=/tmp/asm_emit_ptr python3 verify_sla.py [main.sa ...]
"""
import pathlib
import shutil
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import link_model as lm

TMP = pathlib.Path("/tmp/ptr_sla_link")
EXPECT = {"sla_val": 240, "sla_t100k": 238, "sla_t10k": None, "sla_t50k": None}


def main():
    corpora = [pathlib.Path(p) for p in sys.argv[1:]] or [
        pathlib.Path("/media/vdb/vtest/proj/sla_val/main.sa"),
        pathlib.Path("/media/vdb/vtest/proj/sla_t100k/main.sa"),
    ]
    if TMP.exists():
        shutil.rmtree(TMP)
    TMP.mkdir(parents=True)
    lm.OUT = TMP
    lm.prep()

    for src in corpora:
        s = TMP / (src.parent.name + ".s")
        o = TMP / (src.parent.name + ".o")
        exe = TMP / (src.parent.name + ".exe")
        t0 = time.perf_counter()
        r = lm.run([lm.EMIT_BIN, str(src), str(s)])
        if r.returncode != 0:
            print("%s: EMIT_FAIL %s" % (src, (r.stderr or b"")[:160].decode(errors="replace")))
            continue
        r = lm.run([lm.AS_BIN, "--64", "-o", str(o), str(s)])
        if r.returncode != 0:
            print("%s: AS_FAIL %s" % (src, (r.stderr or b"")[:160].decode(errors="replace")))
            continue
        r = lm.do_link(exe, [TMP / "entry_stub.o", TMP / "sa_std_runtime.o", o])
        if r.returncode != 0:
            print("%s: LD_FAIL %s" % (src, (r.stderr or r.stdout or b"")[:160].decode(errors="replace")))
            continue
        ms = (time.perf_counter() - t0) * 1000
        try:
            a = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20)
            rc, out = a.returncode, a.stdout[:80].decode(errors="replace")
        except subprocess.TimeoutExpired:
            rc, out = "timeout", ""
        want = EXPECT.get(src.parent.name)
        verdict = "PASS" if want is not None and rc == want else "MISMATCH"
        print("%s: asm_ms=%.1f run_rc=%s want=%s stdout=%r %s" %
              (src, ms, rc, want, out, verdict), flush=True)


if __name__ == "__main__":
    main()
