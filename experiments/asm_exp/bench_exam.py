#!/usr/bin/env python3
"""Exam bench: nail-down Q1/Q2/Q3 plus bonus programs, asm vs LLVM one-shot.

Each program is compiled exactly once per path; wall time covers the whole
path (emitter + GNU as + ld for asm, `sa build-exe` for LLVM). Outputs are
compared byte-for-byte on stdout plus the process exit code.
"""
import os
import pathlib
import subprocess
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXP = ROOT / "experiments" / "asm_exp"
PROGS = EXP / "programs"
OUT = EXP / "out"

SA_BIN = os.environ.get("SA_BIN", "/tmp/opencode/tool/sa018/sa")
EMIT_BIN = os.environ.get("ASM_EMIT_BIN", "/tmp/opencode/tool/bin/asm_emit")
AS_BIN = os.environ.get("AS_BIN", "as")
LD_BIN = os.environ.get("LD_BIN", "ld")
SA_STD = os.environ.get("SA_STD_DIR", str(ROOT / "sa_std"))
TOOLS = "/tmp/opencode/tool"


def run(argv, env):
    return subprocess.run(argv, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    env["SA_STD_DIR"] = SA_STD
    env["PATH"] = TOOLS + "/icu-shim:" + TOOLS + "/zig-x86_64-linux-0.17.0:" + TOOLS + "/bin:" + env.get("PATH", "")

    names = [p.stem for p in sorted(PROGS.glob("q*.sa"))] + [p.stem for p in sorted(PROGS.glob("p*.sa"))]
    rows = []
    for name in names:
        src = PROGS / (name + ".sa")
        asm_s = OUT / (name + ".s")
        asm_o = OUT / (name + ".o")
        asm_exe = OUT / (name + ".asmexe")
        llvm_exe = OUT / (name + ".llvmexe")

        t0 = time.perf_counter()
        steps = [
            [EMIT_BIN, str(src), str(asm_s)],
            [AS_BIN, "--64", "-o", str(asm_o), str(asm_s)],
            [LD_BIN, "-static", "-o", str(asm_exe), str(asm_o)],
        ]
        asm_err = ""
        for argv in steps:
            r = run(argv, env)
            if r.returncode != 0:
                asm_err = r.stderr.decode(errors="replace").strip()
                break
        asm_ms = (time.perf_counter() - t0) * 1000.0 if not asm_err else float("nan")

        t0 = time.perf_counter()
        r = run([SA_BIN, "build-exe", str(src), "-o", str(llvm_exe), "--no-incremental"], env)
        llvm_ms = (time.perf_counter() - t0) * 1000.0
        llvm_err = r.stderr.decode(errors="replace").strip() if r.returncode != 0 else ""

        if asm_err or llvm_err:
            rows.append((name, asm_ms, llvm_ms, "BUILD_ERROR", (asm_err + llvm_err)[-300:]))
            continue

        a = run([str(asm_exe)], env)
        b = run([str(llvm_exe)], env)
        ok = (a.returncode == b.returncode) and (a.stdout == b.stdout)
        detail = "rc=%d/%d out=%r/%r" % (a.returncode, b.returncode, a.stdout, b.stdout)
        rows.append((name, asm_ms, llvm_ms, "MATCH" if ok else "MISMATCH", detail))

    lines = [
        "# RESULT — SA 直出 x86-64 汇编实验：钉死考题前三题（asm-exp 分支）",
        "",
        "## 两路编译耗时（每程序每路仅测一次，墙钟毫秒）",
        "",
        "| 程序 | asm 路 (ms) | LLVM 路 (ms) | 加速比 | 对拍 | 证据 |",
        "| --- | ---: | ---: | ---: | --- | --- |",
    ]
    for name, a, b, verdict, detail in rows:
        speed = "%.2fx" % (b / a) if a == a and b > 0 and a > 0 else "n/a"
        lines.append("| %s | %.3f | %.3f | %s | %s | %s |" % (name, a, b, speed, verdict, detail))
    lines += [
        "",
        "## 口径",
        "",
        "- 考题：q1 = 整数运算 + 打印结果 + 退出码；q2 = while 求和 1..100 + 打印；q3 = 函数调用 + if 分支。p1–p5 为加分。",
        "- asm 路：`asm_emit` (Zig) → `.s` → GNU `as --64` → `ld -static`（`_start` syscall 桩，无 libc）。",
        "- LLVM 路：`sa 0.1.8 build-exe <src> --no-incremental`（LLVM-C → bitcode → `zig cc` 链接 sa_std）。",
        "- 两项耗时均只采集一次，不做重复取最小；对拍同时比 stdout 字节与退出码。",
        "- 本容器 libsa_std.a 依赖 ICU，LLVM 链接经 `icu-shim/zig` 追加 `-licuuc -licui18n -licudata`（不改编译器本体）。",
        "",
        "## 整数打印",
        "",
        "- 同一份 SA 源在 LLVM 路调用 `sa_fmt_i64` 真运行时；asm 路把 `sa_print_i64` lower 成内联 syscall 例程 `__sa_print_i64`（十进制转换 + `sys_write`）。",
        "- 两路 stdout 同为十进制数字 + 换行；数值同时由 `main` 返回值承载为退出码。",
        "",
        "## 覆盖子集",
        "",
        "- 顶层：`@name(args) -> type:` / `@main() -> i32:`、`@const NAME = utf8:\"...\"`；`@import` 跳过。",
        "- 运算：`add sub mul and or xor sdiv udiv srem urem shl neg not` 与全套比较；`br cond -> L1, L2`、`jmp L`、label、`return`。",
        "- 调用：System V 前 6 个整数参数寄存器；存储：`stack_alloc` / `store slot+off` / `load slot+off`。",
        "- 输出：`sa_print_bytes` → sys_write；`sa_print_i64` → 内联 itoa + sys_write。",
        "- 未覆盖：phi、fallible、vtable/宏、浮点/SIMD、原子、间接调用、stdlib 展开、DWARF；无 Referee 验证（unsafe fast path）。",
        "",
        "## 离毫秒级差什么",
        "",
        "1. 三次进程 exec（emitter → as → ld）占大头；单进程直接写 ELF 或常驻 daemon 可省 3–5 ms。",
        "2. 四次落盘；内存 buffer + memfd/execveat 可再省 1–2 ms。",
        "3. ReleaseFast 冷启动/页错误；缩小二进制、预热可再省约 1 ms。",
        "4. 逐行文本扫描 + arena 分配；预 tokenize 或直接吃 `.sab` 可压到亚毫秒。",
        "5. 无 verifier/stdlib 展开；真实 SA 程序要毫秒级需补 phi/宏/stdlib 与借用检查，或明确声明 unsafe 直出。",
        "",
        "诚实结论：直出 asm 的编译延迟可做到个位数毫秒，不是完整 SA 工具链的毫秒级。",
        "",
    ]
    (EXP / "RESULT_EXAM.md").write_text("\n".join(lines))

    print("\n".join(lines))
    bad = [r for r in rows if r[3] != "MATCH"]
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
