#!/usr/bin/env python3
"""T5 fix-corpus acceptance — asm route only (never LLVM).

Each construct fixed during the real-corpus sweep gets a minimal corpus with
an explicit expected rc/stdout. This is separate from scan_t5.py (which
classifies the 2254 upstream files by compile-chain stage) so an emitted
program's semantics are still checked byte-for-byte.
"""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from bench_t4 import ALL, check, row_line, write_result as _unused  # noqa: E402,F401
from bench_asm import EXP  # noqa: E402

# name -> (source relative to EXP, expected rc, expected stdout bytes, form)
T5_FIXES = {
    "t5_many_args": ("programs/t5_many_args.sa", 0, b"28\n36\n", "sysv-7plus-args"),
    "t5_dyn_stack": ("programs/t5_dyn_stack.sa", 0, b"11\n22\n33\n", "e3-dynamic-stack"),
}

ALL_T5 = dict(ALL)
ALL_T5.update(T5_FIXES)


def main():
    rows = []
    for name in sorted(T5_FIXES):
        row = check(name, T5_FIXES[name])
        rows.append(row)
        print("%-22s %-20s %8.3f ms  %-11s %s" % row)
    path = EXP / "RESULT_T5_FIXES.md"
    lines = [
        "# RESULT T5 — 修复构造的最小语料验收（asm 路，不测 LLVM）",
        "",
        "口径：`asm_emit` → `as --64` → `ld -static` 单次墙钟计时；",
        "输出对预期 = 退出码 + stdout 字节逐项相等。",
        "",
        "| 语料 | 构造 | asm 编译 (ms) | 输出对预期 | 证据 |",
        "| --- | --- | ---: | --- | --- |",
    ] + [row_line(r) for r in rows] + [""]
    path.write_text("\n".join(lines), encoding="utf-8")
    print("wrote", path)
    return 1 if any(r[3] != "OK" for r in rows) else 0


if __name__ == "__main__":
    sys.exit(main())
