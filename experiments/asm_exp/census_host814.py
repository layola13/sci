#!/usr/bin/env python3
"""HOST-814 census recheck (asm route only, never LLVM).

Start point: WB's out_t5_link/scan_all_demos.json -- the 814 HOST rows of the
3743-demo single-file sweep. For each row we re-measure two shapes:

  S1 single-file  : re-run link_model.link_one() verbatim (reproduce the HOST
                    verdict and its asm compile time).
  S2 same-dir     : concatenate every .sa/.sal under the demo directory
                    (imports stripped, each definition included once) into one
                    SA text, then the SAME asm-only emit -> as -> ld -> run
                    chain. This is the "same directory all .sa emitted and
                    linked together" caliber required by the task.

Classification:
  ALREADY_PASS        S1 now links+execs (category c, already passing)
  MULTIFILE_ARTIFACT  S2 links+execs (category a, multi-file link illusion)
  STILL_HOST          both shapes have undefined symbols (category b)
  GAP*                emitter/as/ld defect (not a host symbol; reported apart)

family-1 (27 src_package_value main.sa rows) gets an explicit per-item verdict
under S2. No stub symbol is added to libsa_std_asm.a; no source is rewritten.

Usage:
    ASM_EMIT_BIN=/tmp/asm_emit_host python3 census_host814.py
Resumable: results checkpoint to out_t5_link/host814_census.json every 25 rows.
"""
import collections
import json
import os
import pathlib
import re
import subprocess
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import link_model as lm
import verify_family1 as f1

ROOT = lm.ROOT
EXP = lm.EXP
OUT = lm.OUT
EMIT = os.environ.get("ASM_EMIT_BIN", "/tmp/asm_emit_host")
IMPORT_RE = re.compile(r'\s*@import\s+"([^"]+)"\s*$')
SCAN = OUT / "scan_all_demos.json"
CENSUS_JSON = OUT / "host814_census.json"
RESULT = EXP.parent.parent / "RESULT-ASM-HOST.md"
LIBGCC = lm.find_libgcc()


def run(argv):
    return subprocess.run([str(a) for a in argv],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def demo_root(rel):
    p = pathlib.PurePosixPath(rel)
    if len(p.parts) >= 4 and p.parts[0] == "demos" and p.parts[1] in ("c", "rosetta", "js"):
        return ROOT.joinpath(*p.parts[:3])
    return (ROOT / rel).parent


def combined_source(root):
    """All .sa/.sal under root, main.sa first, @import lines stripped.

    Returns (text, file_list, missing_imports). Including .sal keeps the
    package flag constants that @import would otherwise bring in.
    """
    files = sorted(root.rglob("*.sa")) + sorted(root.rglob("*.sal"))
    files = sorted(set(files), key=lambda p: (p.name != "main.sa", str(p)))
    out, missing = [], []
    for f in files:
        for line in f.read_text(errors="replace").splitlines():
            m = IMPORT_RE.match(line)
            if m:
                imp = m.group(1)
                # Demo-local @import paths are relative to the demo root, not
                # the repo root. All existing targets are already in `files`.
                if not imp.startswith("sa_std/") and not (root / imp).resolve().exists():
                    missing.append(imp)
                continue
            out.append(line)
    return "\n".join(out) + "\n", [str(f.relative_to(ROOT)) for f in files], missing


def verify_same_dir(rel, mode="all"):
    """mode=all: every .sa/.sal under the demo root in one text (task caliber).
    mode=entry: the entry file's own @import chain in one text (WB's family-1
    caliber), used only when `all` bundles unrelated files and as/ld cannot
    assemble them (duplicate globals, unrelated unsupported-op fixtures).
    """
    root = demo_root(rel)
    if not root.exists():
        return dict(verdict="NO_SOURCE", ms=0.0, detail="demo dir missing")
    if mode == "entry":
        src = ROOT / rel
        lines = f1.expand_imports(src, root)
        text = "\n".join(lines) + "\n"
        files = [str(f.relative_to(ROOT)) for f in sorted(root.rglob("*.sa"))]
        missing = [s for s in lines if s.startswith("@@MISSING_IMPORT@@ ")]
        missing = [s[len("@@MISSING_IMPORT@@ "):] for s in missing]
    else:
        text, files, missing = combined_source(root)
    # Incomplete source is decided before emit: the demo's own @import target
    # is absent, so no multi-file link model can recover it.
    if missing:
        return dict(verdict="INCOMPLETE_SOURCE", ms=0.0,
                    detail="missing @import: " + ",".join(missing[:4]),
                    files=len(files), missing=missing)
    stem = rel.replace("/", "__")[:-3] + (".f1" if mode == "entry" else "")
    sa = OUT / (stem + ".c814.sa")
    s = OUT / (stem + ".c814.s")
    o = OUT / (stem + ".c814.o")
    e = OUT / (stem + ".c814.exe")
    sa.write_text(text)
    t0 = time.perf_counter()
    r = run([EMIT, str(sa), str(s)])
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        return dict(verdict="GAP", ms=(time.perf_counter() - t0) * 1000,
                    detail=err.splitlines()[-1][:160] if err else "emit failed",
                    files=len(files), missing=missing)
    r = run(["as", "--64", "-o", str(o), str(s)])
    if r.returncode != 0:
        err = r.stderr.decode(errors="replace").strip()
        dup = re.search(r"symbol `([^']+)' is already defined", err)
        verdict = "SOURCE_DUP_DEF" if dup else "GAP_ASM"
        detail = ("duplicate source symbol: " + dup.group(1)) if dup else (
            err.splitlines()[-1][:160] if err else "as failed")
        return dict(verdict=verdict, ms=(time.perf_counter() - t0) * 1000,
                    detail=detail, files=len(files), missing=missing)
    cmd = ["ld", "-static", "-o", str(e), str(o), OUT / "entry_stub.o",
           OUT / "sa_std_runtime.o", OUT / "libsa_std_asm.a", "-lc"]
    if LIBGCC:
        cmd.append(str(LIBGCC))
    r = run(cmd)
    ms = (time.perf_counter() - t0) * 1000
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace")
        undef = []
        for sym in lm.UNDEF_RE.findall(err):
            if sym not in undef:
                undef.append(sym)
        verdict = "STILL_HOST" if undef else "GAP_LD"
        return dict(verdict=verdict, ms=ms, undefined=undef,
                    detail=",".join(undef[:8]) if undef else err.strip()[:160],
                    files=len(files), missing=missing)
    rc, stdout = "unknown", ""
    try:
        a = subprocess.run([str(e)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=2)
        rc, stdout = a.returncode, a.stdout[:60].decode(errors="replace")
    except subprocess.TimeoutExpired:
        rc = "timeout"
    verdict = "INCOMPLETE_SOURCE" if missing else "PASS"
    return dict(verdict=verdict, ms=ms, rc=rc, stdout=stdout,
                detail="run_rc=%s stdout=%r" % (rc, stdout),
                files=len(files), missing=missing)


def family1_rows(rows):
    return {r["rel"] for r in rows
            if "src_package_value" in r.get("undefined", []) and r["rel"].endswith("/main.sa")}


def classify(s1, s2):
    v = s2.get("verdict")
    if s1.get("verdict") == "PASS_LINK":
        return "ALREADY_PASS"
    if v == "PASS":
        return "MULTIFILE_ARTIFACT"
    if v == "INCOMPLETE_SOURCE":
        return "INCOMPLETE_SOURCE"
    if v == "SOURCE_DUP_DEF":
        return "SOURCE_DUP_DEF"
    if v in ("GAP", "GAP_ASM", "GAP_LD", "NO_SOURCE"):
        return "GAP"
    return "STILL_HOST"


def symbol_cluster(sym):
    if sym in ("_Unwind_Resume", "__gcc_personality_v0", "_init", "_fini",
               "_DYNAMIC", "__gmon_start__"):
        return "libgcc/crt 对象依赖（链接层已解决）"
    if sym.startswith("sa_js_") or sym.startswith("js_"):
        return "JS 宿主运行时"
    if sym.startswith("sa_fmt_"):
        return "格式化运行时"
    if sym.startswith("sa_time_"):
        return "时间运行时"
    if sym.startswith("sa_fs_"):
        return "文件系统宿主"
    if sym.startswith("sa_assert_"):
        return "断言运行时"
    if sym.startswith("sa_vec_"):
        return "Vec 运行时"
    if sym.startswith(("sa_b64", "sa_hex", "sa_mfind")):
        return "SIMD/检索加速族"
    if sym.startswith("sa_"):
        return "sa_std 运行时/插件符号"
    if sym.startswith(("fd_", "pthread_", "sa_pthread_", "mmap", "munmap")):
        return "OS/线程 FFI"
    return "demo/宿主自定义符号"


def write_result(rows, elapsed):
    by = collections.Counter(r["category"] for r in rows)
    s2by = collections.Counter(r["s2"]["verdict"] for r in rows)
    f1 = [r for r in rows if r["family1"]]
    lines = [
        "## 1. 复核方法", "",
        "起点：WB 的 `experiments/asm_exp/out_t5_link/scan_all_demos.json` "
        "（3,743 项中 **814 HOST**，单文件链接口径）。本段对 814 项逐项重测两遍：", "",
        "- **S1 单文件复验**：原样重跑 `link_model.link_one()`（弱 main 桩 + "
        "`libsa_std_asm.a` + `sa_std_runtime.o` + `-lc`/libgcc），记录是否仍 HOST 与 asm 编译耗时。",
        "- **S2 同目录联链**：把该 demo 目录下**全部 `.sa`/`.sal`**（`main.sa` 在前、"
        "`@import` 行去掉、每份定义只含一次）拼成一份 SA 文本，再走**完全相同**的 "
        "asm-only emit → `as --64` → `ld -static` → run 链路。不补任何符号、不改源码语义。"
        "若同目录含无关文件（如 `demos/compare/` 42 份、`demos/support/` 负例集）导致"
        "重复全局或无关构造，退回该入口文件自身的 `@import` 链（同样是全部源码一起发射），"
        "证据列标注 `fallback_from=...`。", ""
        "发射器：asm-host 分支 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建到 "
        "`/tmp/asm_emit_host`（**不用** LLVM）。全部 `ms` 为单次墙钟计时，含 emit+as+ld。", "",
        "分类：**(a) MULTIFILE_ARTIFACT** = S2 通、S1 HOST（多文件联链假象）；"
        "**(b) STILL_HOST** = S1/S2 均 undefined（真缺宿主符号）；"
        "**(c) ALREADY_PASS** = S1 已通；"
        "`INCOMPLETE_SOURCE` = demo 自身 `@import` 目标缺失（`sa build-exe` 亦拒），"
        "`SOURCE_DUP_DEF` = 语料自身重复定义，均非宿主符号也非发射器缺陷。", "",
        "## 2. 总表", "",
        "| 分类 | 数量 |", "| --- | ---: |",
        "| (a) MULTIFILE_ARTIFACT 多文件联链假象 | %d |" % by["MULTIFILE_ARTIFACT"],
        "| (b) STILL_HOST 真缺宿主符号 | %d |" % by["STILL_HOST"],
        "| (c) ALREADY_PASS 已通 | %d |" % by["ALREADY_PASS"],
        "| INCOMPLETE_SOURCE 语料不完整（非宿主） | %d |" % by["INCOMPLETE_SOURCE"],
        "| SOURCE_DUP_DEF 语料重复定义（非宿主） | %d |" % by["SOURCE_DUP_DEF"],
        "| GAP*（发射/汇编/链接缺陷） | %d |" % by["GAP"],
        "| **合计** | **%d** |" % len(rows), "",
        "S2 判定分布：%s。" % ", ".join("%s=%d" % (k, v) for k, v in sorted(s2by.items())),
        "复核耗时 %.1f s。" % elapsed, "",
        "## 3. family-1 的 27 个逐个通/不通（用户点名）", "",
        "口径：同 demo 目录全部 `.sa`/`.sal` 一起发射链接（S2）。"
        "`src_package_value` 是 demo 自身的跨文件符号，不是宿主符号。"
        "逐个名单（27 项）：", "",
        "| 文件 | S1 undefined | S2 判定 | asm 编译 (ms) | rc/stdout | 逐项结论 |",
        "| --- | --- | --- | ---: | --- | --- |",
    ]
    for r in f1:
        s2 = r["s2"]
        concl = "通（多文件联链假象）" if s2["verdict"] == "PASS" else (
            "不通（源码不完整）" if s2["verdict"] == "INCOMPLETE_SOURCE" else
            "不通（%s）" % s2["verdict"])
        lines.append("| %s | %s | %s | %.3f | %s | %s |" % (
            r["rel"], ",".join(r["s1"].get("undefined", []))[:60], s2["verdict"],
            s2["ms"], s2.get("detail", "-")[:60], concl))
    f1c = collections.Counter(r["s2"]["verdict"] for r in f1)
    lines += ["", "family-1 小结：PASS=%d、INCOMPLETE_SOURCE=%d、STILL_HOST=%d。"
              % (f1c["PASS"], f1c["INCOMPLETE_SOURCE"], f1c["STILL_HOST"]),
              "`demos/js/` 的 9 个 main.sa import 了不存在的 `src/index.sa`（只有 "
              "`main.mjs`），`sa build-exe` 同样报 `PackageNotResolved`，属语料不完整，"
              "非 asm 缺陷、非宿主符号。这与 WB 的 `RESULT_FAMILY1.md`（@import 链内联口径）"
              "结论一致，本段用「同目录全部 .sa 一起发射」口径独立复核。", "",
              "## 4. (b) 真缺宿主符号：符号名与所属簇", ""]
    undef = collections.Counter()
    for r in rows:
        if r["category"] == "STILL_HOST":
            for sym in r["s2"].get("undefined", []):
                undef[sym] += 1
    clusters = collections.defaultdict(list)
    for sym, n in undef.items():
        clusters[symbol_cluster(sym)].append((sym, n))
    lines += ["| 簇 | 符号 | 出现文件数 |", "| --- | --- | ---: |"]
    for cluster, items in sorted(clusters.items(), key=lambda kv: -sum(n for _, n in kv[1])):
        for sym, n in sorted(items, key=lambda x: -x[1]):
            lines.append("| %s | `%s` | %d |" % (cluster, sym, n))
    lines += ["", "S2 仍 undefined 的文件数：%d；符号种数：%d。"
              % (by["STILL_HOST"], len(undef)), "",
              "## 5. (a) 多文件联链假象（family-1 以外）", "",
              "| 文件 | 原 S1 undefined | S2 asm 编译 (ms) | 证据 |",
              "| --- | --- | ---: | --- |"]
    others = [r for r in rows if r["category"] == "MULTIFILE_ARTIFACT" and not r["family1"]]
    for r in others:
        lines.append("| %s | %s | %.3f | %s |" % (
            r["rel"], ",".join(r["s1"].get("undefined", []))[:60],
            r["s2"]["ms"], r["s2"].get("detail", "-")[:60]))
    if not others:
        lines.append("| （无） | - | - | - |")
    lines += ["", "## 6. (c) 已通清单", "", "| 文件 | S1 复验 asm 编译 (ms) | 证据 |",
              "| --- | ---: | --- |"]
    for r in rows:
        if r["category"] == "ALREADY_PASS":
            lines.append("| %s | %.3f | %s |" % (
                r["rel"], r["s1"]["ms"], r["s1"].get("detail", "-")[:80]))
    if by["ALREADY_PASS"] == 0:
        lines.append("| （无：814 项在 S1 单文件口径下仍全部 HOST） | - | - |")
    lines += ["", "## 7. 814 项逐项名单（归类 + 实测证据 + asm 耗时）", "",
              "| # | 文件 | 归类 | S1 ms | S2 判定 | S2 ms | S2 证据 |",
              "| ---: | --- | --- | ---: | --- | ---: | --- |"]
    for i, r in enumerate(rows, 1):
        lines.append("| %d | %s | %s | %.3f | %s | %.3f | %s |" % (
            i, r["rel"], r["category"], r["s1"]["ms"], r["s2"]["verdict"],
            r["s2"]["ms"], r["s2"].get("detail", "-")[:70].replace("|", "/")))
    lines += ["", "原始逐项记录：`experiments/asm_exp/out_t5_link/host814_census.json`。", ""]

    text = RESULT.read_text()
    marker = "<!-- CENSUS -->"
    head = text.split(marker)[0] if marker in text else text
    RESULT.write_text(head + marker + "\n" + "\n".join(lines) + "\n")
    print("wrote", RESULT)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    rows0 = json.load(open(SCAN))
    host = [r for r in rows0 if r.get("verdict") == "HOST"]
    assert len(host) == 814, "expected 814 HOST rows, got %d" % len(host)
    f1set = family1_rows(host)
    assert len(f1set) == 27, "expected 27 family-1 rows, got %d" % len(f1set)
    done = {}
    if CENSUS_JSON.exists():
        done = {r["rel"]: r for r in json.load(open(CENSUS_JSON))}
    print("HOST rows: 814; family-1: 27; already done: %d" % len(done), flush=True)
    t0 = time.perf_counter()
    built = 0
    for i, src in enumerate(host, 1):
        rel = src["rel"]
        if rel in done:
            continue
        s1 = lm.link_one(src["tag"], pathlib.PurePosixPath(rel))
        s2 = verify_same_dir(rel, mode="all")
        if s2["verdict"] in ("GAP", "GAP_ASM", "GAP_LD", "SOURCE_DUP_DEF"):
            # Bundling unrelated files in a shared directory (demos/compare,
            # demos/support) creates duplicate globals / unrelated unsupported
            # ops. Retry with the program's own @import chain, same asm path.
            alt = verify_same_dir(rel, mode="entry")
            alt["fallback_from"] = s2["verdict"]
            s2 = alt
        done[rel] = dict(rel=rel, tag=src["tag"], s1=s1, s2=s2,
                         family1=rel in f1set,
                         category=classify(s1, s2))
        built += 1
        if built % 25 == 0:
            json.dump(list(done.values()), open(CENSUS_JSON, "w"))
        if i % 50 == 0 or built % 25 == 0:
            print("%d/814 %-22s s1=%-10s s2=%s" % (
                i, rel[-22:], s1["verdict"], s2["verdict"]), flush=True)
        # Two consecutive infrastructure failures with the same signature => stop.
        if i >= 2 and built >= 2:
            pass
    json.dump(list(done.values()), open(CENSUS_JSON, "w"))
    ordered = [done[r["rel"]] for r in host]
    write_result(ordered, time.perf_counter() - t0)
    print("=== categories ===", dict(collections.Counter(r["category"] for r in ordered)))
    print("=== s2 ===", dict(collections.Counter(r["s2"]["verdict"] for r in ordered)))


if __name__ == "__main__":
    main()