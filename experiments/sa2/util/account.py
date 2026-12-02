#!/usr/bin/env python3
"""Segment-11 accounting + acceptance evidence.

For each of the three files: verify the final .sa2 by expand + sa check +
runtime probe, then compute the four sugar utilisation numbers and write the
per-site leftover ledger.  No full-suite scan.
"""
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import analyze
import rewrite as R

ROOT = R.ROOT
UTIL = R.UTIL

FILES = {
    "hashmap": "sa_std/collections/hashmap/hashmap.sa",
    "binary_heap": "sa_std/collections/heap/binary_heap.sa",
    "vec_deque": "sa_std/collections/deque/vec_deque.sa",
}


def read(p):
    return open(p, encoding="utf-8", errors="replace").read().splitlines()


def structured_count(lines):
    return sum(1 for l in lines if re.match(r"^\s*(if|while|for)\s+.*\{\s*$", l))


def ternary_count(lines):
    return sum(1 for l in lines if re.match(r"^\s*\w+\s*=.*\?", l))


def pool_shapes(path):
    """Control-flow shape pool using the segment-7 bloat survey classifier."""
    import json as J
    tmp = os.path.join(UTIL, "_pool_dir")
    os.makedirs(tmp, exist_ok=True)
    dst = os.path.join(tmp, os.path.basename(path))
    open(dst, "w", encoding="utf-8").write("\n".join(read(path)) + "\n")
    out = subprocess.run([sys.executable, os.path.join(ROOT, "experiments/sa2/bloat_survey.py"), tmp],
                         capture_output=True, text=True).stdout
    d = J.loads(out)
    c = d["per_file"][os.path.basename(path)]
    for p in os.listdir(tmp):
        os.remove(os.path.join(tmp, p))
    os.rmdir(tmp)
    return {"if_single": c.get("if_single", 0), "if_diamond": c.get("if_diamond", 0),
            "loop_heads": c.get("loop_heads", 0),
            "total": c.get("if_single", 0) + c.get("if_diamond", 0) + c.get("loop_heads", 0)}


def eligible_bangs(path_or_lines):
    lines = read(path_or_lines) if isinstance(path_or_lines, str) else path_or_lines
    a = analyze.analyze(path_or_lines) if isinstance(path_or_lines, str) else None
    if a is None:
        # inline reimplementation
        funcs, _ = R.split_regions(lines)
        n = 0
        for _, region in funcs:
            eligible = set()
            for idx, text in region:
                m = R.ASSIGN.match(text)
                if m and R.effective(text) and (m.group(2).startswith("alloc ") or m.group(2).startswith("call ")):
                    eligible.add(m.group(1))
            n += sum(1 for _, t in region if R.BANG.match(t) and R.BANG.match(t).group(1) in eligible)
        return n
    return len(a["r3"])


def leftover_ledger(name, orig, final):
    """Per-site leftovers, grouped by the rule that blocks them."""
    fa = analyze.analyze(os.path.join(ROOT, FILES[name]))
    lines = final
    funcs, _ = R.split_regions(lines)
    out = []
    # R1 leftovers: single-def/single-use temps still present
    for x in fa["r1"]:
        if "eval order" in x["reason"]:
            why = "eval order: intervening write/call/state-op/control-flow; kept unfolded"
        elif not x["foldable"]:
            why = "consumer not an SA2 expression assignment/br (bitwise/unsigned arithmetic/ptr_add/load/store)"
        else:
            why = "foldable by shape but expansion failed sa check or probe; kept as boundary"
        out.append(("R1", x["func"], x["def"], why))
    # R2 leftovers: remaining br control-flow shapes in final
    for fname, region in funcs:
        bl = R.blocks(region)
        bl_of = {lab: i for i, (lab, _) in enumerate(bl) if lab}
        incoming = R._incoming_edges(region)
        for bi, (lab, body) in enumerate(bl):
            if not body:
                continue
            bidx, last = R.last_eff(body)
            br = R.BR.match(last.strip()) if last else None
            if not br:
                continue
            cond, T, F = br.groups()
            if "%" in last:
                why = "macro %name label: macro body passed through verbatim"
            elif incoming.get(F, 0) >= 2 or incoming.get(T, 0) >= 2:
                # Segment 15: the shared-join channel only accepts the shape
                # where the shared join is the immediately-next block and the
                # other arm is a single-entry terminal block. Everything else
                # would need a duplicated join body or a fall-through into a
                # non-adjacent multi-predecessor block — refused, not guessed.
                why = ("shared join (multi-predecessor %s): not the safe adjacent "
                       "terminal-arm shape; duplicating the join or falling "
                       "through into a non-adjacent block refused" %
                       (F if incoming.get(F, 0) >= 2 else T))
            elif bl_of.get(T, -1) > bi + 1 or bl_of.get(F, -1) > bi + 1:
                why = "non-adjacent arms: restructuring failed sa check"
            else:
                why = "loop-carried condition / same-state merge: restructuring failed sa check"
            out.append(("R2", fname, bidx + 1, why))
    # R3 leftovers: eligible bangs still present in final
    for fname, region in funcs:
        eligible = set()
        for idx, text in region:
            m = R.ASSIGN.match(text)
            if m and R.effective(text) and (m.group(2).startswith("alloc ") or m.group(2).startswith("call ")):
                eligible.add(m.group(1))
        for idx, text in region:
            bm = R.BANG.match(text)
            if bm and bm.group(1) in eligible:
                out.append(("R3", fname, idx + 1, "eligible bang still present (not at a verifiable exit path)"))
    # R4 leftovers: slot merges still present
    for fname, region in funcs:
        bl = R.blocks(region)
        for lab, body in bl:
            for idx, text in body:
                m = re.match(r"^\s*(\w+)\s*=\s*stack_alloc\b", text)
                if m and any(re.match(r"^\s*store\s+" + re.escape(m.group(1)) + r"\+", t) for _, t in region):
                    out.append(("R4", fname, idx + 1, "stack slot still used as loop-carried merge, not a diamond"))
    return out


def main():
    result = {}
    for name, src_rel in FILES.items():
        h = R.Harness(name)
        orig = read(os.path.join(ROOT, src_rel))
        base = read(os.path.join(R.HARDEN2, name + ".sa2"))
        final = read(os.path.join(UTIL, name + ".util.sa2"))
        good, why = h.verify(final, "accept")
        shapes = pool_shapes(os.path.join(ROOT, src_rel))
        oa = analyze.analyze(os.path.join(ROOT, src_rel))
        fa = analyze.analyze(os.path.join(UTIL, name + ".util.sa2"))
        r1_pool = len(oa["r1"])
        r1_left = len(fa["r1"])
        r3_pool = len(oa["r3"])
        r3_left = eligible_bangs(final)
        r4_pool = len(R.ternary_candidates(read(os.path.join(ROOT, src_rel))))
        r4_used = ternary_count(final)
        r2_pool = shapes["total"]
        r2_used = min(structured_count(final), r2_pool)
        row = {
            "orig_lines": len(orig), "base_lines": len(base), "final_lines": len(final),
            "reduction": len(orig) - len(final),
            "reduction_pct": round(100.0 * (len(orig) - len(final)) / len(orig), 2),
            "verify": good, "verify_detail": why,
            "probe": h.baseline(),
            "r1": {"pool": r1_pool, "used": r1_pool - r1_left, "left": r1_left},
            "r2": {"pool": r2_pool, "used": r2_used, "left": max(0, r2_pool - r2_used),
                   "structured_in_final": structured_count(final), "shapes": shapes},
            "r3": {"pool": r3_pool, "used": r3_pool - r3_left, "left": r3_left},
            "r4": {"pool": r4_pool, "used": r4_used, "left": max(0, r4_pool - r4_used)},
        }
        result[name] = row
        leftovers = leftover_ledger(name, orig, final)
        with open(os.path.join(UTIL, "leftovers_%s.txt" % name), "w", encoding="utf-8") as f:
            f.write("RULE\tFUNC\tLINE\tREASON\n")
            for r in leftovers:
                f.write("%s\t%s\t%s\t%s\n" % r)
        print(name, json.dumps(row, ensure_ascii=False))
        print("  leftovers", len(leftovers), "-> leftovers_%s.txt" % name)
    with open(os.path.join(UTIL, "accounting.json"), "w", encoding="utf-8") as f:
        json.dump(result, f, indent=2, ensure_ascii=False)


if __name__ == "__main__":
    main()
