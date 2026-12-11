#!/usr/bin/env python3
"""Compare names and diagnostics, then check both texts of every changed case."""
import argparse
import difflib
import json
from pathlib import Path
import re
import shutil
import sys

from accept import ROOT, build, fresh, require, run

# Some checked-in whole-library rewrites intentionally retain original relative imports.
STD_LOCATIONS = {
    "barrier": "sync", "growvec": "alloc", "mock_io": "testing", "mpsc": "sync",
    "mpsc_list": "sync", "mutex": "sync/mutex", "once": "sync", "raw": "core/memory",
    "sort": "core/slice", "linked_list": "collections", "hashset": "collections/hashset",
    "vec": "alloc", "btree_set": "collections/btree", "hashmap": "collections/hashmap",
    "btree_map": "collections/btree", "binary_heap": "collections/heap", "vec_deque": "collections/deque",
}

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for flag in ("before", "after", "sa", "work"):
        p.add_argument("--" + flag, type=Path, required=True)
    args = p.parse_args()
    before, after, sa = (x.resolve() for x in (args.before, args.after, args.sa))
    work = fresh(args.work)
    std = work / "sa_std"
    shutil.copytree(ROOT / "sa_std", std)
    files = require(["git", "ls-files", "-z", "experiments/sa2/*.sa2"], ROOT).stdout.decode().split("\x00")
    rejects = {"baseline": {}, "candidate": {}}
    changed, surprises = {}, []
    # Existing runnable legacy programs whose generated SA changes. They are
    # compatibility oracles only, not new SA2 syntax or backend work.
    exits = {"experiments/sa2/compare/c11_fib.sa2": 55,
             "experiments/sa2/compare/c12_result_tag.sa2": 21,
             "experiments/sa2/examples/string/multiuse.sa2": 6}
    for i, name in enumerate(filter(None, files)):
        src = ROOT / name
        results = []
        for tag, exp in (("baseline", before), ("candidate", after)):
            out = work / f"{i}-{tag}.sa"
            r = run([exp, src, out], work)
            if r.returncode:
                entry = r.stderr.decode(errors="replace").strip()
                rejects[tag][name] = entry
                results.append(None)
            else:
                results.append(out.read_text())
        if None in results or results[0] == results[1]:
            continue
        a, b = results
        # These repairs are ownership-only: nothing except whole !name lines
        # is allowed to change in legacy expansion output.
        edits = [line[1:] for line in difflib.ndiff(a.splitlines(), b.splitlines())
                 if line.startswith(("+ ", "- "))]
        if not all(re.fullmatch(r"\s*![A-Za-z_][A-Za-z0-9_]*\s*", line) for line in edits):
            surprises.append(name + "/non-release-change")
        if src.parent.name in ("util", "harden1", "harden2"):
            target = std / STD_LOCATIONS[src.name.split(".")[0]]
        else:
            target = work / f"case-{i}"
            shutil.copytree(src.parent, target)
        checks, observed = [], []
        for tag, content in (("baseline", a), ("candidate", b)):
            f = target / f"sa2-core-{tag}-{i}.sa"
            f.write_text(content)
            r = run([sa, "check", f], work)
            if r.returncode:
                m = re.search(rb"error\[([^]]+)\]", r.stderr)
                checks.append(m[1].decode() if m else r.stderr.decode(errors="replace")[:180])
            else:
                checks.append("ok")
                if name in exits:
                    exe = target / f"sa2-core-{tag}-{i}"
                    build(sa, f, exe, "llvm", work)
                    r = run([exe], work, timeout=4)
                    observed.append([r.returncode, r.stdout.decode(), r.stderr.decode()])
                    if (r.returncode, r.stdout, r.stderr) != (exits[name], b"", b""):
                        surprises.append(name + "/" + tag + "/runtime")
        if checks[1] != "ok" and checks[1] != checks[0]:
            surprises.append(name + "/" + checks[1])
        changed[name] = {"release_line_edits": len(edits), "verifier": checks}
        if observed:
            changed[name]["native_llvm"] = observed
    if rejects["baseline"] != rejects["candidate"]:
        surprises.append("expansion/rejection-name-line-or-message-set-changed")
    report = {"count": len([f for f in files if f]), "rejects": rejects, "changed": changed, "failures": sorted(surprises)}
    (work / "receipt.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))
    return int(bool(surprises))

if __name__ == "__main__":
    sys.exit(main())
