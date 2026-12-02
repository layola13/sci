#!/usr/bin/env python3
"""Item 4 acceptance: 20 rosetta programs through the productized `sa build-asm`.

asm-only: the CLI emits .s, then `as --64` + `ld -static` link with the item-3
runtime/archive shape. Golden is the validated standalone emitter
(`/tmp/asm_emit_t5`) used by T2-T5. Acceptance per program:
  emitted .s byte-identical to golden, and executable rc/stdout identical.

Run: python3 experiments/asm_exp/bench_build_asm.py
"""
import collections
import glob
import json
import os
import pathlib
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import link_model as lm  # noqa: E402

ROOT = HERE.parents[1]
OUT = lm.OUT / "bench_build_asm"
OUT.mkdir(parents=True, exist_ok=True)
N = 20


def sa_binary():
    env = os.environ.get("SA_BIN")
    if env:
        return pathlib.Path(env)
    hits = glob.glob(str(ROOT / ".zig-cache" / "o" / "*" / "sa"))
    hits = [p for p in hits if os.access(p, os.X_OK)]
    if not hits:
        raise SystemExit("no sa CLI binary; run: zig build sa-cli-compile")
    return pathlib.Path(max(hits, key=os.path.getmtime))


def run(argv, **kw):
    return subprocess.run([str(a) for a in argv], stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, **kw)


def select():
    rows = json.loads((lm.OUT / "scan_link.json").read_text())
    good = [r for r in rows if r["tag"] == "rosetta" and r["verdict"] == "PASS_LINK"
            and r.get("run_rc") == 0 and "\n" not in r["rel"]]
    return good[:N]


def one(sa, entry, idx):
    rel = entry["rel"]
    src = ROOT / rel
    stem = "p%02d_%s" % (idx, pathlib.Path(rel).parent.name)
    cli_s = OUT / (stem + ".s")
    gold_s = OUT / (stem + "_gold.s")
    cli_o = OUT / (stem + ".o")
    gold_o = OUT / (stem + "_gold.o")
    cli_exe = OUT / (stem + ".exe")
    gold_exe = OUT / (stem + "_gold.exe")
    t0 = time.perf_counter()
    r = run([sa, "build-asm", str(src), "-o", str(cli_s)])
    emit_ms = (time.perf_counter() - t0) * 1000.0
    if r.returncode != 0:
        return dict(rel=rel, emit_ms=emit_ms, verdict="CLI_FAIL",
                    detail=(r.stderr or r.stdout).decode(errors="replace").strip()[:100])
    t1 = time.perf_counter()
    g = run([lm.EMIT_BIN, str(src), str(gold_s)])
    gold_ms = (time.perf_counter() - t1) * 1000.0
    if g.returncode != 0:
        return dict(rel=rel, emit_ms=emit_ms, gold_ms=gold_ms, verdict="GOLD_FAIL",
                    detail=(g.stderr or g.stdout).decode(errors="replace").strip()[:100])
    identical = cli_s.read_bytes() == gold_s.read_bytes()
    for s, o in ((cli_s, cli_o), (gold_s, gold_o)):
        a = run([lm.AS_BIN, "--64", "-o", str(o), str(s)])
        if a.returncode != 0:
            return dict(rel=rel, emit_ms=emit_ms, gold_ms=gold_ms, verdict="AS_FAIL", detail=a.stderr.decode()[:100])
    objs = [lm.OUT / "entry_stub.o", lm.OUT / "sa_std_runtime.o"]
    for exe, obj in ((cli_exe, cli_o), (gold_exe, gold_o)):
        l = lm.do_link(exe, objs + [obj])
        if l.returncode != 0:
            return dict(rel=rel, emit_ms=emit_ms, gold_ms=gold_ms, verdict="LD_FAIL", detail=l.stderr.decode()[:100])
    a = subprocess.run([str(cli_exe)], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=3)
    b = subprocess.run([str(gold_exe)], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=3)
    ok = identical and (a.returncode, a.stdout) == (b.returncode, b.stdout)
    return dict(rel=rel, emit_ms=emit_ms, gold_ms=gold_ms, verdict="OK" if ok else "MISMATCH",
                identical=identical, rc=a.returncode,
                stdout=a.stdout.decode(errors="replace").strip()[:60])


def main():
    sa = sa_binary()
    entries = select()
    print("SA_BIN=%s, %d programs" % (sa, len(entries)))
    rows = [one(sa, e, i) for i, e in enumerate(entries, 1)]
    c = collections.Counter(r["verdict"] for r in rows)
    lines = [
        "# RESULT 项 4 — `sa build-asm` 20 个 rosetta 端到端", "",
        "口径：产品化 CLI `sa build-asm` 发 .s → `as --64` → `ld -static`"
        "（项 3 链接形态），与 T2–T5 已验收的独立发射器输出逐字节比对，"
        "再比对可执行文件 rc/stdout。不测 LLVM。", "",
        "SA_BIN=%s；golden=%s。" % (sa, lm.EMIT_BIN), "",
        "| 语料 | 判定 | CLI emit (ms) | 独立发射器 (ms) | .s 字节一致 | rc | stdout |",
        "| --- | --- | ---: | ---: | --- | ---: | --- |",
    ]
    for r in rows:
        lines.append("| %s | %s | %.3f | %.3f | %s | %s | %s |" % (
            r["rel"], r["verdict"], r["emit_ms"], r.get("gold_ms", 0),
            r.get("identical", "-"), r.get("rc", "-"),
            r.get("stdout", r.get("detail", "")).replace("|", "/")))
    times = [r["emit_ms"] for r in rows if r["verdict"] == "OK"]
    gtimes = [r.get("gold_ms", 0) for r in rows if r["verdict"] == "OK"]
    lines += ["", "**计数**：%s" % dict(c), "",
              "**CLI emit 墙钟**：min %.3f / avg %.3f / max %.3f ms（%d 个）" % (
                  min(times) if times else 0,
                  sum(times) / len(times) if times else 0,
                  max(times) if times else 0, len(times)), "",
              "**独立发射器基线**：avg %.3f ms；CLI/基线 ≈ %.2f×" % (
                  sum(gtimes) / len(gtimes) if gtimes else 0,
                  (sum(times) / sum(gtimes)) if gtimes and sum(gtimes) else 0), ""]
    (HERE / "RESULT_BUILD_ASM_20.md").write_text("\n".join(lines))
    print("counts:", dict(c))
    print("emit ms: min %.3f avg %.3f max %.3f" % (
        min(times) if times else 0, sum(times) / len(times) if times else 0,
        max(times) if times else 0))


if __name__ == "__main__":
    main()
