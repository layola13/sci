#!/usr/bin/env python3
"""SA2 segment 17: +10% ladder coverage over the 6 SLA-generated SA files.

Denominator is strictly author-owned lines (41,998 total, see
RESULT-SA2-BASELINE.md).  We mark, line by line, which own lines carry an SA2
sugar construct that the rewrite chain actually handles:

  * expression-layer opcodes: signed arith/cmp, unsigned cmp/divmod, bitwise,
    alloc, call-as-rvalue  (covered since phases 3/5/6; no line is removed but
    the construct is rewritten to infix at expansion time);
  * an eligible release `!x` whose declaration RHS is alloc/call (phase 2);
  * a temp definition folded by R1 — single-use (phase 7/14) in both states,
    plus literal multi-use in the segment-17 state (§12);
  * a br classified as single-arm if / diamond / loop head, plus the segment-17
    mirror shared-join shape (R5 widening).

Lines in memory/addr, EXPAND macro calls, non-eligible releases, non-foldable
temp defs and leftover br are NOT counted.  Each line is counted at most once
(line-level union), so the ratio is a true share of the 41,998-line total.

Usage: python3 experiments/sa2/ladder.py [--probes DIR] [--srcs DIR]
"""
import argparse
import collections
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "util"))
sys.path.insert(0, os.path.dirname(HERE))

import baseline_split as B          # noqa: E402
import rewrite as R                 # noqa: E402

# Construct groups whose opcode spelling has an SA2 infix counterpart and is
# therefore handled by the expression layer (covered in both states).
EXPR_GROUPS = ("signed_arith", "signed_cmp", "unsigned_cmp_divmod",
               "bitwise_shift", "alloc", "call")

# Segment 19: memory_addr forms covered by the expression layer.  The shapes
# are exactly the empirical grammar in SA2-DESIGN.md §51 (survey_memaddr.py);
# the `^x` borrow-value store (196 lines) is attested but intentionally NOT
# counted — it is identity pass-through, not an expression-layer form.
MEM_TYPES = ("ptr", "u64", "u8", "u16", "u32", "i32", "i64")
MEM_LINE = re.compile(r"^(?:(\S+)\s*=\s*)?(load|store|ptr_add|stack_alloc)\s+(.*)$")
MEM_LOAD = re.compile(r"^[^+]+\+[^+ ]+\s+as\s+(\S+)$")
MEM_STORE = re.compile(r"^[^+]+\+[^+ ,]+\s*,\s*(.+?)\s+as\s+(\S+)$")
MEM_INT = re.compile(r"\d+")
MEM_IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_%]*")


def _mem_operand(tok):
    return bool(MEM_INT.fullmatch(tok) or MEM_IDENT.fullmatch(tok))


def _memory_addr_covered(lines, a, b):
    """Line indices whose memory_addr form is one of the covered SEG-19 shapes."""
    hits = set()
    for idx in range(a, b + 1):
        m = MEM_LINE.match(lines[idx].strip())
        if not m:
            continue
        _dst, op, rest = m.groups()
        if op == "load":
            mm = MEM_LOAD.match(rest)
            ok = mm is not None and mm.group(1) in MEM_TYPES
        elif op == "store":
            mm = MEM_STORE.match(rest)
            ok = mm is not None and not mm.group(1).strip().startswith("^") and \
                mm.group(2) in MEM_TYPES
        elif op == "ptr_add":
            parts = rest.split(",", 1)
            ok = len(parts) == 2 and _mem_operand(parts[0].strip()) and \
                _mem_operand(parts[1].strip())
        elif op == "stack_alloc":
            ok = _mem_operand(rest.strip())
        else:
            ok = False
        if ok:
            hits.add(idx)
    return hits


def _opcodes_covered(lines, a, b):
    """Indices of lines whose opcode belongs to a covered expression group."""
    hits = set()
    for idx in range(a, b + 1):
        line = lines[idx]
        for group in EXPR_GROUPS:
            if any(re.match(r"^\s*\S+\s*=\s*" + op + r"\s", line)
                   or re.match(r"^\s*" + op + r"\s", line)
                   for op in B.OPS[group]):
                hits.add(idx)
                break
    return hits


def _token_positions(lines, a, b):
    """token -> line indices, excluding labels, comments, releases and jumps."""
    pos = collections.defaultdict(list)
    for idx in range(a, b + 1):
        s = lines[idx].strip()
        if not B.LABEL.match(s) and not B.RELEASE.match(lines[idx]) and \
                s and not s.startswith("//") and not R.JMP.match(s) and \
                not R.BR.match(s):
            for tok in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", s):
                pos[tok].append(idx)
    return pos


def _foldable_temp_def(lines, a, b, var, def_idx, use_idxs, seg17):
    """True when a single-def temp passes the static R1 gate."""
    dm = R.ASSIGN.match(lines[def_idx].strip())
    if not dm:
        return False
    def_text = R.sa2_expr_text(dm.group(2))
    if def_text is None:
        return False
    if not use_idxs or R.CALL.search(dm.group(2)) and not (
            len(use_idxs) == 1 and use_idxs[0] == def_idx + 1):
        return False
    consumers = {}
    for ui in use_idxs:
        um = R.ASSIGN.match(lines[ui].strip())
        if not um or um.group(1) == var:
            return False
        ct = R.sa2_expr_text(um.group(2))
        if ct is None:
            return False
        consumers[ui] = ct
    if len(consumers) != len(use_idxs):
        return False
    ops = R.producer_operands(dm.group(2))
    if ops is None:
        return False
    is_literal = bool(R.LITERAL.match(dm.group(2).strip()))
    if len(use_idxs) > 1 and not is_literal:
        # Multi-use non-literal: only accepted in seg17 AND only with full
        # §31-34 transparency at every use.  (The generated corpus has none.)
        if not seg17 or R.STATE_OP.search(dm.group(2)):
            return False
        if any(not R.transparent_between(lines, def_idx, ui, ops) for ui in consumers):
            return False
    elif len(use_idxs) == 1:
        ui = use_idxs[0]
        if ui - def_idx - 1 > 0 and not is_literal and \
                (R.CALL.search(consumers[ui]) or
                 not R.transparent_between(lines, def_idx, ui, ops)):
            return False
    return True


def _br_covered(lines, a, b, seg17):
    """Indices of br lines classified as a structurable control-flow shape."""
    hits = set()
    region = [(i, lines[i]) for i in range(a, b + 1)]
    bl = R.blocks(region)
    bl_of = {lab: i for i, (lab, _) in enumerate(bl) if lab}
    inc = R._incoming_edges_with_fall(region)
    for bi, (blab, bbody) in enumerate(bl):
        if not bbody:
            continue
        bidx, blast = R.last_eff(bbody)
        br = R.BR.match(blast.strip()) if blast else None
        if not br:
            continue
        cond, T, F = br.groups()
        if T not in bl_of or F not in bl_of:
            continue
        et, etarg = R.exit_of(bl[bl_of[T]])
        ef, ftarg = R.exit_of(bl[bl_of[F]])
        loop = ((et == "jmp" and bl_of.get(etarg, -1) <= bl_of[T]) or
                (ef == "jmp" and bl_of.get(ftarg, -1) <= bl_of[F]))
        single = ((et in ("jmp", "fall") and etarg == F) or
                  (ef in ("jmp", "fall") and ftarg == T))
        diamond = (et in ("jmp", "fall") and ef in ("jmp", "fall") and etarg == ftarg)
        mirror = (seg17 and re.match(r"^[A-Za-z_]\w*$", cond) and
                  inc.get(T, 0) >= 2 and bl_of.get(F) == bi + 1 and
                  inc.get(F, 0) == 1)
        current = (inc.get(F, 0) >= 2 and bl_of.get(F) == bi + 1 and
                   inc.get(T, 0) == 1 and et == "term")
        if loop or single or diamond or mirror or current:
            hits.add(bidx)
    return hits


def coverage(probes, srcs, seg17, seg19=False):
    per_file = {}
    for sa_name, src_rel in B.FILES.items():
        author = B.source_functions(os.path.join(srcs, src_rel))
        lines, regions = B.own_regions(os.path.join(probes, sa_name), author)
        owned = sum(b - a + 1 for _, a, b in regions)
        covered = set()
        eligible_rel = set()
        for _, a, b in regions:
            covered |= _opcodes_covered(lines, a, b)
            pos = _token_positions(lines, a, b)
            for idx in range(a, b + 1):
                m = B.TEMP_DEF.match(lines[idx])
                if not m or m.group(1) in R.OPS_SET:
                    continue
                uses = [u for u in pos.get(m.group(1), []) if u != idx]
                if _foldable_temp_def(lines, a, b, m.group(1), idx, uses, seg17):
                    covered.add(idx)
                am = R.ASSIGN.match(lines[idx].strip())
                if am and (am.group(2).startswith("alloc ") or
                           am.group(2).startswith("call ")):
                    eligible_rel.add(am.group(1))
            for idx in range(a, b + 1):
                bm = B.RELEASE.match(lines[idx])
                if bm and bm.group(1) in eligible_rel:
                    covered.add(idx)
            covered |= _br_covered(lines, a, b, seg17)
            if seg19:
                covered |= _memory_addr_covered(lines, a, b)
        per_file[sa_name] = {"own": owned, "covered": len(covered)}
    return per_file


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probes", default=B.DEFAULT_PROBES)
    ap.add_argument("--srcs", default=B.DEFAULT_SRCS)
    args = ap.parse_args()
    old = coverage(args.probes, args.srcs, seg17=False)
    new = coverage(args.probes, args.srcs, seg17=True)
    mem = coverage(args.probes, args.srcs, seg17=True, seg19=True)
    import json
    print(json.dumps({"segment15": old, "segment17": new, "segment19": mem},
                     indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
