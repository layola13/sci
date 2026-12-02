#!/usr/bin/env python3
"""SA2 segment-11 pool analyzer.

Counts, per source file, the candidate sites for the four mandatory sugars:

  R1 temp-chain fold  : a register defined once and used exactly once as an
                        operand in a later instruction.
  R2 structuring      : label blocks forming if / if-else / loop shapes.
  R3 bang omission    : `!x` whose declaration RHS is `alloc` or `call`
                        (phase-2 release-eligible).
  R4 slot-merge        : stack slot written by both arms of a diamond and
                        loaded after the join (ternary candidate).

Pure text/structural heuristics; no compiler.  Reports counts and sample sites
so the rewrite step and the final report can cite concrete evidence.
"""
import re
import sys
from collections import defaultdict

# Single source of truth for the segment-14 evaluation-order safety predicate:
# the ledger must classify a site with the same rule the rewriter folds by.
import rewrite as R

LABEL = re.compile(r"^L[A-Za-z0-9_%]+:\s*$")
BR = re.compile(r"^\s*br\s+(\S+)\s*->\s*(\S+)\s*,\s*(\S+)\s*$")
JMP = re.compile(r"^\s*jmp\s+(\S+)\s*$")
FUNC = re.compile(r"^@(?:export\s+)?([A-Za-z_]\w*)\s*\(")
MACRO = re.compile(r"^\s*\[MACRO\]")
END_MACRO = re.compile(r"^\s*\[END_MACRO\]")
ASSIGN = re.compile(r"^\s*([A-Za-z_]\w*)\s*=\s*(.*?)\s*$")
BANG = re.compile(r"^\s*!([A-Za-z_]\w*)\s*$")
STACK = re.compile(r"^\s*([A-Za-z_]\w*)\s*=\s*stack_alloc\b")
STORE = re.compile(r"^\s*store\s+([A-Za-z_]\w*)\+([^\s,]+)\s*,\s*(.*?)\s+as\s+\S+\s*$")
LOAD = re.compile(r"^\s*([A-Za-z_]\w*)\s*=\s*load\s+([A-Za-z_]\w*)\+\S+\s+as\s+\S+\s*$")
OPS = re.compile(r"(?<![<>=!])(u<=|u>=|u<|u>|u/|u%|[+\-*/%&^|]|<<|>>|==|!=|<=|>=|<|>)(?![=])")
CALL = re.compile(r"\bcall\s+@")
TERM_TOK = re.compile(r"^\s*(return|ret|jmp|br|br_null|panic)\b")

OPS_SET = {"add", "sub", "mul", "sdiv", "srem", "eq", "ne", "slt", "sle",
           "sgt", "sge", "udiv", "urem", "ult", "ule", "ugt", "uge", "and",
           "or", "xor", "shl", "shr", "bitcast", "ptr_add", "load", "store",
           "stack_alloc", "alloc", "call", "neg", "not", "as"}


def effective(s):
    s = s.strip()
    return bool(s) and not s.startswith("//") and not s.startswith("/*") and not s.startswith("*")


def split_regions(lines):
    """Return (funcs, macros): list of (name, [(idx, text), ...])."""
    funcs, macros = [], []
    cur_name, cur = None, []
    in_macro = False
    for i, line in enumerate(lines):
        if MACRO.match(line):
            if cur_name is not None and cur:
                (macros if in_macro else funcs).append((cur_name, cur))
            in_macro = True
            m = MACRO.match(line)
            cur_name = line.strip()[m.end():].strip().split()[0]
            cur = [(i, line)]
            continue
        if in_macro:
            cur.append((i, line))
            if END_MACRO.match(line):
                macros.append((cur_name, cur))
                in_macro, cur_name, cur = False, None, []
            continue
        m = FUNC.match(line)
        if m:
            if cur_name is not None and cur:
                funcs.append((cur_name, cur))
            cur_name, cur = m.group(1), [(i, line)]
        elif cur_name is not None:
            cur.append((i, line))
    if cur_name is not None and cur:
        (macros if in_macro else funcs).append((cur_name, cur))
    return funcs, macros


def blocks(region):
    """Split region into (label_or_None, [(idx, text), ...])."""
    out, cur_label, cur = [], None, []
    for idx, text in region:
        if LABEL.match(text):
            if cur_label is not None or cur:
                out.append((cur_label, cur))
            cur_label, cur = text.strip().rstrip(":"), [(idx, text)]
        else:
            cur.append((idx, text))
    if cur_label is not None or cur:
        out.append((cur_label, cur))
    return out


def last_eff(body):
    for idx, text in reversed(body):
        if effective(text):
            return idx, text
    return None, None


def exit_of(bl, i, labels):
    idx, last = last_eff(bl[i][1])
    jm = JMP.match(last.strip()) if last else None
    if jm:
        return ("jmp", jm.group(1))
    if i + 1 < len(bl) and bl[i + 1][0]:
        return ("fall", bl[i + 1][0])
    return ("term", None)


def uses_of_token(line, var):
    """True when `var` appears as an operand token in this SA line."""
    s = line.strip()
    if s.startswith("//") or s.startswith("/*"):
        return False
    if BANG.match(line):
        return False
    # labels and jump targets are not operand uses
    if LABEL.match(s):
        return False
    return re.search(r"(?<![A-Za-z0-9_%])" + re.escape(var) + r"(?![A-Za-z0-9_%])", s) is not None


def analyze(path):
    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    funcs, macros = split_regions(lines)
    res = {"path": path, "lines": len(lines), "funcs": len(funcs),
           "macros": len(macros), "r1": [], "r2": [], "r3": [], "r4": []}

    for fname, region in funcs:
        # -------- R1: single def / single operand use --------
        defs = defaultdict(list)
        for idx, text in region:
            s = text.strip()
            m = ASSIGN.match(text)
            if m and not s.startswith("//") and not s.startswith("["):
                defs[m.group(1)].append(idx)
        for var, dlist in defs.items():
            if var in OPS_SET or len(dlist) != 1:
                continue
            di = dlist[0]
            uses = [idx for idx, text in region if idx != di and uses_of_token(text, var)]
            if len(uses) != 1:
                continue
            dtext = lines[di].strip()
            utext = lines[uses[0]].strip()
            # consumer must be an assignment whose RHS is expression-ish,
            # or a br (condition) -- both foldable via SA2 expression layer
            m = ASSIGN.match(utext)
            foldable = bool(m and (OPS.search(m.group(2)) or CALL.search(m.group(2))))
            is_br = bool(BR.match(utext))
            rhs = ASSIGN.match(dtext)
            rhs_text = rhs.group(2) if rhs else ""
            call_in = bool(CALL.search(rhs_text))
            reason = ""
            if not foldable and not is_br:
                reason = "consumer is not an expression assignment/br"
            # Segment 14: a non-adjacent pair is blocked unless the gap is
            # provably transparent under the same predicate fold_candidates
            # uses (SA2-DESIGN §31).  A call at either end is a state change.
            gap = uses[0] - di - 1
            if gap > 0:
                operands = R.producer_operands(rhs_text)
                if (call_in or bool(CALL.search(utext)) or operands is None or
                        not R.transparent_between(lines, di, uses[0], operands)):
                    reason = "eval order: gap is not provably transparent"
            res["r1"].append({"func": fname, "def": di + 1, "use": uses[0] + 1,
                              "var": var, "call": call_in, "foldable": foldable or is_br,
                              "reason": reason, "src": dtext, "dst": utext})

        # -------- R2 / R4: label-block shapes --------
        bl = blocks(region)
        label_set = {lab for lab, _ in bl if lab}
        label_pos = {lab: i for i, (lab, _) in enumerate(bl) if lab}
        exits = {}
        for i in range(len(bl)):
            exits[bl[i][0]] = exit_of(bl, i, label_set)
        for i, (lab, body) in enumerate(bl):
            if not body:
                continue
            last_idx, last = last_eff(body)
            m = BR.match(last.strip()) if last else None
            if not m or m.group(2) not in label_set or m.group(3) not in label_set:
                continue
            cond, tt, ft = m.groups()
            et, etarg = exits.get(tt, ("term", None))
            ef, ftarg = exits.get(ft, ("term", None))
            tpos, fpos = label_pos[tt], label_pos[ft]
            is_loop = ((et == "jmp" and etarg in label_pos and label_pos[etarg] <= tpos) or
                       (ef == "jmp" and ftarg in label_pos and label_pos[ftarg] <= fpos))
            has_pct = any("%" in t for _, t in body) or "%" in tt or "%" in ft
            if is_loop:
                kind = "loop"
            elif et in ("jmp", "fall") and etarg == ft:
                kind = "if_single(T-body)"
            elif ef in ("jmp", "fall") and ftarg == tt:
                kind = "if_single(F-body)"
            elif et in ("jmp", "fall") and ef in ("jmp", "fall") and etarg == ftarg and etarg in label_set:
                kind = "if_diamond"
            else:
                kind = "other"
            res["r2"].append({"func": fname, "line": last_idx + 1, "kind": kind,
                              "cond": cond, "T": tt, "F": ft, "join": etarg if kind == "if_diamond" else None,
                              "pct": has_pct})

        # -------- R4: slot-merge diamonds --------
        # A slot S is stack_alloc'd; two arms store S+0; after join S is loaded.
        slots = {}
        for idx, text in region:
            m = STACK.match(text)
            if m:
                slots[m.group(1)] = idx
        for slot, sidx in slots.items():
            stores = [(idx, m.group(3)) for idx, text in region
                      for m in [STORE.match(text)] if m and m.group(1) == slot]
            loads = [(idx, m.group(1)) for idx, text in region
                     for m in [LOAD.match(text)] if m and m.group(2) == slot]
            if len(stores) >= 2 and loads:
                res["r4"].append({"func": fname, "slot": slot, "alloc_line": sidx + 1,
                                  "stores": [i + 1 for i, _ in stores],
                                  "loads": [i + 1 for i, _ in loads]})

        # -------- R3: eligible `!x` --------
        eligible = set()
        for var, dlist in defs.items():
            di = dlist[0]
            rhs = ASSIGN.match(lines[di].strip())
            if rhs and (rhs.group(2).startswith("alloc ") or rhs.group(2).startswith("call ")):
                eligible.add(var)
        for idx, text in region:
            m = BANG.match(text)
            if m and m.group(1) in eligible:
                res["r3"].append({"func": fname, "line": idx + 1, "var": m.group(1)})
    return res


def main():
    for path in sys.argv[1:]:
        r = analyze(path)
        print("=" * 70)
        print(r["path"], "lines", r["lines"], "funcs", r["funcs"], "macros", r["macros"])
        print("R1 candidates", len(r["r1"]), "foldable", sum(x["foldable"] for x in r["r1"]))
        print("R2 shapes", len(r["r2"]), {k: sum(1 for x in r["r2"] if x["kind"] == k)
                                          for k in ("loop", "if_single(T-body)", "if_single(F-body)", "if_diamond", "other")})
        print("R3 eligible bangs", len(r["r3"]))
        print("R4 slot merges", len(r["r4"]))
        for key in ("r1", "r2", "r3", "r4"):
            print("--", key, "samples --")
            for x in r[key][:12]:
                print("  ", x)


if __name__ == "__main__":
    main()
