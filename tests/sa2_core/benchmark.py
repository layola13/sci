#!/usr/bin/env python3
"""Matched Linux x86-64 text builds. Run in an exclusive performance window."""
import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import statistics
import sys
import time

from accept import EX, ROOT, build, fresh, require, run

def ms(start):
    return (time.perf_counter_ns() - start) / 1e6

def median(seq):
    return round(statistics.median(seq), 3)

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for flag in ("sa", "before", "after", "work"):
        ap.add_argument("--" + flag, type=Path, required=True)
    ap.add_argument("--pairs", type=int, default=8)
    args = ap.parse_args()
    if args.pairs < 4 or args.pairs % 2:
        ap.error("use an even number of measured pairs, at least four")
    sa, before, after = (p.resolve() for p in (args.sa, args.before, args.after))
    work = fresh(args.work)
    sources = [("branch", EX / "if_else_return.sa2", 11), ("loop", EX / "for_sum.sa2", 15)]
    report = {"machine": platform.machine(), "affinity": sorted(os.sched_getaffinity(0)), "pairs": args.pairs,
              "load_before": os.getloadavg(), "build_ms": {}, "expand_ms": {}}
    for label, source, code in sources:
        times = {"asm": [], "llvm": []}
        for i in range(-1, args.pairs):
            # One warmup pair, then AB / BA. No arm builds or runs concurrently.
            order = ["asm", "llvm"] if i % 2 == 0 else ["llvm", "asm"]
            for engine in order:
                wd = work / f"{label}-{i+1}-{engine}"
                wd.mkdir()
                src, flat, out = wd / "in.sa2", wd / "in.sa", wd / "bin"
                shutil.copyfile(source, src)
                t = time.perf_counter_ns()
                require([after, src, flat], wd)
                # The raw ASM emitter is not a verifier. Give both arms
                # the same upfront SA check; never run an unchecked binary.
                require([sa, "check", flat], wd)
                build(sa, flat, out, engine, wd)
                elapsed = ms(t)
                r = run([out], wd)
                if (r.returncode, r.stdout, r.stderr) != (code, b"", b""):
                    raise ValueError(f"{label}/{engine}: output oracle failed")
                if i >= 0:
                    times[engine].append(round(elapsed, 3))
        report["build_ms"][label] = {"samples": times, "median": {k: median(v) for k,v in times.items()},
             "paired_llvm_over_asm": round(statistics.median(b / a for a,b in zip(times["asm"],times["llvm"])), 3)}
    # A real ~2K-line library rewrite, not an invented synthetic scale ladder.
    source = ROOT / "experiments/sa2/util/hashmap.util.s12.sa2"
    exp_times = {"baseline": [], "candidate": []}
    for i in range(-1, args.pairs):
        seq = [("baseline", before), ("candidate", after)]
        for tag, exp in (seq if i % 2 == 0 else reversed(seq)):
            dest = work / f"hashmap-{tag}-{i+1}.sa"
            t = time.perf_counter_ns()
            require([exp, source, dest], work)
            elapsed = ms(t)
            if i >= 0:
                exp_times[tag].append(round(elapsed, 3))
    report["expand_ms"] = {"source": str(source.relative_to(ROOT)), "lines": len(source.read_bytes().splitlines()),
                           "samples": exp_times, "median": {k: median(v) for k,v in exp_times.items()}}
    report["load_after"] = os.getloadavg()
    (work / "receipt.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))

if __name__ == "__main__":
    main()
