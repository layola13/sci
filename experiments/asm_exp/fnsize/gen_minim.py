#!/usr/bin/env python3
"""Generate a tiny SA source whose single function expands to a target size.

The body is one macro with a single `add` body, expanded `count` times. Size
measured by the flattener guard is count + 4 (func_decl, L_ENTRY, init, return).
"""
import argparse
from pathlib import Path


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--name", default="fnsize_minim")
    args = ap.parse_args()
    lines = [
        "[MACRO] FNSIZE_STEP",
        "    acc = add acc, 1",
        "[END_MACRO]",
        "",
        "@%s() -> u64:" % args.name,
        "L_ENTRY:",
        "    acc = 0",
    ]
    lines += ["    EXPAND FNSIZE_STEP"] * args.count
    lines += ["    return acc", ""]
    Path(args.out).write_text("\n".join(lines), encoding="utf-8")
    print("%s: expand=%d flattened_size=%d" % (args.out, args.count, args.count + 4))


if __name__ == "__main__":
    main()
