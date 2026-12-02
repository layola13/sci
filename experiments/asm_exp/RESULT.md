# RESULT — SA 直出 x86-64 汇编实验（asm-exp 分支）

## 两路编译耗时（每程序每路仅测一次，墙钟毫秒）

| 程序 | asm 路 (ms) | LLVM 路 (ms) | 加速比 | 对拍 | 证据 |
| --- | ---: | ---: | ---: | --- | --- |
| p1_arith | 8.089 | 94.100 | 11.63x | MATCH | rc=32/32 out=b''/b'' |
| p2_if | 8.899 | 102.482 | 11.52x | MATCH | rc=11/11 out=b''/b'' |
| p3_while | 7.249 | 96.406 | 13.30x | MATCH | rc=15/15 out=b''/b'' |
| p4_call | 8.221 | 95.917 | 11.67x | MATCH | rc=42/42 out=b''/b'' |
| p5_print | 6.958 | 184.751 | 26.55x | MATCH | rc=42/42 out=b'OK=42\n'/b'OK=42\n' |

## 口径

- asm 路：`asm_emit` (Zig) → `.s` → GNU `as --64` → `ld -static`（含 `_start` syscall 桩，无 libc）。
- LLVM 路：`sa 0.1.8 build-exe <src> --no-incremental`（LLVM-C → bitcode → `zig cc` 链接 sa_std）。
- 两项耗时均只采集一次，不做重复取最小；对拍同时比 stdout 字节与退出码。

## 覆盖子集

- 顶层：`@name(args) -> type:` / `@main() -> i32:` 函数、`@const NAME = utf8:"..."` 字符串常量；`@import` / `@extern` / `#def` / `#loc` 跳过。
- 运算：`add sub mul and or xor sdiv udiv srem urem shl neg not`，比较 `eq ne slt sle sgt sge ult ule ugt uge`。
- 控制流：`br cond -> L1, L2`、`jmp L`、label、`return`；`if` 与 `while` 均由 br/jmp 承载。
- 调用：`call @f(args)` 与 `dest = call @f(args)`，System V 前 6 个整数参数寄存器，值经栈槽传递。
- 存储：`stack_alloc N`、`store slot+off, v as i8/i32/i64`、`dest = load slot+off as T`、`!x` 忽略。
- 输出：`call @sa_print_bytes(&CONST, len)` → `sys_write(1, ...)`；`main` 返回值 → `exit` 退出码。整数结果以退出码承载；**未实现**通用整数→十进制字符串（itoa）打印，故 p1–p4 的数值由退出码对拍。
- 未覆盖：`alloc`/指针别名、phi、fallible `?`、vtable/EXPAND 宏、浮点/SIMD、原子、间接调用、多模块与 stdlib 展开、DWARF；**无 Referee 验证**（直接发射，不做线性/借用检查）——这是 unsafe fast path，不是等价替代。

## 输出对拍

5/5 MATCH：stdout 字节与退出码逐项相同（见表）。p5 的 stdout 为 `OK=42\n`、退出码 42；p1–p4 仅以退出码 32/11/15/42 对拍（两路 stdout 均为空）。

## 离毫秒级差什么

当前 asm 路 7–9 ms，已比 LLVM 路快 11–27 倍，但离亚毫秒还差：

1. 三次进程创建/exec（emitter → `as` → `ld`）占大头；单进程内由 Zig 直接写 ELF（`.text`/`.rodata`/符号表/程序头），或常驻 daemon 复用进程，可省约 3–5 ms。
2. 四次落盘（`.sa` → `.s` → `.o` → exe）；内存 buffer + memfd/`execveat` 或 mmap 输出可再省约 1–2 ms。
3. ReleaseFast 二进制冷启动/页错误；缩小二进制（去 DebugAllocator、精简 std.Io 初始化）、预热可再省约 1 ms。
4. 逐行文本扫描 + arena 分配；预 tokenize/缓存 AST 或直接吃 `.sab` 二进制 IR，解析可压到亚毫秒。
5. 覆盖面缺口：无 verifier、无 stdlib 展开，仅 5 个玩具程序；要对真实 SA 程序做到毫秒级，必须补 phi/宏/stdlib 与借用检查，或明确声明该路径为 unsafe 直出。

诚实结论：本实验证明「直出 asm 的编译延迟可做到个位数毫秒」，不是「完整 SA 工具链的毫秒级」。

## 复现

- Zig 0.17.0（`ziglang.org` tarball）；`sa` 0.1.8 预编译包 + `libllvm14t64`；GNU `as`/`ld`，无 libc、无 nasm。
- 构建发射器：`zig build-exe asm_emit_cli.zig -O ReleaseFast -femit-bin=<out>`；单测：`zig test src/emit_x86/mod.zig`、`zig test src/emit_x86/encoder.zig`（均通过）。
- 跑表：`SA_BIN=<sa> ASM_EMIT_BIN=<emitter> SA_STD_DIR=<repo>/sa_std python3 experiments/asm_exp/bench.py`，结果重写 `experiments/asm_exp/RESULT.md`。
- 提交仅在本地 `asm-exp` 分支，未推送。
