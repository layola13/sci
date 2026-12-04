#!/usr/bin/env python3
"""Run the full DEMOS sweep with the current ASM_EMIT_BIN and dump per-file
verdicts to JSON. Used to compare pre-fix vs post-fix failure name sets.

Usage: ASM_EMIT_BIN=/tmp/asm_emit_prefix python3 sweep_verdicts.py /tmp/before.json
"""
import json
import pathlib
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import link_model as lm


def main():
    out = pathlib.Path(sys.argv[1])
    files = []
    for f in sorted((lm.ROOT / "demos").rglob("*.sa")):
        rel = f.relative_to(lm.ROOT)
        tag = rel.parts[1] if len(rel.parts) > 1 else "demos"
        files.append((tag, str(rel)))
    verdicts = {}
    t0 = time.perf_counter()
    for tag, rel in files:
        r = lm.link_one(tag, pathlib.Path(rel))
        verdicts[rel] = r["verdict"]
    out.write_text(json.dumps(verdicts, indent=0))
    print("sweep %.1fs -> %s" % (time.perf_counter() - t0, out))
    import collections
    print(dict(collections.Counter(verdicts.values())))


if __name__ == "__main__":
    main()
