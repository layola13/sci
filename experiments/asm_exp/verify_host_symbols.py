#!/usr/bin/env python3
"""段 37-asm-host-symbols 验收器：只测 asm 路（emit_x86 -> as --64 -> ld -static -> run）。

用法：
  python3 verify_host_symbols.py --prep                       # 重建运行时/归档
  python3 verify_host_symbols.py programs/sy_fmt.sa "19900\n777\n42\n0\n"
  python3 verify_host_symbols.py --rel demos/js/974_sab_call_dest/main.sa "42\n0\n"

输出 JSON 行：file, verdict, asm_ms, run_rc, stdout（repr）, match。
"""
import argparse
import ast
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import link_model as lm


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prep", action="store_true")
    ap.add_argument("--rel", action="store_true", help="path is repo-relative (default: relative to this script)")
    ap.add_argument("corpus", nargs="?")
    ap.add_argument("expected", nargs="?", default=None)
    args = ap.parse_args()

    if args.prep or not lm.ARCHIVE.exists():
        lm.prep()

    if not args.corpus:
        return
    base = lm.ROOT if args.rel else os.path.dirname(os.path.abspath(__file__))
    rel = os.path.relpath(os.path.join(base, args.corpus), lm.ROOT)
    r = lm.link_one("probe", rel)
    exp = args.expected.encode().decode("unicode_escape").encode() if args.expected is not None else None
    m = re.search(r"stdout=(b'.*?')", r["detail"])
    actual = ast.literal_eval(m.group(1)) if m else None
    ok = exp is None or (r["verdict"] == "PASS_LINK" and
                         r.get("run_rc") == 0 and actual == exp)
    print(json.dumps(dict(file=rel, verdict=r["verdict"], asm_ms=round(r["ms"], 3),
                          stage=r["stage"], detail=r["detail"],
                          expected=None if exp is None else repr(exp),
                          actual=None if actual is None else repr(actual), match=bool(ok)),
                     ensure_ascii=False))


if __name__ == "__main__":
    main()
