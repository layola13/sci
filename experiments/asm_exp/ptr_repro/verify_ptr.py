#!/usr/bin/env python3
"""Queue 41b verification (asm-only, never LLVM).

  1. two minimal repros  -> expected rc 42 / 7
  2. affected demo family (965/966/969/970/971/974/184)
  3. full DEMOS sweep, verdict set compared against RESULT_ALL_DEMOS.md baseline

Usage:
    ASM_EMIT_BIN=/tmp/asm_emit_ptr python3 verify_ptr.py [--full]
"""
import argparse
import collections
import json
import os
import pathlib
import re
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import link_model as lm

ROOT = lm.ROOT
OUT = lm.OUT
BASELINE = lm.EXP / "RESULT_ALL_DEMOS.md"
RESULT = HERE / "verify_ptr.json"

MINIMS = [
    ("min_param_ptr", 42),
    ("min_ptr_slot", 7),
]
AFFECTED = [
    "demos/js/965_task_spawn_join/main.sa",
    "demos/c/965_tls_config/main.sa",
    "demos/rosetta/965_npm_handle_ctor_method/main.sa",
    "demos/js/966_chan_rendezvous/main.sa",
    "demos/c/966_sockopt_loopback/main.sa",
    "demos/rosetta/966_npm_handle_string_out/main.sa",
    "demos/js/969_task_sleep_order/main.sa",
    "demos/js/970_sync_mutex_contention/main.sa",
    "demos/js/971_sync_waitgroup/main.sa",
    "demos/c/974_sab_call_dest/main.sa",
    "demos/js/974_sab_call_dest/main.sa",
    "demos/c/184_pthread_spawn_join/main.sa",
    "demos/js/184_pthread_spawn_join/main.sa",
    "demos/rosetta/184_pthread_spawn_join/main.sa",
]


def link_emit_sa(sa_path, stem):
    asm_s = OUT / (stem + ".s")
    asm_o = OUT / (stem + ".o")
    exe = OUT / (stem + ".exe")
    t0 = time.perf_counter()
    r = lm.run([lm.EMIT_BIN, str(sa_path), str(asm_s)])
    if r.returncode != 0:
        return None, "emit rc=%d %s" % (r.returncode, (r.stderr or b"")[:120].decode(errors="replace"))
    r = lm.run([lm.AS_BIN, "--64", "-o", str(asm_o), str(asm_s)])
    if r.returncode != 0:
        return None, "as rc=%d %s" % (r.returncode, (r.stderr or b"")[:120].decode(errors="replace"))
    r = lm.do_link(exe, [OUT / "entry_stub.o", OUT / "sa_std_runtime.o", asm_o])
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace")
        undef = sorted(set(lm.UNDEF_RE.findall(err)))
        return None, "ld undefined=%s" % ",".join(undef[:6]) if undef else "ld rc=%d" % r.returncode
    try:
        a = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=2)
        rc, out = a.returncode, a.stdout[:80].decode(errors="replace")
    except subprocess.TimeoutExpired:
        rc, out = "timeout", ""
    return dict(rc=rc, stdout=out, ms=round((time.perf_counter() - t0) * 1000, 3)), None


def baseline_verdicts():
    """Parse per-file verdicts from the existing RESULT_ALL_DEMOS.md."""
    rows = {}
    for line in BASELINE.read_text(errors="replace").splitlines():
        m = re.match(r"\| (demos/[^|]+\.sa) \| ([A-Z_]+) \|", line)
        if m:
            rows[m.group(1)] = m.group(2)
    return rows


def collect_demos():
    files = []
    for f in sorted((ROOT / "demos").rglob("*.sa")):
        rel = f.relative_to(ROOT)
        tag = rel.parts[1] if len(rel.parts) > 1 else "demos"
        files.append((tag, str(rel)))
    return files


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--full", action="store_true", help="run the full DEMOS sweep")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)

    report = {"minims": [], "affected": [], "full": None}

    for stem, want in MINIMS:
        sa = HERE / (stem + ".sa")
        got, err = link_emit_sa(sa, "ptr_" + stem)
        ok = got is not None and got["rc"] == want
        report["minims"].append(dict(name=stem, want=want, got=got, error=err, ok=ok))
        print("%-14s want=%-3s got=%-4s %s" % (stem, want, got["rc"] if got else err, "PASS" if ok else "FAIL"), flush=True)

    for rel in AFFECTED:
        stem = "ptr_" + rel.replace("/", "__")[:-3]
        got, err = link_emit_sa(ROOT / rel, stem)
        report["affected"].append(dict(rel=rel, got=got, error=err))
        print("%-50s rc=%-6s stdout=%r" % (rel, got["rc"] if got else err, got["stdout"] if got else ""), flush=True)

    if args.full:
        before = baseline_verdicts()
        after = {}
        t0 = time.perf_counter()
        for tag, rel in collect_demos():
            r = lm.link_one(tag, pathlib.Path(rel))
            after[rel] = r["verdict"]
        elapsed = time.perf_counter() - t0
        new_fails = {}
        for rel, v in after.items():
            b = before.get(rel, "MISSING")
            if (v.startswith("GAP") and not b.startswith("GAP")) or (v == "HOST" and b != "HOST"):
                new_fails[rel] = (b, v)
        report["full"] = dict(elapsed_s=round(elapsed, 1),
                              counts=dict(collections.Counter(after.values())),
                              baseline=dict(collections.Counter(before.values())),
                              new_failures=new_fails)
        print("full sweep %.1fs counts=%s" % (elapsed, report["full"]["counts"]), flush=True)
        print("baseline counts=%s" % report["full"]["baseline"], flush=True)
        print("NEW FAILURES: %s" % (new_fails if new_fails else "none"), flush=True)

    RESULT.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print("wrote", RESULT)
    return 0 if all(r["ok"] for r in report["minims"]) and not (report["full"] and report["full"]["new_failures"]) else 1


if __name__ == "__main__":
    sys.exit(main())
