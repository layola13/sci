#!/usr/bin/env python3
"""SA2 segment 26 -- real unlock-line evidence for the ladder re-run.

The ladder (ladder.py, SEG16 baseline caliber) counts lines in the six
SLA-generated ``*.sa`` probe files that carry a released SA2 sugar form.
This script re-measures, from the actual corpus on disk (no estimates):

  * ladder segment19 covered set -> numerator / denominator / percentage;
  * how many probe lines are author-side struct / string sugar input forms
    (the only forms SEG24 / SEG25 can unlock): generated SA has none;
  * the SEG22 strict string/Vec ceilings, re-measured by survey_str_vec.py,
    reported separately as UPPER BOUNDS that this segment did not realize.

Usage:
    python3 experiments/sa2/survey_seg26_unlock.py \\
        --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla
"""

from __future__ import annotations

import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "util"))

import baseline_split as B  # noqa: E402
import ladder  # noqa: E402
import survey_str_vec  # noqa: E402

DENOM = 41998

# Sugar input forms that SEG24/SEG25 actually released.  Generated SA only
# contains the lowered protocol (@const utf8:..., stack_alloc, store, EXPAND),
# never the author-side sugar itself.
STRUCT_DECL = re.compile(r"^\s*struct\s+[A-Za-z_]\w*\s*\{")
BARE_STRING_ASSIGN = re.compile(r"^\s*(?:let\s+)?[A-Za-z_]\w*\s*=\s*\"")
STRING_FIELD = re.compile(r"\.[ln]\w*\b|\.ptr\b")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probes", default=B.DEFAULT_PROBES)
    ap.add_argument("--srcs", default=B.DEFAULT_SRCS)
    args = ap.parse_args()

    probes = args.probes
    srcs = args.srcs

    # 1. Inventory: sugar acts on .sa2 author input; ladder reads .sa probes.
    sa_files = sorted(f for f in os.listdir(probes) if f.endswith(".sa"))
    sa2_files = sorted(f for f in os.listdir(probes) if f.endswith(".sa2"))

    # 2. Real scan of generated SA for struct/string sugar input forms.
    struct_lines = 0
    string_lines = 0
    struct_samples = []
    string_samples = []
    for name in sa_files:
        with open(os.path.join(probes, name), encoding="utf-8", errors="replace") as fh:
            for i, raw in enumerate(fh, 1):
                s = raw.strip()
                if STRUCT_DECL.match(s):
                    struct_lines += 1
                    if len(struct_samples) < 3:
                        struct_samples.append(f"{name}:{i}: {s}")
                if BARE_STRING_ASSIGN.match(s) or STRING_FIELD.search(s):
                    string_lines += 1
                    if len(string_samples) < 3:
                        string_samples.append(f"{name}:{i}: {s}")

    # 3. Ladder re-run (SEG16 baseline caliber, segment19 state).
    per = ladder.coverage(probes, srcs, seg17=True, seg19=True)
    covered = sum(v["covered"] for v in per.values())
    owned_region = sum(v["own"] for v in per.values())

    # 4. Re-measure the SEG22 strict ceilings (upper bounds, not realized here).
    cen = survey_str_vec.census(probes, srcs)
    str_ceiling = cen["string"]["hit_lines"]
    vec_ceiling = cen["vec"]["hit_lines"]

    result = {
        "probe_inventory": {
            "generated_sa_files": sa_files,
            "sa2_author_files": sa2_files,
        },
        "struct_sugar_input_lines_in_probes": {
            "count": struct_lines,
            "samples": struct_samples,
        },
        "string_sugar_input_lines_in_probes": {
            "count": string_lines,
            "samples": string_samples,
        },
        "ladder": {
            "covered": covered,
            "owned_region_lines": owned_region,
            "denominator": DENOM,
            "percentage": round(covered / DENOM * 100, 2),
            "per_file": per,
        },
        "seg22_strict_ceilings_upper_bound_only": {
            "string_hit_lines": str_ceiling,
            "vec_hit_lines": vec_ceiling,
            "note": "上限，不是本段实际解锁；ladder 覆盖集未因两段糖改变。",
        },
    }
    import json
    print(json.dumps(result, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
