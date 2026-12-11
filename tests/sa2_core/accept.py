#!/usr/bin/env python3
"""Four core sugars. Fresh caller-owned workdir, text SA only, no backend edits."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FX = HERE / "fixtures"
EX = ROOT / "experiments/sa2/examples"
ASM = ROOT / "experiments/asm_exp/programs"
NEGATIVE = {"if": "BadElse", "for": "BadCondition", "while": "BadLoopLine", "scope": "UseAfterMove"}
# Keep each independent oracle. A crash, shared compiler error, or matching
# incorrect output from both programs cannot count as a successful pair.
CASES = [
    ("if", ASM / "p2_if.sa", EX / "if_else_return.sa2", 11, b""),
    ("for", EX / "for_sum.sa", EX / "for_sum.sa2", 15, b""),
    ("while", EX / "while_count.sa", EX / "while_count.sa2", 5, b""),
    ("nested", EX / "nested_break.sa", EX / "nested_break.sa2", 6, b""),
    ("move", EX / "moved_return.sa", EX / "moved_return.sa2", 13, b""),
    ("boundaries", FX / "boundaries.sa", FX / "boundaries.sa2", 5, b""),
    ("scope", FX / "owned_locals.sa", FX / "owned_locals.sa2", 23, b""),
    ("stdout", ASM / "p5_print.sa", FX / "emit_message.sa2", 42, b"OK=42\n"),
]

def run(argv, cwd, timeout=90):
    return subprocess.run([str(a) for a in argv], cwd=cwd, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)

def require(argv, cwd):
    r = run(argv, cwd)
    if r.returncode:
        raise RuntimeError(f"{Path(argv[0]).name}: {r.returncode}: {r.stderr.decode(errors='replace')[:600]}")
    return r

def fresh(path):
    p = Path(path).resolve()
    p.mkdir(parents=True, exist_ok=True)
    if any(p.iterdir()):
        raise ValueError("--work must be a NEW or EMPTY isolated directory")
    return p

def heap_pair(dest):
    orig = ROOT / "sa_std/collections/heap/binary_heap.sa"
    layout = orig.with_suffix(".sal").read_text().splitlines()
    # Take the full actual function, not a copy in this test or a stub.
    text = orig.read_text()
    start = text.index("@export sa_binary_heap_peek(")
    body = text[start:text.index("\n@", start + 1)].rstrip()
    defs = "\n".join(x for x in layout if x.startswith("#def BinaryHeap_"))
    main = (FX / "heap_main.sa").read_text()
    a, b = dest / "heap.sa", dest / "heap.sa2"
    a.write_text(defs + "\n" + body + "\n" + main)
    b.write_text(defs + "\n" + (FX / "heap_peek.sa2").read_text() + "\n" + main)
    return ("stdlib-heap", a, b, 37, b"")

def build(sa, source, out, engine, cwd):
    if engine == "llvm":
        require([sa, "build", source, "--no-incremental", "--release-fast", "-o", out], cwd)
    else:
        asm, obj = out.with_suffix(".s"), out.with_suffix(".o")
        require([sa, "build-asm", source, "-o", asm], cwd)
        require(["as", "--64", "-o", obj, asm], cwd)
        require(["ld", "-o", out, obj], cwd)

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--expander", required=True, type=Path)
    ap.add_argument("--sa", required=True, type=Path)
    ap.add_argument("--work", required=True)
    args = ap.parse_args()
    sa, expand, work = args.sa.resolve(), args.expander.resolve(), fresh(args.work)
    cases = CASES + [heap_pair(work)]
    failures, outcomes = [], {}
    for name, original, sugar, code, expected in cases:
        home = work / name
        home.mkdir()
        handwritten, source, flat = home / "hand.sa", home / "source.sa2", home / "flat.sa"
        shutil.copyfile(original, handwritten)
        shutil.copyfile(sugar, source)
        try:
            require([expand, source, flat], home)
            for p in (handwritten, source, flat):
                require([sa, "check", p], home)
        except (RuntimeError, subprocess.TimeoutExpired) as e:
            failures.append(name + "/check")
            outcomes[name] = str(e)
            continue
        for engine in ("asm", "llvm"):
            for label, p in (("hand", handwritten), ("expanded", flat)):
                key, out = f"{name}/{engine}/{label}", home / (engine + "-" + label)
                try:
                    build(sa, p, out, engine, home)
                    r = run([out], home, timeout=4)
                    outcomes[key] = [r.returncode, r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")]
                    if (r.returncode, r.stdout, r.stderr) != (code, expected, b""):
                        failures.append(key)
                except (RuntimeError, subprocess.TimeoutExpired) as e:
                    failures.append(key)
                    outcomes[key] = str(e)
        # Check the real integrated SA2 build on one program with nonempty stdout.
        if name == "stdout":
            key, out = "stdout/cli/sa2", home / "direct-llvm"
            try:
                build(sa, source, out, "llvm", home)
                r = run([out], home)
                outcomes[key] = [r.returncode, r.stdout.decode(), r.stderr.decode()]
                if (r.returncode, r.stdout, r.stderr) != (code, expected, b""):
                    failures.append(key)
            except (RuntimeError, subprocess.TimeoutExpired) as e:
                failures.append(key)
                outcomes[key] = str(e)
    for kind, want in NEGATIVE.items():
        source = work / f"{kind}-reject.sa2"
        shutil.copyfile(FX / f"{kind}_invalid.sa2", source)
        r = run([sa, "check", source], work)
        stderr = r.stderr.decode(errors="replace")
        found = re.findall(r"(?:error\[([A-Za-z0-9_-]+)\]|\(([A-Z][A-Za-z0-9_]+)\))", stderr)
        names = [a or b for a,b in found]
        # Production expansion errors may prefix the real reason with SA2.
        ok = r.returncode != 0 and (want in names or re.search(r"\b" + re.escape(want) + r"\b", stderr))
        outcomes[f"reject/{kind}"] = {"rc": r.returncode, "expected": want, "diagnostic": stderr.splitlines()[:1]}
        if not ok:
            failures.append(f"reject/{kind}/{want}")
    receipt = {"failures": sorted(failures), "outcomes": outcomes}
    (work / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps(receipt, indent=2))
    return int(bool(failures))

if __name__ == "__main__":
    sys.exit(main())
