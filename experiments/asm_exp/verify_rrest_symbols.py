#!/usr/bin/env python3
"""段 41g-rrest 验收：剩余 34 枚 sa_std 运行时符号（8 族行为语料）。

只走 asm 路（emit_x86 -> as --64 -> ld -static -> run），不调用 LLVM。
语料逐个串行，stdout 逐字节核对。

用法：
  ASM_EMIT_BIN=/tmp/asm_emit_rrest python3 verify_rrest_symbols.py --prep
  ASM_EMIT_BIN=/tmp/asm_emit_rrest python3 verify_rrest_symbols.py
"""
import json
import os
import pathlib
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import link_model as lm

CASES = [
    ("esc",       "24\n38\n59\nESC_OK\n"),
    ("select",    "1\n1\n1\n1\nSEL_OK\n"),
    ("coop",      "0\n0\nCOOP_OK\n"),
    ("math",      "1\n1\n1\n1\n1\n1\n1\nMATH_OK\n"),
    ("global",    "5\n8\n6\n0\n0\n0\nGLB_OK\n"),
    ("fs",        "0\n1\n0\n1\n0\n4\n97\n98\n99\n10\nFS_OK\n"),
    ("multipart", "0\n2\n0\n1\n49\n0\n1\n97\n0\n5\n120\n116\n0\n0\n0\n0\n"
                  "1\n109\n0\n1\n0\n2\nMP_OK\n"),
    ("compress",  "0\n1\n0\n46\n31\n139\n0\n23\n104\n111\nCMP_OK\n"),
]


def main():
    prep = "--prep" in sys.argv
    if prep or not lm.ARCHIVE.exists():
        lm.prep()

    # fs 语料固定输入；清掉旧输出避免上次残留权限干扰。
    pathlib.Path("/tmp/rrfs.txt").write_bytes(b"abc\n")
    for stale in ("/tmp/rrfs_out.txt", "/tmp/rrfs_out.tx"):
        try:
            pathlib.Path(stale).unlink()
        except FileNotFoundError:
            pass

    ok_all = True
    for name, exp in CASES:
        rel = "experiments/asm_exp/programs/sy_rrest_%s.sa" % name
        r = lm.link_one("rrest", rel)
        exp_b = exp.encode()
        out = b""
        rc = r.get("run_rc")
        if r["verdict"] == "PASS_LINK":
            exe = lm.OUT / (str(rel).replace("/", "__")[:-3] + ".exe")
            a = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               timeout=30)
            rc, out = a.returncode, a.stdout
        match = (r["verdict"] == "PASS_LINK" and rc == 0 and out == exp_b)
        ok_all = ok_all and match
        print(json.dumps(dict(file=rel, verdict=r["verdict"], asm_ms=round(r["ms"], 3),
                              run_rc=rc, expected=repr(exp_b), actual=repr(out),
                              match=bool(match)), ensure_ascii=False), flush=True)
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
