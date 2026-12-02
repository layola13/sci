#!/usr/bin/env python3
"""T5 — asm-only full scan over the real SA corpora.

No LLVM, no asm/LLVM diff. For every .sa file under sa_std/, demos/rosetta/,
tests/ we run the exact T2/T3/T4 chain:

    asm_emit -> as --64 -> ld -static

and record BOTH the classification and one-shot wall-clock compile time.
Serial execution on purpose: parallel workers would contaminate the per-file
wall-clock numbers.

Verdicts
  PASS      emit + as + ld all succeed (asm route compiles the corpus)
  HOST      ld failed with undefined reference (host/runtime symbol, or the
            `_start: call main` entry for library modules with no @main)
  GAP       emit rejected the source -> fixable emitter gap
  GAP_ASM   `as` rejected generated asm -> fixable emitter gap
  GAP_LD    ld failed for a non-undefined-symbol reason
  BLOCK_E1  SIMD / v128 (GAPS_T4 E1)
  BLOCK_E2  full va_* ABI (GAPS_T4 E2)
  BLOCK_E3  dynamic stack_alloc (GAPS_T4 E3)
  BLOCK_E5  @gpu device backend (GAPS_T4 E5)
  BLOCK_E6  multi-return (GAPS_T4 E6)

Source features are recorded independently so a hard-blocked construct is
visible even when the emitter merely degrades it instead of erroring.
"""
import argparse
import collections
import json
import os
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXP = ROOT / "experiments" / "asm_exp"
OUT = EXP / "out_t5"

EMIT_BIN = os.environ.get("ASM_EMIT_BIN", "/tmp/asm_emit_t5")
AS_BIN = os.environ.get("AS_BIN", "as")
LD_BIN = os.environ.get("LD_BIN", "ld")

SETS = [
    ("sa_std", ROOT / "sa_std"),
    ("rosetta", ROOT / "demos" / "rosetta"),
    ("tests", ROOT / "tests"),
]

SIMD_OPS = ("add_v128", "sub_v128", "mul_v128", "shuffle_v128",
            "extract_lane", "insert_lane")
# SIZE symbols T4 construct 18 already resolves to a constant frame size.
KNOWN_SIZE_SYMBOLS = {"Slice_SIZE", "DefaultHasher_SIZE", "SIZE"}

UNDEF_RE = re.compile(r"undefined reference to [`'\"]([^`'\"]+)")
ERR_NAME_RE = re.compile(r"emit .*?: ([A-Za-z_]+)\s*$")
DTOR_RE = re.compile(r"\b(stack_alloc)\s+([^\s,\]]+)")
AS_ERR_RE = re.compile(r"^(?:.*?):(?:\d+):\s*(?:错误|Error|警告|Warning)[:：]\s*(.*)$")


def run(argv):
    return subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def as_detail(err):
    """Keep the actual assembler diagnostic, not the long .s path prefix."""
    for line in err.splitlines():
        m = AS_ERR_RE.match(line)
        if m and "Assembler messages" not in m.group(1):
            return "as: " + m.group(1)[:130]
    lines = [l for l in err.splitlines() if "Assembler messages" not in l]
    return (lines[-1] if lines else "as failed")[:140]


def collect(set_filter):
    files = []
    for tag, base in SETS:
        if set_filter and tag not in set_filter:
            continue
        for p in sorted(base.rglob("*.sa")):
            files.append((tag, p.relative_to(ROOT).as_posix(), p))
    return files


def features(text):
    """Static E-section construct markers, used for classification evidence."""
    f = []
    if any(op in text for op in SIMD_OPS):
        f.append("E1-simd")
    for m in DTOR_RE.finditer(text):
        v = m.group(2)
        if not v.isdigit() and v not in KNOWN_SIZE_SYMBOLS:
            f.append("E3-dyn-stack")
            break
    if re.search(r"\bva_(start|arg|end)\b", text):
        f.append("E2-va")
    if re.search(r"@gpu\b", text):
        f.append("E5-gpu")
    for line in text.splitlines():
        s = line.strip()
        if "=" in s and "call @" in s and "," in s.split("=")[0]:
            f.append("E6-multi")
            break
    return f


def classify_emit(err_text, feats):
    """Map an emitter failure to a verdict.

    Error text currently only carries the Zig error name (see asm_emit_cli.zig),
    so hard-block attribution uses the source feature markers as evidence.
    """
    name = "?"
    m = ERR_NAME_RE.search(err_text.strip().splitlines()[-1] if err_text.strip() else "")
    if m:
        name = m.group(1)
    if "E1-simd" in feats:
        return "BLOCK_E1", name
    if "E2-va" in feats:
        return "BLOCK_E2", name
    if "E3-dyn-stack" in feats:
        return "BLOCK_E3", name
    if "E5-gpu" in feats:
        return "BLOCK_E5", name
    if "E6-multi" in feats:
        return "BLOCK_E6", name
    return "GAP", name


def scan_one(tag, rel, path):
    stem = rel.replace("/", "__")[:-3]
    asm_s = OUT / (stem + ".s")
    asm_o = OUT / (stem + ".o")
    asm_e = OUT / (stem + ".asmexe")
    for p in (asm_s, asm_o, asm_e):
        if p.exists():
            p.unlink()

    text = path.read_text(encoding="utf-8", errors="replace")
    feats = features(text)

    t0 = time.perf_counter()
    r = run([EMIT_BIN, str(path), str(asm_s)])
    if r.returncode != 0:
        ms = (time.perf_counter() - t0) * 1000.0
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        verdict, name = classify_emit(err, feats)
        return dict(tag=tag, rel=rel, verdict=verdict, ms=ms, stage="emit",
                    detail="emitter %s" % name, feats=feats)

    r = run([AS_BIN, "--64", "-o", str(asm_o), str(asm_s)])
    if r.returncode != 0:
        ms = (time.perf_counter() - t0) * 1000.0
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        return dict(tag=tag, rel=rel, verdict="GAP_ASM", ms=ms, stage="as",
                    detail=as_detail(err), feats=feats)

    r = run([LD_BIN, "-static", "-o", str(asm_e), str(asm_o)])
    ms = (time.perf_counter() - t0) * 1000.0
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        undef = UNDEF_RE.findall(err)
        if undef:
            # de-duplicate, keep order, cap for the table
            seen = []
            for s in undef:
                if s not in seen:
                    seen.append(s)
            others = [s for s in seen if s != "main"]
            kind = "entry-only" if not others else ("mixed" if "main" in seen else "host-symbol")
            return dict(tag=tag, rel=rel, verdict="HOST", ms=ms, stage="ld",
                        detail="undefined: " + ",".join(seen[:6]) + ("..." if len(seen) > 6 else ""),
                        host_kind=kind, feats=feats)
        return dict(tag=tag, rel=rel, verdict="GAP_LD", ms=ms, stage="ld",
                    detail=err.splitlines()[0][:140] if err else "ld failed",
                    feats=feats)

    run_rc = None
    try:
        a = subprocess.run([str(asm_e)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=1.5)
        run_rc = a.returncode
    except subprocess.TimeoutExpired:
        run_rc = "timeout"
    except OSError as e:
        run_rc = "exec-error:%s" % e
    return dict(tag=tag, rel=rel, verdict="PASS", ms=ms, stage="link-ok",
                detail="run_rc=%s" % run_rc, feats=feats)


VERDICT_ORDER = ["PASS", "HOST", "GAP", "GAP_ASM", "GAP_LD",
                 "BLOCK_E1", "BLOCK_E2", "BLOCK_E3", "BLOCK_E5", "BLOCK_E6"]


def esc(s):
    return s.replace("|", "\\|").replace("\n", " ")


def write_result(rows):
    counts = collections.Counter(r["verdict"] for r in rows)
    per_set = collections.defaultdict(collections.Counter)
    for r in rows:
        per_set[r["tag"]][r["verdict"]] += 1
    lines = [
        "# RESULT T5 — 真实语料全扫（asm 路独立验收，不测 LLVM）",
        "",
        "口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，",
        "单文件全流程单次墙钟计时（串行执行，避免并发污染计时）；",
        "PASS = 编译链路三段全通；HOST = ld undefined reference（宿主符号 / 库模块缺 `main` 入口）；",
        "GAP/GAP_ASM/GAP_LD = 发射器缺口；BLOCK_E* = GAPS_T4 E 节硬阻塞。",
        "链接成功后另以 2s timeout 试运行，仅记录 run_rc，不参与 PASS 判定（真实语料无预期输出）。",
        "",
        "## 分类计数",
        "",
        "| 集合 | 总数 | " + " | ".join(VERDICT_ORDER) + " |",
        "| --- | ---: | " + " | ".join("---:" for _ in VERDICT_ORDER) + " |",
    ]
    for tag, _ in SETS:
        c = per_set[tag]
        if not c:
            continue
        lines.append("| %s | %d | %s |" % (
            tag, sum(c.values()), " | ".join(str(c[v]) for v in VERDICT_ORDER)))
    c = counts
    lines.append("| **合计** | **%d** | %s |" % (
        len(rows), " | ".join("**%d**" % c[v] for v in VERDICT_ORDER)))
    hk = collections.Counter(r.get("host_kind", "-") for r in rows if r["verdict"] == "HOST")
    lines += ["", "HOST 细分（ld undefined reference）：`entry-only` = 库模块仅缺 `main` 入口；",
              "`host-symbol` = 仅宿主/运行时符号；`mixed` = 两者兼有。",
              "",
              "| HOST 子类 | 数量 |",
              "| --- | ---: |"]
    for k in ("entry-only", "host-symbol", "mixed"):
        lines.append("| %s | %d |" % (k, hk[k]))
    lines += ["", "## 逐行结果", ""]

    for tag, _ in SETS:
        group = [r for r in rows if r["tag"] == tag]
        if not group:
            continue
        lines += ["### %s（%d）" % (tag, len(group)), "",
                  "| 文件 | 分类 | asm 编译 (ms) | 失败阶段 | 证据 | 特征 |",
                  "| --- | --- | ---: | --- | --- | --- |"]
        for r in group:
            lines.append("| %s | %s | %.3f | %s | %s | %s |" % (
                esc(r["rel"]), r["verdict"], r["ms"], r["stage"],
                esc(r["detail"]), ",".join(r["feats"]) or "-"))
        lines.append("")
    (EXP / "RESULT_T5.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (OUT / "scan_t5.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1), encoding="utf-8")
    return counts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--set", nargs="*", default=None, choices=[t for t, _ in SETS])
    ap.add_argument("--sample", type=int, default=0, help="scan only the first N files per set")
    ap.add_argument("--limit", type=int, default=0, help="scan only the first N files overall")
    ap.add_argument("--files", nargs="*", default=None,
                    help="scan exactly these .sa paths (repo-relative or absolute)")
    ap.add_argument("--no-write", action="store_true",
                    help="verify only: do not overwrite RESULT_T5.md / scan_t5.json")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)

    if args.files:
        files = []
        for spec in args.files:
            p = pathlib.Path(spec)
            if not p.is_absolute():
                p = ROOT / p
            rel = p.relative_to(ROOT).as_posix()
            if rel.startswith("demos/rosetta/"):
                tag = "rosetta"
            elif rel.startswith("tests/"):
                tag = "tests"
            elif rel.startswith("sa_std/"):
                tag = "sa_std"
            else:
                tag = "experiments"
            files.append((tag, rel, p))
    else:
        files = collect(args.set)
    if args.sample:
        picked = []
        for tag, _ in SETS:
            picked += [f for f in files if f[0] == tag][:args.sample]
        files = picked
    if args.limit:
        files = files[:args.limit]
    print("scanning %d files (serial; ASM_EMIT_BIN=%s)" % (len(files), EMIT_BIN))

    rows = []
    t0 = time.perf_counter()
    for i, (tag, rel, path) in enumerate(files, 1):
        r = scan_one(tag, rel, path)
        rows.append(r)
        print("%4d/%d %-9s %-11s %8.3f ms  %s  %s" % (
            i, len(files), tag, r["verdict"], r["ms"], r["rel"], r["detail"][:90]))
        if i % 200 == 0:
            print("--- %d done, %.1fs elapsed ---" % (i, time.perf_counter() - t0), flush=True)
    if args.no_write:
        counts = collections.Counter(r["verdict"] for r in rows)
    else:
        counts = write_result(rows)
    print("\n=== counts ===")
    for v in VERDICT_ORDER:
        print("%-10s %d" % (v, counts[v]))
    if args.no_write:
        print("verify-only: RESULT_T5.md / scan_t5.json untouched")
    else:
        print("wrote", EXP / "RESULT_T5.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
