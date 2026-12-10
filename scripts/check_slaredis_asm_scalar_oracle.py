#!/usr/bin/env python3
"""Check the *actual* generated x86-64 Redis functions, not a handwritten approximation.

Requires Linux x86-64, a C compiler, the pinned slaredis app and ordinary
before/candidate hosted assembly outputs as specified in the companion report.
"""
import argparse
import os
from pathlib import Path
import platform
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FUNCTIONS = ("sla__siphash13_span", "sla__parse_i64_range__sret")


def extract(text, symbol):
    start = text.index("\n" + symbol + ":\n") + 1
    step = start + len(symbol) + 1
    end = re.search(r"^[\w.$]+:\n    pushq %rbp\n", text[step:], re.MULTILINE)
    if end is None:
        raise ValueError(f"missing next function boundary after {symbol}")
    return text[start:step + end.start()]


def check(before, candidate, work_dir, cc, before_has_homes=False):
    if (platform.system(), platform.machine()) != ("Linux", "x86_64"):
        raise SystemExit("requires Linux x86-64; not a passing test on other targets")
    work_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="scalar-check-", dir=work_dir) as t:
        work = Path(t)
        parts = []
        for tag, path in (("before", before), ("after", candidate)):
            text = path.read_text()
            for symbol in FUNCTIONS:
                body = extract(text, symbol)
                pushes = re.findall(r"^    pushq %(rbx|r1[2-5])$", body, re.MULTILINE)
                expect_homes = tag == "after" or before_has_homes
                if bool(pushes) != expect_homes or len(set(pushes)) != len(pushes):
                    raise ValueError(f"{tag}/{symbol}: unexpected preserved register prologue {pushes}")
                print(f"{tag}/{symbol}: frame references={body.count('(%rbp)')}, register homes={len(pushes)}", flush=True)
                name = f"{tag}_{symbol}"
                out = work / (name + ".S")
                out.write_text(".text\n.globl " + name + "\n" + body.replace(symbol, name) +
                               '\n.section .note.GNU-stack,"",@progbits\n')
                parts.append(out)
        exe = work / "ordinary-scalar-check"
        subprocess.run([cc, "-O2", str(ROOT/"tests/hosted-scalar/reference.c"), *map(str, parts), "-o", str(exe)], check=True)
        subprocess.run([str(exe)], check=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("--before", "--candidate", "--work-dir"):
        p.add_argument(arg, type=Path, required=True)
    p.add_argument("--cc", default=os.getenv("CC", "cc"))
    p.add_argument("--before-has-homes",action="store_true",
                   help="the pinned control already uses verified nonvolatile register homes")
    opts = p.parse_args()
    check(opts.before, opts.candidate, opts.work_dir, opts.cc, opts.before_has_homes)
