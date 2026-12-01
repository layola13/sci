#!/usr/bin/env python3
"""T4 asm-only acceptance harness — remaining SA constructs from GAPS_T4.md.

Never invokes LLVM: acceptance = rc/stdout match + one-shot asm compile time.
RESULT_T4.md is cumulative: one row per construct, merged across commits.
"""
import argparse
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from bench_asm import CORPORA, EXP, OUT, EMIT_BIN, AS_BIN, LD_BIN, run  # noqa: E402
from bench_t3 import T3  # noqa: E402

T4 = {
    "t4_assign": ("programs/t4_assign.sa", 0, b"42,42,42,-7,-1,3,\n", "assign"),
    "t4_borrow": ("programs/t4_borrow.sa", 0, b"42,7,42,\n", "borrow"),
    "t4_rawcast": ("programs/t4_rawcast.sa", 0, b"37,\n", "raw-cast"),
    "t4_panic_msg": ("programs/t4_panic_msg.sa", 73, b"T4PANIC\n", "panic-msg"),
    "t4_early_return": ("programs/t4_early_return.sa", 0, b"9,6,\n", "early-return"),
    "t4_transfer": ("programs/t4_transfer.sa", 0, b"11,\n", "transfer"),
    "t4_native": ("programs/t4_native.sa", 0, b"1,42,\n", "native-asm"),
    "t4_variadic": ("programs/t4_variadic.sa", 0, b"0,0,\n", "va-start/arg/end"),
    "t4_def": ("programs/t4_def.sa", 0, b"7,35,10,\n", "#def"),
    "t4_loc": ("programs/t4_loc.sa", 0, b"5,\n", "#loc"),
    "t4_decl_heads": ("programs/t4_decl_heads.sa", 0, b"7,9,\n", "decl-heads"),
    "t4_const": ("programs/t4_const.sa", 0, b"6,0,42,\n", "const-literals"),
    "t4_cap_prefix": ("programs/t4_cap_prefix.sa", 0, b"5,5,5,5,\n", "cap-prefix"),
    "t4_widths": ("programs/t4_widths.sa", 0, b"0,777,286331153,1,\n", "prim-widths"),
    "t4_stack_size": ("programs/t4_stack_size.sa", 0, b"33,999,7,\n", "stack-alloc-size"),
    "t4_const_value": ("programs/t4_const_value.sa", 0, b"10,3,\n", "const-symbol"),
    "t4_stmt_forms": ("programs/t4_stmt_forms.sa", 0, b"4,\n", "stmt-forms"),
}

ALL = dict(CORPORA)
ALL.update(T3)
ALL.update(T4)

RESULT = EXP / "RESULT_T4.md"
HEADER = [
    "# RESULT T4 — asm 路独立验收（不测 LLVM）",
    "",
    "口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，",
    "全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。",
    "清单与 sci 语法面出处见 GAPS_T4.md；一个构造一笔提交、一条语料一行。",
    "",
    "| 语料 | 构造 | asm 编译 (ms) | 输出对预期 | 证据 |",
    "| --- | --- | ---: | --- | --- |",
]
FOOTER = [
    "",
    "本容器 T2/T3 基线约 34–100 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；",
    "明显回退视为缺陷。T2 见 RESULT_T2.md，T3 见 RESULT_T3.md。",
    "",
]


def check(name, entry):
    rel, want_rc, want_out, form = entry
    src = EXP / rel
    asm_s = OUT / (name + ".s")
    asm_o = OUT / (name + ".o")
    asm_exe = OUT / (name + ".asmexe")
    t0 = time.perf_counter()
    err = ""
    for argv in ([EMIT_BIN, str(src), str(asm_s)],
                 [AS_BIN, "--64", "-o", str(asm_o), str(asm_s)],
                 [LD_BIN, "-static", "-o", str(asm_exe), str(asm_o)]):
        r = run(argv)
        if r.returncode != 0:
            err = (r.stderr or r.stdout).decode(errors="replace").strip()
            break
    ms = (time.perf_counter() - t0) * 1000.0
    if err:
        return (name, form, ms, "BUILD_ERROR", err.splitlines()[0][:160])
    a = run([str(asm_exe)])
    verdict = "OK" if (a.returncode, a.stdout) == (want_rc, want_out) else "WRONG"
    detail = "rc=%d (exp %d) out=%r (exp %r)" % (
        a.returncode, want_rc, a.stdout, want_out)
    return (name, form, ms, verdict, detail)


def row_line(row):
    name, form, ms, verdict, detail = row
    return "| %s | %s | %.3f | %s | %s |" % (
        name, form, ms, verdict, detail.replace("|", "\\|"))


def write_result(rows):
    # Cumulative: keep previously recorded T4 rows, overwrite only the ones rerun.
    merged = {}
    if RESULT.exists():
        for line in RESULT.read_text(encoding="utf-8").splitlines():
            if line.startswith("| t4_"):
                cells = [c.strip() for c in line.strip().strip("|").split("|")]
                if len(cells) >= 2:
                    merged[cells[0]] = line
    for row in rows:
        if not row[0].startswith("t4_"):
            continue  # T2/T3 regressions are checked but not recorded here
        merged[row[0]] = row_line(row)
    lines = HEADER + [merged[k] for k in sorted(merged)] + FOOTER
    RESULT.write_text("\n".join(lines), encoding="utf-8")
    print("wrote", RESULT, "(%d t4 rows)" % len(merged))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=None, help="T4 corpus names to run")
    ap.add_argument("--all", action="store_true", help="re-check every T2/T3/T4 corpus")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    if args.all:
        names = sorted(ALL)
    else:
        names = args.only or sorted(T4)
    rows = []
    for name in names:
        if name not in ALL:
            raise SystemExit("unknown corpus: " + name)
        row = check(name, ALL[name])
        rows.append(row)
        print("%-24s %-20s %8.3f ms  %-11s %s" % row)
    write_result(rows)
    return 1 if any(r[3] != "OK" for r in rows) else 0


if __name__ == "__main__":
    sys.exit(main())
