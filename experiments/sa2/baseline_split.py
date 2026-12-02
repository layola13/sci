#!/usr/bin/env python3
"""SA2 segment 16: split SLA-generated SA into author-owned vs inlined-import lines.

Read-only against the probe box; writes nothing.  Classification rule:

  * A generated function @sla__<name> is author-owned iff `fn <name>` is
    declared in the SLA source file that produced it.  The SLA compiler emits
    inlined SLA imports twice -- once unqualified and once module-qualified
    (`sla__<module>__<name>`); neither name is declared in the source under
    compilation, so both copies count as inlined import.
  * @const SLA_FNPTR_VT_<name> follows the same rule on <name>.
  * @import directives, [MACRO]..[END_MACRO] blocks and preamble lines are
    compiler/import overhead (inlined-import side).
  * Every other line inherits the category of its enclosing function.

Usage: python3 experiments/sa2/baseline_split.py [--probes DIR] [--srcs DIR]
"""
import argparse
import collections
import json
import os
import re

DEFAULT_PROBES = "/home/ctyun/sa2-probe"
DEFAULT_SRCS = "/home/ctyun/sa_all/sla"

# generated .sa -> SLA source (relative to --srcs)
FILES = {
    "test_smoke2_http_server.sa": "corpus/tests/test_smoke2_http_server.sla",
    "test_unit_reg1_dns_codec_a.sa": "corpus/tests/test_unit_reg1_dns_codec_a.sla",
    "test_smoke1_process.sa": "corpus/tests/test_smoke1_process.sla",
    "bytes.sa": "sla_std/bytes.sla",
    "bigint.sa": "sla_std/bigint.sla",
    "net.sa": "sla_std/wrap/net.sla",
}

FN_DECL = re.compile(r"^\s*(?:pub\s+)?fn\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(")
TEST_DECL = re.compile(r'^\s*@test\s+"([^"]+)"')
GEN_FN = re.compile(r"^@sla__([A-Za-z_][A-Za-z0-9_]*)\s*\(")
GEN_TEST = re.compile(r'^@test\s+"([^"]+)"')
VT = re.compile(r"^@const\s+SLA_FNPTR_VT_([A-Za-z_][A-Za-z0-9_]*)\b")


def source_functions(path):
    """Names authored in the SLA source: `fn` declarations and `@test` blocks."""
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    names = {m.group(1) for line in lines if (m := FN_DECL.match(line))}
    names |= {m.group(1) for line in lines if (m := TEST_DECL.match(line))}
    return names


def split(path, author):
    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    counts = {"own": 0, "imp": 0}
    detail = {"own": {}, "imp": {}}
    cur = None  # (category, region_key)
    in_macro = False

    def add(cat, key):
        counts[cat] += 1
        d = detail[cat]
        d[key] = d.get(key, 0) + 1

    for line in lines:
        s = line.strip()
        if s.startswith("[MACRO]"):
            in_macro = True
        if in_macro:
            add("imp", "macro_def")
            if s.startswith("[END_MACRO]"):
                in_macro = False
            continue
        if s.startswith("@import"):
            add("imp", "import_directive")
            cur = None
            continue
        m = VT.match(s)
        if m:
            cat = "own" if m.group(1) in author else "imp"
            add(cat, "vtable_const")
            continue
        m = GEN_FN.match(s)
        if m:
            name = m.group(1)
            cat = "own" if name in author else "imp"
            cur = (cat, "func:" + name)
            add(cat, "body_lines")
            continue
        m = GEN_TEST.match(s)
        if m:
            name = m.group(1)
            cat = "own" if name in author else "imp"
            cur = (cat, "test:" + name)
            add(cat, "body_lines")
            continue
        if cur is not None:
            add(cur[0], "body_lines")
        else:
            add("imp", "preamble")
    return lines, counts, detail


# ---- construct inventory over author-owned function regions ----
LABEL = re.compile(r"^L[A-Za-z0-9_%]+:\s*$")
BR = re.compile(r"^\s*br\s+(\S+)\s*->\s*([A-Za-z0-9_%]+)\s*,\s*([A-Za-z0-9_%]+)\s*$")
JMP = re.compile(r"^\s*jmp\s+([A-Za-z0-9_%]+)\s*$")
RELEASE = re.compile(r"^\s*!([A-Za-z_][A-Za-z0-9_]*)\s*$")
TEMP_DEF = re.compile(r"^\s*((?:tmp|__sa2_[A-Za-z0-9_]+)_\d+)\s*=")
OPS = {
    "signed_arith": ("add", "sub", "mul", "sdiv", "srem"),
    "signed_cmp": ("eq", "ne", "slt", "sle", "sgt", "sge"),
    "unsigned_cmp_divmod": ("ult", "ule", "ugt", "uge", "udiv", "urem"),
    "bitwise_shift": ("and", "or", "xor", "shl", "shr"),
    "memory_addr": ("load", "store", "ptr_add", "stack_alloc"),
    "alloc": ("alloc",),
    "call": ("call",),
    "macro_expand": ("EXPAND",),
}


def own_regions(path, author):
    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    regions, cur = [], None
    for i, line in enumerate(lines):
        m = GEN_FN.match(line) or GEN_TEST.match(line)
        if m:
            if cur:
                regions.append(cur)
            cur = [m.group(1) in author, i, i]
        elif cur:
            cur[2] = i
    if cur:
        regions.append(cur)
    return lines, [r for r in regions if r[0]]


def control_flow_shapes(path, author):
    """Classify br sites in author-owned regions (same predicates as bloat_survey)."""
    lines, regions = own_regions(path, author)
    out = {"if_single": 0, "if_diamond": 0, "loop_head": 0,
           "cmp_cascade": 0, "other_br": 0, "shared_join_labels": 0}
    for own, a, b in regions:
        blocks, lab, cur = [], None, []
        for ln in range(a, b + 1):
            text = lines[ln]
            if LABEL.match(text):
                if lab is not None or cur:
                    blocks.append((lab, cur))
                lab, cur = text.strip().rstrip(":"), []
            else:
                cur.append((ln, text))
        if lab is not None or cur:
            blocks.append((lab, cur))
        labels = {l for l, _ in blocks if l}
        pos = {l: i for i, (l, _) in enumerate(blocks) if l}
        exits, incoming = {}, collections.Counter()
        for i, (l, body) in enumerate(blocks):
            last = None
            for _, t in reversed(body):
                if t.strip() and not t.strip().startswith("//"):
                    last = t.strip()
                    break
            jm = JMP.match(last) if last else None
            if jm:
                exits[l] = ("jmp", jm.group(1))
                incoming[jm.group(1)] += 1
            elif i + 1 < len(blocks) and blocks[i + 1][0]:
                exits[l] = ("fall", blocks[i + 1][0])
                incoming[blocks[i + 1][0]] += 1
            else:
                exits[l] = ("term", None)
        for l, body in blocks:
            for _, t in body:
                m = BR.match(t.strip())
                if not m or m.group(2) not in labels or m.group(3) not in labels:
                    continue
                tt, ft = m.group(2), m.group(3)
                incoming[tt] += 1
                incoming[ft] += 1
                et, etarg = exits.get(tt, ("term", None))
                ef, ftarg = exits.get(ft, ("term", None))
                is_loop = ((et == "jmp" and etarg in pos and pos[etarg] <= pos[tt]) or
                           (ef == "jmp" and ftarg in pos and pos[ftarg] <= pos[ft]))
                if is_loop:
                    out["loop_head"] += 1
                elif (et in ("jmp", "fall") and etarg == ft) or (ef in ("jmp", "fall") and ftarg == tt):
                    out["if_single"] += 1
                elif et in ("jmp", "fall") and ef in ("jmp", "fall") and etarg == ftarg:
                    out["if_diamond"] += 1
                else:
                    out["other_br"] += 1
        out["shared_join_labels"] += sum(1 for l, n in incoming.items() if n >= 2)
    return out


def construct_counts(path, author):
    lines, regions = own_regions(path, author)
    c = {"br": 0, "jmp": 0, "br_null": 0, "label": 0, "release": 0,
         "temp_def": 0, "single_use_temp": 0, "panic": 0, "return": 0,
         "transfer_take": 0, "phi": 0}
    for op in OPS:
        c[op] = 0
    for own, a, b in regions:
        body = lines[a:b + 1]
        text = "\n".join(body)
        # opcode tally
        for line in body:
            for group, ops in OPS.items():
                if any(re.match(r"^\s*\S+\s*=\s*" + op + r"\s", line)
                       or re.match(r"^\s*" + op + r"\s", line) for op in ops):
                    c[group] += 1
            s = line.strip()
            if BR.match(s):
                c["br"] += 1
            elif JMP.match(s):
                c["jmp"] += 1
            elif s.startswith("br_null"):
                c["br_null"] += 1
            if LABEL.match(s):
                c["label"] += 1
            if RELEASE.match(line):
                c["release"] += 1
            if TEMP_DEF.match(line):
                c["temp_def"] += 1
            if re.match(r"^\s*panic\s", line):
                c["panic"] += 1
            if re.match(r"^\s*return\s", line) or re.match(r"^\s*ret\s", line):
                c["return"] += 1
            if re.search(r"\b(transfer|take)\b", line):
                c["transfer_take"] += 1
            if re.search(r"\bphi\b", line):
                c["phi"] += 1
        # single-use temp definitions (definition + exactly one operand use)
        # one tokenizing pass instead of one regex scan per name
        names = set(TEMP_DEF.match(l).group(1) for l in body if TEMP_DEF.match(l))
        if names:
            occurrences = collections.Counter(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", text))
            c["single_use_temp"] += sum(1 for n in names if occurrences[n] == 2)
    return c


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probes", default=DEFAULT_PROBES)
    ap.add_argument("--srcs", default=DEFAULT_SRCS)
    ap.add_argument("--constructs", action="store_true")
    args = ap.parse_args()

    out = {}
    for sa_name, src_rel in FILES.items():
        author = source_functions(os.path.join(args.srcs, src_rel))
        lines, counts, detail = split(os.path.join(args.probes, sa_name), author)
        total = len(lines)
        src_text = open(os.path.join(args.srcs, src_rel), encoding="utf-8").read().splitlines()
        src_lines = len(src_text)
        n_fns = sum(1 for line in src_text if FN_DECL.match(line))
        n_tests = sum(1 for line in src_text if TEST_DECL.match(line))
        own, imp = counts["own"], counts["imp"]
        out[sa_name] = {
            "sla_source": src_rel,
            "sla_lines": src_lines,
            "author_fns": n_fns,
            "author_tests": n_tests,
            "sa_lines": total,
            "own_lines": own,
            "import_lines": imp,
            "old_ratio_sa_per_sla": round(total / src_lines, 4),
            "new_ratio_own_per_sla": round(own / src_lines, 4),
            "new_ratio_sla_per_own": round(src_lines / own, 4),
            "own_share_pct": round(100 * own / total, 2),
            "detail": detail,
        }
        if args.constructs:
            out[sa_name]["constructs"] = construct_counts(
                os.path.join(args.probes, sa_name), author)
            out[sa_name]["control_flow"] = control_flow_shapes(
                os.path.join(args.probes, sa_name), author)
    print(json.dumps(out, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
