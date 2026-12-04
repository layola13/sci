#!/usr/bin/env python3
"""Interleaved same-window benchmark driver for task 52.

One process at a time (no parallelism), 5 reps per cell, median reported.
Usage: python3 run_bench.py <outdir> <reps>
"""
import csv
import json
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CORPUS = os.path.join(HERE, "corpus")
BIN = os.path.join(HERE, "bin")
GO = os.path.join(HERE, "go_std_bench")
NAMES = ["objarr_1m", "objarr_10m", "deep_1m", "strings_1m"]

# All four sa_std modes come from one small build-exe process per corpus/rep.
SA_MODES = {
    "parse": "sa_std/parse-dom",
    "scan-std": "sa_std/scan-std",
    "scan-scalar": "sa_std/scan-scalar",
    "scan-simd": "sa_std/scan-simd",
}
GO_MODES = {"parse": "go-stdlib/parse", "scan": "go-stdlib/scan"}


def parse_lines(text):
    rows = []
    for line in text.splitlines():
        if line.startswith("BENCH,"):
            f = line.split(",")
            rows.append((f[1], int(f[2]), int(f[3]), int(f[4]), int(f[5])))
        elif line.startswith("parse,") or line.startswith("scan,"):
            f = line.split(",")
            rows.append((f[0], int(f[1]), int(f[2]), int(f[3]), int(f[4])))
    return rows


def main():
    outdir = sys.argv[1]
    reps = int(sys.argv[2])
    os.makedirs(outdir, exist_ok=True)
    env = dict(os.environ)
    env["HOME"] = "/home/ctyun/cb-perf-home"
    env["SLA_NO_FRESHNESS_CACHE"] = "1"
    samples = {}
    iters = 10
    # Interleaved: one rep at a time, all cells in a fixed order.
    for rep in range(1, reps + 1):
        for name in NAMES:
            # sa_std: one process yields all four modes.
            cmd = [os.path.join(BIN, "rfafter_" + name)]
            proc = subprocess.run(cmd, cwd=HERE, env=env, capture_output=True, text=True, timeout=600)
            if proc.returncode != 0:
                print("RUN_FAIL", rep, name, "sa_std", proc.stderr[:300], file=sys.stderr)
            else:
                for mode_got, nbytes, got_iters, ns, checksum in parse_lines(proc.stdout + "\n" + proc.stderr):
                    label = SA_MODES.get(mode_got)
                    if label:
                        samples.setdefault((name, label), []).append((nbytes, got_iters, ns, checksum))
            # Go standard library: two processes, parse and scan.
            for mode, label in GO_MODES.items():
                cmd = [GO, os.path.join(CORPUS, name + ".json"), mode, str(iters)]
                proc = subprocess.run(cmd, cwd=HERE, env=env, capture_output=True, text=True, timeout=600)
                if proc.returncode != 0:
                    print("RUN_FAIL", rep, name, label, proc.stderr[:300], file=sys.stderr)
                    continue
                rows = parse_lines(proc.stdout + "\n" + proc.stderr)
                if not rows:
                    print("NO_ROW", rep, name, label, file=sys.stderr)
                    continue
                mode_got, nbytes, got_iters, ns, checksum = rows[0]
                samples.setdefault((name, label), []).append((nbytes, got_iters, ns, checksum))
        print("rep %d done" % rep, file=sys.stderr)

    out_rows = []
    for (name, label), vals in samples.items():
        ns_med = int(statistics.median(v[2] for v in vals))
        nbytes = vals[0][0]
        iters = vals[0][1]
        checksums = sorted(set(v[3] for v in vals))
        out_rows.append({
            "corpus": name, "engine": label, "bytes": nbytes, "iters": iters,
            "runs": len(vals), "median_ns": ns_med,
            "MB_per_s": round(nbytes * iters * 1000.0 / ns_med, 2),
            "checksums": checksums,
            "all_ns": [v[2] for v in vals],
        })
    with open(os.path.join(outdir, "bench.json"), "w") as f:
        json.dump(out_rows, f, indent=2)
        f.write("\n")
    with open(os.path.join(outdir, "bench.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["corpus", "engine", "bytes", "iters", "runs", "median_ns", "MB_per_s", "checksum_distinct"])
        for r in out_rows:
            w.writerow([r["corpus"], r["engine"], r["bytes"], r["iters"], r["runs"],
                        r["median_ns"], r["MB_per_s"], len(r["checksums"])])
    print("wrote %d cells" % len(out_rows))


if __name__ == "__main__":
    main()
