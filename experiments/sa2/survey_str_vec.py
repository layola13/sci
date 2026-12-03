#!/usr/bin/env python3
"""SA2 segment 22: string / Vec shape census over the 41,998 author-owned SA lines.

Pure measurement segment.  Read-only against the probe box; writes nothing.
Import/coverage rules are inherited verbatim from baseline_split: only
`@sla__<name>` / `@test "<name>"` regions whose name is declared in the SLA
source are counted (the 41,998 own lines); inlined imports, macro definitions
and vtable constants of imported functions are excluded.

=====================================================================
判定口径（先写清，再统计；脚本可复跑）
=====================================================================

D0 分母: baseline_split.own_regions 的全部自有行 = 41,998。所有比例以此为准。

D1 一条链 = 从**一个构造点**出发，在同一函数/@test 区内、沿行序向后紧邻的
   协议链接序列。构造点种子一次，尽量向后吸收引用了「链内已产生的值」
   （直接引用或经同函数 `x = y` 别名赋值传递）的协议行；遇到下列任一即停：
   控制流标签、`!x` 之外的非协议行、或区尾。`!x` 释放行与空行在走链时跳过，
   既不计入链长也不计入命中行（last-use 释放属另一池，不混进来抬数）。
   链长 = 链内协议行数（含构造点本身）。

D2 命中行 = 全部协议行的**并集**（构造点 + 链接），按 (文件, 行号) 去重。
   一条链接若被多条链引用，只归给最近的上游构造点一次，避免重复计数。

D3 string 构造点种类:
   LIT              @const SLA_STR_n = utf8:"..."        （字面量常量声明）
   SLICE_NEW_LIT    EXPAND SLICE_NEW dst, &SLA_STR_n, len（从字面量构 Slice）
   SLICE_NEW_OTHER  EXPAND SLICE_NEW dst, <非字面量源>, len
   BUF_FROM_UTF8    EXPAND STRING_BUF_FROM_UTF8_UNCHECKED dst, src
   BUF_AS_BYTES     EXPAND STRING_BUF_AS_BYTES dst, src
   BUF_AS_STR       EXPAND STRING_BUF_AS_STR dst, src
   FORMAT_BEGIN     EXPAND FORMAT_BEGIN ...（+ FORMAT_PUSH_* 归其链）
   string 链接种类: STR_PTR / STR_LEN / STRING_LEN / SLICE_GET* / PASS_CALL
   （PASS_CALL = 调用实参里传入链内值的 call 行；纯传递）

D4 Vec 构造点: VEC_NEW（EXPAND VEC_NEW dst）、VEC_CLONE（EXPAND VEC_CLONE
   dst, src, width，dst 为新值）。Vec 操作链: VEC_PUSH / VEC_AS_SLICE /
   VEC_LEN_CALL（call @sa_vec_len(&recv)）/ VEC_FIELD_LEN|PTR|CAP
   （load|store recv+Vec_len|Vec_ptr|Vec_cap）/ INDEX_CHAIN
   （br ... -> L_VEC_INDEX_OK* / L_INDEX_OK* 的边界检查块）。

D5 接收者可判性（上轮否决的核心子问）: 对每条 Vec 操作，取接收者 recv。
   - 可判(decidable): recv ∈ 同函数 Vec 值集合 V。V 的构造：本区 VEC_NEW /
     VEC_CLONE 的 dst；再对同区 `x = y` 整行赋值做不动点传播（y∈V ⇒ x∈V）。
     此时接收者的构造声明在同一函数内可见，词法即可判定其类型为 Vec。
   - 不可判(undecidable): recv ∉ V —— 函数参数、跨函数返回值、从结构体字段
     取出的 Vec 等，SA 文本里没有构造声明，必须做接收者类型追踪才能识别。
   报告可判/不可判的**操作点数**及各自占比。

D6 覆盖上限（若放行且全部转化）: = 命中行数 / 41,998 的百分点。估算方法：
   假设每条命中行都能被一条 SA2 高层写法替代，命中行即「可被覆盖的行」。
   同时给出「若每链压成 1 行」的节省行数 = 命中行 − 链数（近似）。
   明确排除: (a) `!x` 与 STRING_BUF_FREE / VEC_FREE 等释放行；(b) 与
   string/Vec 无关的通用 EXPAND 宏行（1,526 池）与 memory_addr 池（4,979）
   不叠加到本估算上；与 Vec_field 重叠的 memory_addr 行单列 overlap 备查。

Usage: python3 experiments/sa2/survey_str_vec.py [--probes DIR] [--srcs DIR]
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

EXP = re.compile(r"^EXPAND\s+([A-Z0-9_]+)\s*(.*)$")
CALL = re.compile(r"^(?:(\S+)\s*=\s*)?call\s+@(\S+)\((.*)\)$")
LIT = re.compile(r"^@const\s+SLA_STR_\d+\s*=\s*utf8:")
STR_REF = re.compile(r"&SLA_STR_\d+")
FIELD = re.compile(r"\b(Vec_len|Vec_ptr|Vec_cap)\b")
ASN = re.compile(r"^(\S+)\s*=\s*(\S+)$")
RELEASE = re.compile(r"^!(\S+)$")
LABEL = re.compile(r"^L[A-Za-z0-9_%]+:\s*$")

# string protocol ops -> (role, link-name)
S_OPS = {
    "SLICE_NEW": ("construct", None),
    "STR_PTR": ("link", "STR_PTR"),
    "STR_LEN": ("link", "STR_LEN"),
    "STRING_LEN": ("link", "STRING_LEN"),
    "SLICE_GET": ("link", "SLICE_GET*"),
    "SLICE_GET_LEN": ("link", "SLICE_GET*"),
    "SLICE_GET_U8": ("link", "SLICE_GET*"),
    "STRING_BUF_FROM_UTF8_UNCHECKED": ("construct", None),
    "STRING_BUF_AS_BYTES": ("construct", None),
    "STRING_BUF_AS_STR": ("construct", None),
    "FORMAT_BEGIN": ("construct", None),
    "FORMAT_PUSH_SLICE": ("link", "FORMAT_PUSH*"),
    "FORMAT_PUSH_I64": ("link", "FORMAT_PUSH*"),
    "FORMAT_PUSH_BYTES": ("link", "FORMAT_PUSH*"),
}
V_OPS = {"VEC_NEW", "VEC_CLONE", "VEC_PUSH", "VEC_AS_SLICE",
         "VEC_FREE", "VEC_CLONE"}
V_RELEASES = {"VEC_FREE", "STRING_BUF_FREE"}


def toks(s):
    return re.findall(r"[A-Za-z_]\w*|\d+", s)


def sample(store, key, fname, lineno, text, cap=4):
    lst = store.setdefault(key, [])
    if len(lst) < cap:
        lst.append({"file": fname, "line": lineno, "text": text.strip()})


def classify(s):
    """Return (role, kind, produced, referenced, receiver) for one SA line."""
    m = EXP.match(s)
    if m:
        op, rest = m.groups()
        args = [a.strip() for a in rest.split(",")]
        if op in S_OPS:
            role, link = S_OPS[op]
            produced, referenced = set(), set()
            if op == "SLICE_NEW":
                produced.add(args[0])
                src = args[1] if len(args) > 1 else ""
                referenced.update(toks(src))
                kind = "SLICE_NEW_LIT" if STR_REF.search(src) else "SLICE_NEW_OTHER"
            elif op == "STRING_BUF_FROM_UTF8_UNCHECKED":
                produced.add(args[0]); referenced.update(toks(rest)); kind = "BUF_FROM_UTF8"
            elif op == "STRING_BUF_AS_BYTES":
                produced.add(args[0]); referenced.update(toks(rest)); kind = "BUF_AS_BYTES"
            elif op == "STRING_BUF_AS_STR":
                produced.add(args[0]); referenced.update(toks(rest)); kind = "BUF_AS_STR"
            elif op == "FORMAT_BEGIN":
                produced.update(toks(rest)); kind = "FORMAT_BEGIN"
            else:
                if args:
                    produced.add(args[0])
                referenced.update(toks(rest))
                kind = link
            return (role, kind, produced, referenced, None)
        if op in ("VEC_NEW", "VEC_CLONE", "VEC_PUSH", "VEC_AS_SLICE", "VEC_FREE"):
            if op == "VEC_NEW":
                return ("vconstruct", "VEC_NEW", {args[0]}, set(), None)
            if op == "VEC_CLONE":
                return ("vconstruct", "VEC_CLONE", {args[0]}, set(), args[1] if len(args) > 1 else None)
            if op == "VEC_PUSH":
                return ("vop", "VEC_PUSH", set(), set(toks(rest)), args[0])
            if op == "VEC_AS_SLICE":
                recv = args[1] if len(args) > 1 else args[0]
                return ("vop", "VEC_AS_SLICE", {args[0]}, set(), recv)
            return ("vrelease", "VEC_FREE", set(), set(), args[0])
    if LIT.match(s):
        return ("construct", "LIT", {"SLA_STR"}, set(), None)
    if RELEASE.match(s):
        return ("release", "RELEASE", set(), set(), RELEASE.match(s).group(1))
    m = CALL.match(s)
    if m:
        dst, callee, args = m.groups()
        if callee == "sa_vec_len":
            recv = args.strip().lstrip("&")
            return ("vop", "VEC_LEN_CALL", {dst} if dst else set(), set(), recv)
        return ("passcall", "PASS_CALL", {dst} if dst else set(), set(toks(args)), None)
    m = ASN.match(s)
    if m:
        return ("alias", "ALIAS", {m.group(1)}, {m.group(2)}, None)
    if LABEL.match(s):
        return ("label", "LABEL", set(), set(), None)
    fm = FIELD.search(s)
    if fm:
        # load/store <base>+<field> ...
        base = re.split(r"\s*\+\s*", s, 1)[0]
        base = re.sub(r"^\s*(?:\S+\s*=\s*)?(?:load|store)\s+", "", base).strip()
        op = "VEC_FIELD_" + fm.group(1).split("_")[1].upper()
        return ("vop", op, set(), set(), base)
    if re.match(r"^br\s.*->", s) and re.search(r"L_VEC_INDEX_OK", s):
        return ("vop", "VEC_INDEX_CHAIN", set(), set(), None)
    if re.match(r"^br\s.*->", s) and re.search(r"L_INDEX_OK", s):
        return ("index", "GENERIC_INDEX_CHAIN", set(), set(), None)
    return ("other", "OTHER", set(), set(), None)


def walk_chains(lines, a, b, fname, kinds, hit, links, samples, chains):
    """Seed a chain at each string construct; absorb contiguous protocol links."""
    live = set()
    i = a
    while i <= b:
        role, kind, prod, ref, _ = classify(lines[i].strip())
        if role != "construct":
            i += 1
            continue
        chain_len = 1
        live = set(prod)
        src = (fname, i)
        hit.add(src)
        kinds[kind] += 1
        chains.append((kind, chain_len, fname, i + 1))
        sample(samples, kind, fname, i + 1, lines[i])
        j = i + 1
        while j <= b:
            r2, k2, p2, ref2, _ = classify(lines[j].strip())
            if r2 in ("release", "vrelease"):
                j += 1  # skip last-use release; never counted in chain/hit
                continue
            if r2 == "label" or r2 == "other":
                break
            touches = bool(ref2 & live) or bool(p2 & live) or (r2 == "alias" and (ref2 & live))
            if r2 == "link" and touches:
                hit.add((fname, j)); links[k2] += 1
                sample(samples, k2, fname, j + 1, lines[j])
                live |= p2
                chain_len += 1
                chains[-1] = (kind, chain_len, fname, i + 1)
            elif r2 == "passcall" and touches:
                hit.add((fname, j)); links["PASS_CALL"] += 1
                sample(samples, "PASS_CALL", fname, j + 1, lines[j])
                live |= p2
                chain_len += 1
                chains[-1] = (kind, chain_len, fname, i + 1)
            elif r2 == "alias" and (ref2 & live):
                live |= p2  # alias propagation; not a hit line itself
            else:
                break
            j += 1
        i = j if j > i + 1 else i + 1
    return live


def vec_values(body):
    vals = set()
    for s in body:
        role, kind, prod, _ref, _recv = classify(s.strip())
        if role == "vconstruct":
            vals |= prod
    for _ in range(6):
        grew = False
        for s in body:
            _r, _k, prod, ref, _rc = classify(s.strip())
            if prod and ref and (ref & vals) and not (prod & vals):
                vals |= prod; grew = True
        if not grew:
            break
    return vals


def census(probes, srcs):
    # Task denominator 41,998: baseline_split.split counts include own vtable
    # constants (320 lines) that own_regions does not; keep the two explicit.
    region_total = 0
    denominator = 0
    str_hit, vec_hit = set(), set()
    str_kinds, str_links, str_samples = collections.Counter(), collections.Counter(), {}
    chains = []
    vec_kinds, vec_samples = collections.Counter(), {}
    recv = collections.Counter()
    recv_names = {"dec": collections.Counter(), "und": collections.Counter()}
    excluded = collections.Counter()
    overlap_memaddr = 0

    for sa_name, src_rel in B.FILES.items():
        author = B.source_functions(os.path.join(srcs, src_rel))
        _all, counts, _detail = B.split(os.path.join(probes, sa_name), author)
        denominator += counts["own"]
        lines, regions = B.own_regions(os.path.join(probes, sa_name), author)
        for _own, a, b in regions:
            region_total += b - a + 1
            body = [lines[i] for i in range(a, b + 1)]
            walk_chains(lines, a, b, sa_name, str_kinds, str_hit, str_links, str_samples, chains)
            vvals = vec_values(body)
            for i in range(a, b + 1):
                role, kind, _prod, _ref, r = classify(lines[i].strip())
                if role == "vconstruct":
                    vec_hit.add((sa_name, i)); vec_kinds[kind] += 1
                    sample(vec_samples, kind, sa_name, i + 1, lines[i])
                    if kind == "VEC_CLONE" and r:
                        d = "dec" if r in vvals else "und"
                        recv[(kind, d)] += 1
                        recv_names[d][r] += 1
                elif role == "index":
                    vec_kinds[kind] += 1
                    sample(vec_samples, kind, sa_name, i + 1, lines[i])
                elif role == "vop":
                    vec_hit.add((sa_name, i)); vec_kinds[kind] += 1
                    sample(vec_samples, kind, sa_name, i + 1, lines[i])
                    if kind.startswith("VEC_FIELD_"):
                        overlap_memaddr += 1
                    if r is not None and r != "":
                        dec = "dec" if r in vvals else "und"
                        recv[(kind, dec)] += 1
                        recv_names[dec][r] += 1
                elif role == "vrelease":
                    excluded["VEC_FREE"] += 1
                elif role == "release":
                    excluded["bang_release"] += 1
                elif kind in ("STRING_BUF_FREE",):
                    excluded["STRING_BUF_FREE"] += 1

    chain_len_hist = collections.Counter(n for _k, n, _f, _l in chains)
    dec = sum(v for (_k, d), v in recv.items() if d == "dec")
    und = sum(v for (_k, d), v in recv.items() if d == "und")
    nstr, nvec = len(str_hit), len(vec_hit)
    ngen = vec_kinds.get("GENERIC_INDEX_CHAIN", 0)
    den = denominator
    pf_str = collections.Counter(f for f, _i in str_hit)
    pf_vec = collections.Counter(f for f, _i in vec_hit)
    return {
        "denominator_own_lines": den,
        "per_file_hits": {
            f: {"string": pf_str.get(f, 0), "vec": pf_vec.get(f, 0)} for f in B.FILES
        },
        "string_vec_hit_overlap_lines": len(str_hit & vec_hit),
        "census_region_lines": region_total,
        "口径": "见脚本 docstring D0-D6；命中行按 (文件,行号) 去重，释放行不计入。",
        "string": {
            "hit_lines": nstr,
            "pct_of_41998": round(100.0 * nstr / den, 3),
            "by_construct_kind": {
                k: {"sites": str_kinds[k], "samples": str_samples.get(k, [])}
                for k in sorted(str_kinds)
            },
            "link_lines": dict(str_links.most_common()),
            "chains": {
                "count": len(chains),
                "length_histogram": {str(k): v for k, v in sorted(chain_len_hist.items())},
            },
            "ceiling": {
                "coverable_lines": nstr,
                "pct_point_of_41998": round(100.0 * nstr / den, 3),
                "save_lines_if_one_per_chain": nstr - len(chains),
                "method": "D6: 命中行即若放行且全部转化的可覆盖行；排除 !x/VEC_FREE/STRING_BUF_FREE 与通用 EXPAND 池。",
            },
        },
        "vec": {
            "hit_lines": nvec,
            "pct_of_41998": round(100.0 * nvec / den, 3),
            "by_kind": {
                k: {"sites": vec_kinds[k], "samples": vec_samples.get(k, [])}
                for k in sorted(vec_kinds)
            },
            "receiver_decidability": {
                "total_ops": dec + und,
                "decidable": dec,
                "undecidable": und,
                "decidable_pct": round(100.0 * dec / (dec + und), 2) if dec + und else 0,
                "undecidable_pct": round(100.0 * und / (dec + und), 2) if dec + und else 0,
                "by_op": {k: {"dec": v[0], "und": v[1]} for k, v in sorted(
                    {kk: (recv.get((kk, "dec"), 0), recv.get((kk, "und"), 0))
                     for kk in set(k for k, _d in recv)}.items())},
                "top_undecidable_names": recv_names["und"].most_common(12),
                "top_decidable_names": recv_names["dec"].most_common(12),
            },
            "generic_index_chain_sites_not_in_ceiling": ngen,
            "ceiling": {
                "coverable_lines": nvec,
                "pct_point_of_41998": round(100.0 * nvec / den, 3),
                "broad_with_generic_index": nvec + ngen,
                "broad_pct_point_of_41998": round(100.0 * (nvec + ngen) / den, 3),
                "method": "D6: 严格口径只含 VEC_NEW/CLONE/PUSH/AS_SLICE/LEN_CALL/FIELD_*/VEC_INDEX_CHAIN；"
                          "泛化 L_INDEX_OK 边界检查块单列，不计入严格上限；排除释放行。",
            },
        },
        "overlap_and_exclusions": {
            "vec_field_lines_also_in_memory_addr_pool": overlap_memaddr,
            "excluded_release_lines": dict(excluded),
            "note": "通用 EXPAND 池 1,526 与 memory_addr 池 4,979 不叠加；上面 overlap 仅供主会话去重。",
        },
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--probes", default=B.DEFAULT_PROBES)
    ap.add_argument("--srcs", default=B.DEFAULT_SRCS)
    args = ap.parse_args()
    print(json.dumps(census(args.probes, args.srcs), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
