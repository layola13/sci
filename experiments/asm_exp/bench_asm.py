#!/usr/bin/env python3
"""Asm-only acceptance harness for the T2 corpus.

Deliberately does NOT invoke the LLVM path: acceptance is (asm output matches
its expected rc/stdout) + (one-shot wall-clock asm compile time).
Build the emitter first with:
  /tools/zig/zig build-exe asm_emit_cli.zig -O ReleaseFast -femit-bin=/tmp/asm_emit_wb
Then: python3 experiments/asm_exp/bench_asm.py [--only NAME ...]
"""
import argparse
import os
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXP = ROOT / "experiments" / "asm_exp"
OUT = EXP / "out_asm"

EMIT_BIN = os.environ.get("ASM_EMIT_BIN", "/tmp/asm_emit_wb")
AS_BIN = os.environ.get("AS_BIN", "as")
LD_BIN = os.environ.get("LD_BIN", "ld")

# name -> (source relative to EXP, expected rc, expected stdout bytes, form label)
CORPORA = {
    "p1_arith":      ("programs/p1_arith.sa", 32, b"", "baseline"),
    "p2_if":         ("programs/p2_if.sa", 11, b"", "baseline"),
    "p3_while":      ("programs/p3_while.sa", 15, b"", "baseline"),
    "p4_call":       ("programs/p4_call.sa", 42, b"", "baseline"),
    "p5_print":      ("programs/p5_print.sa", 42, b"OK=42\n", "baseline"),
    "q1_arith":      ("programs/q1_arith.sa", 32, b"32\n", "baseline"),
    "q2_while_sum":  ("programs/q2_while_sum.sa", 186, b"5050\n", "baseline"),
    "q3_call_if":    ("programs/q3_call_if.sa", 11, b"42\n", "baseline"),
    "std_test":      ("std_test.sa", 3, b"3\n", "std_test"),
    "t2_recursion":  ("programs/t2_recursion.sa", 120, b"120\n", "recursion"),
    "t2_nested_loop": ("programs/t2_nested_loop.sa", 60, b"60\n", "nested-loop"),
    "t2_multi_func": ("programs/t2_multi_func.sa", 17, b"17\n", "multi-function"),
    "t2_stack_array": ("programs/t2_stack_array.sa", 26, b"26\n", "stack-array"),
    "t2_int_ops": ("programs/t2_int_ops.sa", 27,
                   b"23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n",
                   "integer-ops"),
    "t2_width_types": ("programs/t2_width_types.sa", 7,
                       b"-1,4294967295,-1,255,-2,65535,-7,4294967296,\n",
                       "i32-i64-unsigned"),
    "t2_panic": ("programs/t2_panic.sa", 77, b"P", "panic"),
    "t2_br_null": ("programs/t2_br_null.sa", 0, b"BN\n", "br_null"),
    "t2_pointer_casts": ("programs/t2_pointer_casts.sa", 14,
                         b"8,5,0,-1,4294967295,1,1,\n", "pointer-casts"),
    "t2_call_indirect": ("programs/t2_call_indirect.sa", 83, b"42,41,\n", "call-indirect"),
    "t2_atomics": ("programs/t2_atomics.sa", 99,
                   b"10,10,15,12,8,9,10,7,1,99,0,99,\n", "atomics"),
    "t2_fallible": ("programs/t2_fallible.sa", 7, b"7\n", "fallible-?"),
    "t2_float": ("programs/t2_float.sa", 9, b"5,1,1,1,1,3,6,\n", "f64-ops"),
    "t2_shifts": ("programs/t2_shifts.sa", 36, b"25,-4,15,\n", "right-shifts"),
    "t2_float_edges": ("programs/t2_float_edges.sa", 0,
                       b"16777216,16777217,1,1,1,\n", "float-edges"),
    "t2_atomic_minmax": ("programs/t2_atomic_minmax.sa", 9, b"10,3,7,2,9,\n", "atomic-minmax"),
}


def run(argv):
    return subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=None)
    ap.add_argument("--mark", default="", help="form label for the result file")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)

    names = args.only or sorted(CORPORA)
    rows = []
    for name in names:
        rel, want_rc, want_out, form = CORPORA[name]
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
            verdict, detail = "BUILD_ERROR", err
        else:
            a = run([str(asm_exe)])
            got = (a.returncode, a.stdout)
            want = (want_rc, want_out)
            ok = got == want
            verdict = "OK" if ok else "WRONG"
            detail = "rc=%d (exp %d) out=%r (exp %r)" % (
                a.returncode, want_rc, a.stdout, want_out)
            if a.stderr:
                detail += " stderr=%r" % a.stderr[:160]
        label = args.mark or form
        rows.append((name, label, ms, verdict, detail))
        print("%-22s %-26s %8.3f ms  %-11s %s" % (name, label, ms, verdict, detail))

    lines = [
        "# RESULT T2 — asm 路独立验收（不测 LLVM）",
        "",
        "口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，",
        "全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。",
        "",
        "| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |",
        "| --- | --- | ---: | --- | --- |",
    ]
    for name, label, ms, verdict, detail in rows:
        lines.append("| %s | %s | %.3f | %s | %s |" %
                     (name, label, ms, verdict, detail.replace("|", "\\|")))
    lines += [
        "",
        "本容器耗时基线（2026-12-01，本轮首测）：p1–p5 40.400–57.929 ms，",
        "q1–q3 42.731–50.053 ms，std_test 44.841 ms；分解测量 emit 4–7 ms、",
        "as/ld 各约 19 ms（前任记录的 7–21 ms 来自另一容器，见 RESULT*.md）。",
        "以本轮基线作相对比较；明显回退视为缺陷。",
        "",
    ]
    (EXP / "RESULT_T2.md").write_text("\n".join(lines), encoding="utf-8")
    print("\nwrote", EXP / "RESULT_T2.md")
    return 1 if any(r[3] != "OK" for r in rows) else 0


if __name__ == "__main__":
    sys.exit(main())
