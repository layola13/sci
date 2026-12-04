#!/usr/bin/env python3
"""段 41e-asm-simd 行为验收：b64dec / mfind 四个宿主符号。

只走 asm 路（emit_x86 -> as --64 -> ld -static -> run），固定测试向量
逐字节核对 stdout。用法：
  python3 verify_simd_symbols.py --prep
  python3 verify_simd_symbols.py
"""
import argparse
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import link_model as lm

# (仓内相对路径, 期望 stdout 逐字节)
CASES = [
    ("experiments/asm_exp/programs/sy_b64dec.sa",
     "3\n77\n97\n110\n2\n77\n97\n1\n77\n4\n4\n16\n65\n4\n0\n"),
    ("experiments/asm_exp/programs/sy_b64dec_simd.sa",
     "3\n4\n16\n65\n3\n4\n16\n65\n0\n0\n12\n"
     "0\n16\n131\n105\n183\n29\n211\n93\n183\n235\n191\n61\n"),
    ("experiments/asm_exp/programs/sy_mfind_u8.sa",
     "3\n10\n0\n10\n5\n0\n"),
    ("experiments/asm_exp/programs/sy_mfind_u32.sa",
     "2\n5\n0\n1\n0\n"),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prep", action="store_true")
    args = ap.parse_args()
    if args.prep or not lm.ARCHIVE.exists():
        lm.prep()

    ok_all = True
    for rel, exp in CASES:
        r = lm.link_one("simd", rel)
        exe = lm.OUT / (str(rel).replace("/", "__")[:-3] + ".exe")
        run_rc, out = r.get("run_rc"), b""
        if r["verdict"] == "PASS_LINK":
            a = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               timeout=30)
            run_rc, out = a.returncode, a.stdout
        exp_b = exp.encode()
        match = r["verdict"] == "PASS_LINK" and run_rc == 0 and out == exp_b
        ok_all = ok_all and match
        print(json.dumps(dict(file=rel, verdict=r["verdict"], asm_ms=round(r["ms"], 3),
                              run_rc=run_rc, expected=repr(exp_b), actual=repr(out),
                              match=bool(match)), ensure_ascii=False), flush=True)
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
