#!/usr/bin/env python3
"""SA2 segment 19: empirical memory_addr shape census over the 41,998 own lines.

Read-only against the probe box.  Classifies every own-region line that
carries one of the four `memory_addr` opcodes (load/store/ptr_add/stack_alloc)
by: base source, offset source, width/type, value source and the
load/store combination shape.  The resulting form list is the ONLY source
allowed when designing the SA2 expression-layer surface form.

Usage: python3 experiments/sa2/survey_memaddr.py [--probes DIR] [--srcs DIR]
"""
import argparse
import collections
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import baseline_split as B  # noqa: E402

# The four opcodes counted as `memory_addr` by baseline_split.OPS.
MEM_OPS = ("load", "store", "ptr_add", "stack_alloc")
LINE = re.compile(r"^(?:(\S+)\s*=\s*)?(load|store|ptr_add|stack_alloc)\s+(.*)$")
LOAD = re.compile(r"^([^+]+)\+([^+ ]+)\s+as\s+(\S+)$")
STORE = re.compile(r"^([^+]+)\+([^+ ,]+)\s*,\s*(.+?)\s+as\s+(\S+)$")
PTRS = re.compile(r"^(.+?)\s*,\s*(.+)$")
INT = re.compile(r"\d+")
TMP = re.compile(r"tmp_\d+")
SYM = re.compile(r"[A-Za-z_]\w*")
TYPES = ("ptr", "u64", "u8", "u16", "u32", "i32", "i64")


def kind(tok):
    """Coarse token class used by the census (not by the Zig expander)."""
    tok = tok.strip()
    if INT.fullmatch(tok):
        return "int"
    if TMP.fullmatch(tok):
        return "tmp"
    if SYM.fullmatch(tok):
        return "sym"
    return "other"


def census(probes, srcs):
    forms = collections.Counter()
    types = collections.Counter()
    offsets = collections.Counter()
    sizes = collections.Counter()
    notes = collections.Counter()
    per_file = collections.Counter()
    for sa_name, src_rel in B.FILES.items():
        author = B.source_functions(os.path.join(srcs, src_rel))
        lines, regions = B.own_regions(os.path.join(probes, sa_name), author)
        for _own, a, b in regions:
            for i in range(a, b + 1):
                m = LINE.match(lines[i].strip())
                if not m:
                    continue
                _dst, op, rest = m.groups()
                per_file[op] += 1
                if op == "load":
                    mm = LOAD.match(rest)
                    if not mm:
                        notes["load/unparsed"] += 1
                        continue
                    base, off, ty = mm.groups()
                    forms[("load", kind(base), kind(off))] += 1
                    types[ty] += 1
                    if kind(off) == "int":
                        offsets["int:" + off] += 1
                    else:
                        offsets["sym:" + off] += 1
                elif op == "store":
                    mm = STORE.match(rest)
                    if not mm:
                        notes["store/unparsed"] += 1
                        continue
                    base, off, val, ty = mm.groups()
                    vk = kind(val)
                    if vk == "other" and val.startswith("^"):
                        vk = "borrow"
                    forms[("store", kind(base), kind(off), vk)] += 1
                    types[ty] += 1
                    if kind(off) == "int":
                        offsets["int:" + off] += 1
                    else:
                        offsets["sym:" + off] += 1
                elif op == "ptr_add":
                    mm = PTRS.match(rest)
                    if not mm:
                        notes["ptr_add/unparsed"] += 1
                        continue
                    base, off = mm.groups()
                    forms[("ptr_add", kind(base), kind(off))] += 1
                elif op == "stack_alloc":
                    forms[("stack_alloc", kind(rest))] += 1
                    sizes[rest.strip()] += 1
    return {
        "per_opcode": dict(per_file),
        "forms": {"|".join(k): v for k, v in forms.most_common()},
        "types": dict(types.most_common()),
        "offsets": dict(offsets.most_common()),
        "stack_alloc_sizes": dict(sizes.most_common()),
        "notes": dict(notes),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probes", default=B.DEFAULT_PROBES)
    ap.add_argument("--srcs", default=B.DEFAULT_SRCS)
    args = ap.parse_args()
    print(json.dumps(census(args.probes, args.srcs), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
