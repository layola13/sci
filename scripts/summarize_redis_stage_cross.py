#!/usr/bin/env python3
"""Summarize full 2^3 original-backend stage crosses (CPU only; no server score)."""
import csv
import itertools
import math
from collections import defaultdict
from pathlib import Path
from statistics import median
import sys


def summarize(path):
    by_cell = defaultdict(dict)
    all_tags = {"".join(x) for x in itertools.product("AL", repeat=3)}
    for row in csv.DictReader(path.open()):
        key = (row["command"], row["link_layout"], int(row["cycle"]))
        tag = row["parse_classify_exec"]
        value = float(row["cpu_ns_per_request"])
        if tag in by_cell[key] or not math.isfinite(value) or value <= 0:
            raise ValueError("duplicate or invalid sample in " + str(key))
        by_cell[key][tag] = value
    if not by_cell:
        raise ValueError("no samples")
    ref = set(next(iter(by_cell.values())))
    if ref != all_tags and ref != all_tags | {"separate-ASM", "separate-LLVM"}:
        raise ValueError("incomplete 2^3 stage cross or missing independent pure arm")
    cycles = sorted({c for _, _, c in by_cell})
    keys = set(itertools.product(("GET", "INCR"), ("asm-first", "llvm-first"), cycles))
    if set(by_cell) != keys or cycles != list(range(1, len(cycles) + 1)) or not all(set(v) == ref for v in by_cell.values()):
        raise ValueError("incomplete command/link order/cycle set")
    for command in ("GET", "INCR"):
        results, diffs = defaultdict(list), defaultdict(list)
        for (cmd, _, _), times in sorted(by_cell.items()):
            if cmd != command:
                continue
            results["full"].append(times["AAA"] - times["LLL"])
            if "separate-ASM" in ref:
                results["separate"].append(times["separate-ASM"] - times["separate-LLVM"])
            totals = []
            for j, stage in enumerate(("parse", "classify", "execute")):
                value = 0.
                for other in itertools.product("AL", repeat=2):
                    tags = list(other)
                    tags.insert(j, "A")
                    a = times["".join(tags)]
                    tags[j] = "L"
                    delta = a - times["".join(tags)]
                    # Average marginal over all six orders of swapping the family.
                    n = other.count("A")
                    value += (math.factorial(n) * math.factorial(2-n) / 6) * delta
                    diffs[stage].append(delta)
                results[stage].append(value)
                totals.append(value)
            if not math.isclose(sum(totals), results["full"][-1], abs_tol=1e-7):
                raise ValueError("factor contributions do not conserve full within-cell gap")
        print(command, "(ASM minus LLVM, thread CPU ns/request)")
        for group, table in (("within-cell", results), ("raw two-arm swaps", diffs)):
            for stage, values in table.items():
                print(f"  {group} {stage}: {median(values):.2f} "
                      f"[{min(values):.2f}, {max(values):.2f}], positive={sum(x > 0 for x in values)}/{len(values)}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: summarize_redis_stage_cross.py cross.csv")
    summarize(Path(sys.argv[1]))
