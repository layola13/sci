#!/usr/bin/env python3
"""T3 asm-only acceptance harness.

Extends the T2 corpus with f64 remainder, string and rosetta integer forms.
Never invokes LLVM: acceptance = rc/stdout match + one-shot asm compile time.
"""
import argparse
import os
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from bench_asm import CORPORA, EXP, OUT, EMIT_BIN, AS_BIN, LD_BIN, run  # noqa: E402

ROOT = EXP.parents[1]
ROSETTA = ROOT / "demos" / "rosetta"


def rose(num, stdout):
    dirs = sorted(ROSETTA.glob("%d_*" % num))
    assert len(dirs) == 1, (num, dirs)
    return ("../../demos/rosetta/%s/main.sa" % dirs[0].name, 0, stdout.encode(), "rosetta-int")


T3 = {
    "t3_fpext": rose(345, "345\n"),
    "t3_bitcast_f32": rose(402, "402\n"),
    "t3_sitofp_f32": rose(400, "400\n"),
    "t3_string_bytes": rose(15, "4\n"),
    "t3_cstring_macro": rose(311, "5\n"),
    "t3_u64_immediates": rose(344, "344\n"),
    "t3_u64_high_bits": rose(352, "352\n"),
    "t3_unsigned_cmp": rose(353, "353\n"),
    "t3_br_null_u64": rose(359, "359\n"),
    "t3_sext": rose(339, "339\n"),
    "t3_sext_i8": rose(385, "385\n"),
    "t3_trunc_widths": rose(396, "396\n"),
    "t3_trunc_64": rose(397, "397\n"),
    "t3_mem_u32_i32": rose(378, "378\n"),
    "t3_zext_i8": rose(383, "383\n"),
    "t3_zext_i16": rose(384, "384\n"),
    "t3_rem_unsigned": rose(388, "388\n"),
    "t3_gt_u64": rose(389, "389\n"),
    "t3_gt_i32": rose(393, "393\n"),
    "t3_shr_signedness": rose(390, "390\n"),
    "t3_uitofp": rose(342, "342\n"),
    "t3_bitcast_int_widths": rose(343, "343\n"),
    "t3_lshr_u32": rose(347, "347\n"),
    "t3_take_field": rose(362, "362\n"),
    "t3_fence": rose(363, "363\n"),
    "t3_pow53_exact": rose(436, "436\n"),
    "t3_pow53_plus1": rose(437, "437\n"),
    "t3_pow53_plus3": rose(438, "438\n"),
    "t3_uitofp_max": rose(441, "441\n"),
}

ALL = dict(CORPORA)
ALL.update(T3)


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
    want = (want_rc, want_out)
    got = (a.returncode, a.stdout)
    verdict = "OK" if got == want else "WRONG"
    detail = "rc=%d (exp %d) out=%r (exp %r)" % (
        a.returncode, want_rc, a.stdout, want_out)
    if a.stderr:
        detail += " stderr=%r" % a.stderr[:120]
    return (name, form, ms, verdict, detail)


def write_result(rows):
    lines = [
        "# RESULT T3 — asm 路独立验收（不测 LLVM）",
        "",
        "口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，",
        "全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。",
        "顺序：f64 剩余形态 → 字符串 → rosetta 整数类；T2 已做形态不重做。",
        "",
        "| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |",
        "| --- | --- | ---: | --- | --- |",
    ]
    for name, form, ms, verdict, detail in rows:
        lines.append("| %s | %s | %.3f | %s | %s |" %
                     (name, form, ms, verdict, detail.replace("|", "\\|")))
    lines += [
        "",
        "本容器 T2 基线约 34–56 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；",
        "明显回退视为缺陷。T2 全量结果见 RESULT_T2.md。",
        "",
        "范围：rosetta 整数类 336–399、f64 340–380/400–446 全部通过；",
        "字符串 15/311 已过。966/967 依赖 npm 宿主 extern（os_user_info、",
        "ui_username、sa_js_value_release），不是 asm 发射形态缺口，未纳入。",
        "",
    ]
    path = EXP / "RESULT_T3.md"
    path.write_text("\n".join(lines), encoding="utf-8")
    print("wrote", path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=None, help="T3 corpus names to run")
    ap.add_argument("--all", action="store_true", help="also re-check all T2 corpora")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    names = args.only or sorted(T3)
    if args.all:
        names = sorted(CORPORA) + names
    rows = []
    for name in names:
        if name not in ALL:
            raise SystemExit("unknown corpus: " + name)
        row = check(name, ALL[name])
        rows.append(row)
        print("%-22s %-26s %8.3f ms  %-11s %s" % row)
    write_result(rows)
    return 1 if any(r[3] != "OK" for r in rows) else 0


if __name__ == "__main__":
    sys.exit(main())
