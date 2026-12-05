#!/usr/bin/env python3
"""Cold-cache, interleaved same-window bench for the seg-63 SA-source JSON DOM.

Usage: python3 run_bench_seg63.py <bindir> <outdir> <reps>

The two SA drivers print 4 raw little-endian u64 words (bytes, iters, ns,
checksum); the Go driver prints the existing parse CSV line. The timed
region of both SA drivers calls only @sla__json_dom_checksum, which was
emitted from sa_std/encoding/json_dom_sa.sla by the selected backend.
"""
import csv
import json
import os
import statistics
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CORPUS = os.path.join(HERE, "corpus")
NAMES = ["objarr_1m", "objarr_10m", "deep_1m", "strings_1m"]
ITERS = 10


def main():
    bindir, outdir, reps = sys.argv[1], sys.argv[2], int(sys.argv[3])
    os.makedirs(outdir, exist_ok=True)
    go = os.path.join(bindir, "go_std_bench")
    env = dict(os.environ)
    env["SLA_NO_FRESHNESS_CACHE"] = "1"
    env["HOME"] = os.environ.get("SEG63_HOME", env["HOME"])

    samples = {}
    for rep in range(1, reps + 1):
        for name in NAMES:
            for label, exe in (("asm", "dom_asm_" + name), ("llvm", "dom_llvm_" + name)):
                cmd = [os.path.join(bindir, exe)]
                proc = subprocess.run(cmd, cwd=bindir, env=env, capture_output=True, timeout=900)
                if proc.returncode != 0 or len(proc.stdout) < 32:
                    print("RUN_FAIL", rep, name, label, proc.returncode, proc.stderr[-200:], file=sys.stderr)
                    continue
                nbytes, iters, ns, checksum = struct.unpack("<4Q", proc.stdout[:32])
                samples.setdefault((name, label), []).append((nbytes, iters, ns, checksum))
            cmd = [go, os.path.join(CORPUS, name + ".json"), "parse", str(ITERS)]
            proc = subprocess.run(cmd, cwd=bindir, env=env, capture_output=True, text=True, timeout=900)
            if proc.returncode != 0:
                print("RUN_FAIL", rep, name, "go", proc.returncode, proc.stderr[-200:], file=sys.stderr)
                continue
            fields = [l for l in proc.stdout.splitlines() if l.startswith("parse,")][0].split(",")
            samples.setdefault((name, "go"), []).append(
                (int(fields[1]), int(fields[2]), int(fields[3]), int(fields[4])))
        print("rep %d done" % rep, file=sys.stderr)

    rows = []
    for (name, label), vals in samples.items():
        ns_med = int(statistics.median(v[2] for v in vals))
        nbytes = vals[0][0]
        iters = vals[0][1]
        checksums = sorted(set(v[3] for v in vals))
        rows.append({
            "corpus": name, "engine": label, "bytes": nbytes, "iters": iters,
            "runs": len(vals), "median_ns": ns_med,
            "MB_per_s": round(nbytes * iters * 1000.0 / ns_med, 2),
            "checksums": checksums, "all_ns": [v[2] for v in vals],
        })

    with open(os.path.join(outdir, "bench.json"), "w") as f:
        json.dump(rows, f, indent=2)
        f.write("\n")
    with open(os.path.join(outdir, "bench.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["corpus", "engine", "bytes", "iters", "runs", "median_ns",
                    "MB_per_s", "checksum_distinct"])
        for r in rows:
            w.writerow([r["corpus"], r["engine"], r["bytes"], r["iters"], r["runs"],
                        r["median_ns"], r["MB_per_s"], len(r["checksums"])])
    print("wrote %d cells" % len(rows))


if __name__ == "__main__":
    main()
