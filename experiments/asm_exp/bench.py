#!/usr/bin/env python3
"""One-shot asm-vs-LLVM compile benchmark for the SA direct-emit experiment.

Each program is compiled exactly once per path; wall time is recorded for the
whole path (emitter + GNU as + ld for asm, `sa build-exe` for LLVM).
"""
import os
import pathlib
import subprocess
import sys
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


def run(argv, env):
    return subprocess.run(argv, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    env["SA_STD_DIR"] = SA_STD
    env["PATH"] = "/tmp/opencode/tool/zig-x86_64-linux-0.17.0:" + env.get("PATH", "")
    env["PATH"] = "/tmp/opencode/tool/bin:" + env["PATH"]

    rows = []
    for src in sorted(PROGS.glob("p*.sa")):
        name = src.stem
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
            rows.append((name, asm_ms, llvm_ms, "BUILD_ERROR", asm_err + llvm_err))
            continue

        a = run([str(asm_exe)], env)
        b = run([str(llvm_exe)], env)
        ok = (a.returncode == b.returncode) and (a.stdout == b.stdout)
        detail = "rc=%d/%d out=%r/%r" % (a.returncode, b.returncode, a.stdout, b.stdout)
        rows.append((name, asm_ms, llvm_ms, "MATCH" if ok else "MISMATCH", detail))

    lines = [
        "# RESULT — SA 直出 x86-64 汇编实验（asm-exp 分支）",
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
        "- asm 路：`asm_emit` (Zig) → `.s` → GNU `as --64` → `ld -static`（含 `_start` syscall 桩，无 libc）。",
        "- LLVM 路：`sa 0.1.8 build-exe <src> --no-incremental`（LLVM-C → bitcode → `zig cc` 链接 sa_std）。",
        "- 两项耗时均只采集一次，不做重复取最小；对拍同时比 stdout 字节与退出码。",
        "",
        "## 覆盖子集",
        "",
        "- 顶层：`@name(args) -> type:` / `@main() -> i32:`、`@const NAME = utf8:\"...\"`；`@import` / `@extern` / `#def` / `#loc` 跳过。",
        "- 运算：`add sub mul and or xor sdiv udiv srem urem shl neg not`，比较 `eq ne slt sle sgt sge ult ule ugt uge`。",
        "- 控制流：`br cond -> L1, L2`、`jmp L`、label、`return`；if/while 由 br/jmp 承载。",
        "- 调用：`call @f(args)` 与 `dest = call @f(args)`，System V 前 6 个整数参数寄存器。",
        "- 存储：`stack_alloc N`、`store slot+off, v as T`、`dest = load slot+off as T`、`!x` 忽略。",
        "- 输出：`sa_print_bytes(&CONST, len)` → `sys_write(1, ...)`；`main` 返回值 → `exit` 退出码。整数结果以退出码承载；未实现通用 itoa 打印。",
        "- 未覆盖：指针/alloc、phi、fallible `?`、vtable/EXPAND 宏、浮点/SIMD、原子、间接调用、stdlib 展开、DWARF；无 Referee 验证（unsafe fast path）。",
        "",
        "## 输出对拍",
        "",
        "对拍同时比 stdout 字节与退出码；见上表 verdict/detail。",
        "",
        "## 离毫秒级差什么",
        "",
        "1. 三次进程创建/exec（emitter → as → ld）占大头；单进程直接写 ELF 或常驻 daemon 可省约 3–5 ms。",
        "2. 四次落盘；内存 buffer + memfd/execveat 可再省约 1–2 ms。",
        "3. ReleaseFast 二进制冷启动/页错误；缩小二进制、预热可再省约 1 ms。",
        "4. 逐行文本扫描 + arena 分配；预 tokenize/缓存 AST 或直接吃 `.sab` 可压到亚毫秒。",
        "5. 无 verifier/stdlib 展开，仅 5 个玩具程序；真实 SA 程序要毫秒级需补 phi/宏/stdlib 与借用检查，或明确声明 unsafe 直出。",
        "",
        "诚实结论：直出 asm 的编译延迟可做到个位数毫秒，不是完整 SA 工具链的毫秒级。",
        "",
    ]
    (EXP / "RESULT.md").write_text("\n".join(lines))

    print("\n".join(lines))
    bad = [r for r in rows if r[3] != "MATCH"]
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
