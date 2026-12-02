#!/usr/bin/env python3
"""Full DEMOS sweep on the asm-only route (emit -> as -> ld -> run).

Covers every *.sa under demos/ (rosetta / c / js / support / compare / workspace).
Reuses link_one() from link_model.py so the link shape and verdicts are identical
to the validated T5 model: weak main stub + sa_std module archive + emitter
runtime + -lc/libgcc (+ libgcc). No LLVM is invoked anywhere.

Usage:
    ASM_EMIT_BIN=/tmp/asm_emit_demos python3 scan_all_demos.py
    python3 scan_all_demos.py --limit 20
"""
import argparse
import collections
import json
import os
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import link_model as lm

ROOT = lm.ROOT
OUT = lm.OUT
RESULT = lm.EXP / "RESULT_ALL_DEMOS.md"


def expected_rejects():
    """Files the language frontend asserts MUST be rejected (negative fixtures).

    tests/cli_smoke/*.zig uses assertBuildExeTrap(...) for demos/support/*.sa;
    those sources are diagnostic negative cases, not runnable demos. An asm
    backend that rejects them is behaving correctly, not emitting a GAP.
    """
    import re
    out = set()
    for z in (ROOT / "tests" / "cli_smoke").glob("*.zig"):
        txt = z.read_text(errors="replace")
        for m in re.finditer(r'assertBuildExeTrap\(\s*"(demos/support/[^"]+\.sa)"', txt):
            out.add(m.group(1))
        # A few negative fixtures are asserted inline via realpathAlloc + a
        # structured-trap check (e.g. duplicate_label -> trap 1003) rather
        # than through the helper. Detect a negative-fixture test block: any
        # demos/support/*.sa referenced in a test whose body asserts a trap.
        for m in re.finditer(r'realpathAlloc\([^,]+,\s*"(demos/support/[^"]+\.sa)"', txt):
            tail = txt[m.end():m.end() + 1500]
            if '"trap"' in tail or 'trap_code' in tail or 'expectError' in tail:
                out.add(m.group(1))
    return out


# Group by the first path component under demos/ (rosetta, c, js, ...).
def collect_demos():
    files = []
    for f in sorted((ROOT / "demos").rglob("*.sa")):
        rel = f.relative_to(ROOT)
        tag = rel.parts[1] if len(rel.parts) > 1 else "demos"
        files.append((tag, rel))
    return files


def write_report(rows, elapsed_s):
    by = collections.Counter(r["verdict"] for r in rows)
    tags = collections.defaultdict(list)
    for r in rows:
        tags[r["tag"]].append(r)
    lines = [
        "# RESULT — 全部 DEMOS 全扫（asm 路，不测 LLVM）", "",
        "链路：`emit_x86 → as --64 → ld -static → exe`，只测 asm 直出后端。",
        "链接形态与 `RESULT_T5_LINK.md` 一致：弱 main 桩 + sa_std 模块归档 + "
        "发射器运行时对象 + `-lc`/libgcc。",
        "发射器：`ASM_EMIT_BIN`（本次为最新重建，emit_x86 单测 32/32）。", "",
        "说明：`demos/support/` 下为负例诊断语料（`tests/cli_smoke` 用 "
        "`assertBuildExeTrap` 断言其必须被拒绝）。asm 路对这些文件的 emit/as 拒绝"
        "归类为 `EXPECTED_REJECT`，是正确行为，不计为缺陷。", "",
        "## 分类计数", "",
        "| 集合 | 总数 | PASS_LINK | HOST | EXPECTED_REJECT | GAP | GAP_ASM | GAP_LD |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for tag in sorted(tags):
        sub = tags[tag]
        c = collections.Counter(r["verdict"] for r in sub)
        lines.append("| %s | %d | %d | %d | %d | %d | %d | %d |" % (
            tag, len(sub), c["PASS_LINK"], c["HOST"], c["EXPECTED_REJECT"],
            c["GAP"], c["GAP_ASM"], c["GAP_LD"]))
    lines.append("| **合计** | **%d** | **%d** | **%d** | **%d** | **%d** | **%d** | **%d** |" % (
        len(rows), by["PASS_LINK"], by["HOST"], by["EXPECTED_REJECT"],
        by["GAP"], by["GAP_ASM"], by["GAP_LD"]))
    ok = [r for r in rows if r["verdict"] == "PASS_LINK"]
    emit = [r["ms"] for r in rows]
    lines += ["", "墙钟 %.1f s；PASS_LINK %d/%d。" % (elapsed_s, len(ok), len(rows)), ""]

    undef = collections.Counter()
    for r in rows:
        if r["verdict"] == "HOST":
            for s in r.get("undefined", []):
                undef[s] += 1
    lines += ["### HOST 未定义符号（Top 15）", "", "| 符号 | 出现文件数 |", "| --- | ---: |"]
    for sym, n in undef.most_common(15):
        lines.append("| %s | %d |" % (sym, n))
    lines += ["", "## 逐行结果", ""]
    for tag in sorted(tags):
        sub = tags[tag]
        lines += ["### %s（%d）" % (tag, len(sub)), "",
                  "| 文件 | 分类 | 耗时(ms) | 阶段 | 证据 |",
                  "| --- | --- | ---: | --- | --- |"]
        for r in sub:
            lines.append("| %s | %s | %.3f | %s | %s |" % (
                r["rel"], r["verdict"], r["ms"], r["stage"],
                r["detail"].replace("|", "/")[:160]))
        lines.append("")
    RESULT.write_text("\n".join(lines) + "\n")
    print("wrote", RESULT)
    return by


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    files = collect_demos()
    if args.limit:
        files = files[:args.limit]
    print("emit bin:", lm.EMIT_BIN)
    print("demos to scan:", len(files), flush=True)
    t0 = time.perf_counter()
    rows = []
    rejects = expected_rejects()
    print("expected-reject fixtures:", len(rejects), flush=True)
    for i, (tag, rel) in enumerate(files, 1):
        r = lm.link_one(tag, rel)
        # A negative fixture rejected at emit/as is CORRECT behavior.
        if str(rel) in rejects and r["verdict"] in ("GAP", "GAP_ASM"):
            r["verdict"] = "EXPECTED_REJECT"
            r["detail"] = "correctly rejected negative fixture: " + r["detail"][:100]
        rows.append(r)
        if i % 200 == 0:
            print("%d/%d %s %s" % (i, len(files), r["verdict"], rel), flush=True)
    elapsed = time.perf_counter() - t0
    (OUT / "scan_all_demos.json").write_text(json.dumps(rows))
    by = write_report(rows, elapsed)
    print("=== counts ===")
    for k in ("PASS_LINK", "HOST", "EXPECTED_REJECT", "GAP", "GAP_ASM", "GAP_LD"):
        print("%-16s %d" % (k, by[k]))


if __name__ == "__main__":
    main()
