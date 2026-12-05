#!/usr/bin/env python3
"""51d step-0 census: flattened per-function and per-file instruction counts.

Corpora: sci tests, sci sa_std, sa_plugin_sla tests/demos.
.sla sources are first compiled to SA text with the SLA plugin; the census
tool then measures FlattenResult instruction spans, i.e. the exact same point
the compiler guard uses. Run serially under an address-space guard.
"""
import json
import os
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
SA = ROOT / "zig-out/bin/sa"
CENSUS = ROOT / "zig-out/bin/fn-size-census"
PLUGIN_ROOT = pathlib.Path("/media/vdb/sa_all/sa_plugin_sla")
WORK = pathlib.Path("/tmp/fnsize_census")
OUT = ROOT / "experiments/asm_exp/fnsize"

ENV = dict(os.environ)
ENV.update({
    "HOME": "/home/ctyun/cb-perf-home",
    "SA_PLUGIN_DEV": "1",
    "SLA_NO_FRESHNESS_CACHE": "1",
})


def collect():
    rows = []
    for label, root in (("sci-tests", ROOT / "tests"),
                        ("sa-std", ROOT / "sa_std"),
                        ("sla-plugin", PLUGIN_ROOT / "tests"),
                        ("sla-plugin", PLUGIN_ROOT / "demos")):
        if not root.exists():
            continue
        for p in sorted(root.rglob("*")):
            if not p.is_file() or p.suffix not in (".sa", ".sla", ".sal"):
                continue
            if any(part in (".zig-cache", ".sa_cache", ".sla-cache", "zig-out") for part in p.parts):
                continue
            rows.append((label, p, PLUGIN_ROOT if label == "sla-plugin" else ROOT))
    return rows


def limit_memory():
    import resource
    resource.setrlimit(resource.RLIMIT_AS, (8_000_000_000, 8_000_000_000))


def generate_sla(label, src, project_root, idx):
    target = WORK / label / ("%05d.sa" % idx)
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() and target.stat().st_size > 0:
        return target
    try:
        r = subprocess.run(
            [str(SA), "sla", "build", str(src), "--out", str(target)],
            cwd=str(project_root), env=ENV, timeout=90,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            preexec_fn=limit_memory,
        )
    except subprocess.TimeoutExpired:
        return None
    if r.returncode != 0 or not target.exists():
        return None
    return target


def main():
    only_sa = "--only-sa" in sys.argv
    prepare_only = "--prepare" in sys.argv
    analyze_only = "--analyze" in sys.argv
    rows = collect()
    print("collected %d source files" % len(rows), flush=True)
    WORK.mkdir(parents=True, exist_ok=True)

    manifest = WORK / "manifest.txt"
    generated = 0
    failed = 0
    with manifest.open("w", encoding="utf-8") as fh:
        for label, src, project_root in rows:
            if src.suffix == ".sla" and not only_sa:
                gen = generate_sla(label, src, project_root, generated + failed)
                if gen is None:
                    failed += 1
                    continue
                generated += 1
                fh.write("%s\t%s\n" % (label, gen))
            elif src.suffix in (".sa", ".sal"):
                fh.write("%s\t%s\n" % (label, src))
    print("generated %d .sla -> .sa, %d generation failures" % (generated, failed), flush=True)
    if prepare_only:
        return

    log = WORK / "census.jsonl"
    if not analyze_only:
        with log.open("w", encoding="utf-8") as out:
            r = subprocess.run(
                [str(CENSUS), str(ROOT), str(ROOT / "sa_std"), str(manifest)],
                cwd=str(ROOT), env=ENV, stdout=out, stderr=subprocess.PIPE,
                preexec_fn=limit_memory,
            )
        print("census rc=%d rows=%d" % (r.returncode, sum(1 for _ in log.open(encoding="utf-8"))), flush=True)
        if r.stderr:
            print("census stderr:", r.stderr.decode("utf-8", "replace")[-2000:], flush=True)

    funcs = []
    files = []
    ok = 0
    err = 0
    for line in log.open(encoding="utf-8"):
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not row.get("ok"):
            err += 1
            continue
        ok += 1
        files.append((row["total"], row["corpus"], row["file"]))
        for name, size in row["funcs"]:
            funcs.append((size, name, row["corpus"], row["file"]))
    funcs.sort(reverse=True)
    files.sort(reverse=True)
    summary = {
        "sources": len(rows),
        "generated": generated,
        "generation_failures": failed,
        "flatten_ok": ok,
        "flatten_errors": err,
        "top_functions": [
            {"size": s, "name": n, "corpus": c, "file": f} for s, n, c, f in funcs[:50]
        ],
        "top_files": [
            {"total": t, "corpus": c, "file": f} for t, c, f in files[:50]
        ],
        "tier_hits": {
            "over_2000": [x for x in funcs if x[0] > 2000],
            "over_3000": [x for x in funcs if x[0] > 3000],
            "over_5000": [x for x in funcs if x[0] > 5000],
        },
    }
    (OUT / "census_summary.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")
    print("flatten ok=%d err=%d funcs=%d" % (ok, err, len(funcs)), flush=True)
    print("top function: %s size=%d" % (funcs[0][1], funcs[0][0]) if funcs else "no functions", flush=True)


if __name__ == "__main__":
    main()
