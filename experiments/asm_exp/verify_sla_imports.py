#!/usr/bin/env python3
"""ASM 段 3/3 语料验收：SLA 生成 .sa 的 import 宏展开。

只测 asm 路（emit_x86 -> as --64 -> ld -static -> run），不测 LLVM。
用法：python3 verify_sla_imports.py [SLA_GENERATED.sa ...]
默认语料：/media/vdb/vtest/proj/sla_val/main.sa
"""
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXP = ROOT / "experiments" / "asm_exp"
OUT = EXP / "out_t5_link"
EMIT = "/tmp/asm_emit_host"
LIBGCC = "/usr/lib/gcc/x86_64-linux-gnu/13/libgcc.a"
DEFAULT = ["/media/vdb/vtest/proj/sla_val/main.sa"]


def main():
    corpora = sys.argv[1:] or DEFAULT
    for src in corpora:
        src = pathlib.Path(src)
        tag = src.stem
        s = pathlib.Path("/tmp") / (tag + "_imports.s")
        o = pathlib.Path("/tmp") / (tag + "_imports.o")
        exe = pathlib.Path("/tmp") / (tag + "_imports.exe")
        t0 = time.perf_counter()
        r = subprocess.run([EMIT, str(src), str(s)], capture_output=True)
        if r.returncode != 0:
            print(f"{src}: EMIT_FAIL {r.stderr.decode()[:120]}")
            continue
        r = subprocess.run(["as", "--64", "-o", str(o), str(s)], capture_output=True)
        if r.returncode != 0:
            print(f"{src}: AS_FAIL {r.stderr.decode()[:120]}")
            continue
        r = subprocess.run(
            ["ld", "-static", "-o", str(exe),
             str(OUT / "entry_stub.o"), str(OUT / "sa_std_runtime.o"),
             str(o), str(OUT / "libsa_std_asm.a"), "-lc", LIBGCC],
            capture_output=True)
        if r.returncode != 0:
            print(f"{src}: LD_FAIL {r.stderr.decode()[:120]}")
            continue
        ms = (time.perf_counter() - t0) * 1000
        a = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=15)
        print(f"{src}: asm_ms={ms:.1f} run_rc={a.returncode} "
              f"stdout={a.stdout[:80]!r}")


if __name__ == "__main__":
    main()
