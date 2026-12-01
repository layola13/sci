# RESULT — SA 直出 x86-64 汇编实验：钉死考题前三题（asm-exp 分支）

## 两路编译耗时（每程序每路仅测一次，墙钟毫秒）

| 程序 | asm 路 (ms) | LLVM 路 (ms) | 加速比 | 对拍 | 证据 |
| --- | ---: | ---: | ---: | --- | --- |
| q1_arith | 21.206 | 15259.728 | 719.61x | MATCH | rc=32/32 out=b'32\n'/b'32\n' |
| q2_while_sum | 11.649 | 307.455 | 26.39x | MATCH | rc=186/186 out=b'5050\n'/b'5050\n' |
| q3_call_if | 11.741 | 235.842 | 20.09x | MATCH | rc=11/11 out=b'42\n'/b'42\n' |
| p1_arith | 8.256 | 100.858 | 12.22x | MATCH | rc=32/32 out=b''/b'' |
| p2_if | 9.329 | 120.101 | 12.87x | MATCH | rc=11/11 out=b''/b'' |
| p3_while | 8.811 | 98.352 | 11.16x | MATCH | rc=15/15 out=b''/b'' |
| p4_call | 7.736 | 96.861 | 12.52x | MATCH | rc=42/42 out=b''/b'' |
| p5_print | 7.885 | 175.486 | 22.26x | MATCH | rc=42/42 out=b'OK=42\n'/b'OK=42\n' |

## 口径

- 考题：q1 = 整数运算 + 打印结果 + 退出码；q2 = while 求和 1..100 + 打印；q3 = 函数调用 + if 分支。p1–p5 为加分。
- asm 路：`asm_emit` (Zig) → `.s` → GNU `as --64` → `ld -static`（`_start` syscall 桩，无 libc）。
- LLVM 路：`sa 0.1.8 build-exe <src> --no-incremental`（LLVM-C → bitcode → `zig cc` 链接 sa_std）。
- 两项耗时均只采集一次，不做重复取最小；对拍同时比 stdout 字节与退出码。
- 本容器 libsa_std.a 依赖 ICU，LLVM 链接经 `icu-shim/zig` 追加 `-licuuc -licui18n -licudata`（不改编译器本体）。

## 整数打印

- 同一份 SA 源在 LLVM 路调用 `sa_fmt_i64` 真运行时；asm 路把 `sa_print_i64` lower 成内联 syscall 例程 `__sa_print_i64`（十进制转换 + `sys_write`）。
- 两路 stdout 同为十进制数字 + 换行；数值同时由 `main` 返回值承载为退出码。

## 覆盖子集

- 顶层：`@name(args) -> type:` / `@main() -> i32:`、`@const NAME = utf8:"..."`；`@import` 跳过。
- 运算：`add sub mul and or xor sdiv udiv srem urem shl neg not` 与全套比较；`br cond -> L1, L2`、`jmp L`、label、`return`。
- 调用：System V 前 6 个整数参数寄存器；存储：`stack_alloc` / `store slot+off` / `load slot+off`。
- 输出：`sa_print_bytes` → sys_write；`sa_print_i64` → 内联 itoa + sys_write。
- 未覆盖：phi、fallible、vtable/宏、浮点/SIMD、原子、间接调用、stdlib 展开、DWARF；无 Referee 验证（unsafe fast path）。

## 离毫秒级差什么

1. 三次进程 exec（emitter → as → ld）占大头；单进程直接写 ELF 或常驻 daemon 可省 3–5 ms。
2. 四次落盘；内存 buffer + memfd/execveat 可再省 1–2 ms。
3. ReleaseFast 冷启动/页错误；缩小二进制、预热可再省约 1 ms。
4. 逐行文本扫描 + arena 分配；预 tokenize 或直接吃 `.sab` 可压到亚毫秒。
5. 无 verifier/stdlib 展开；真实 SA 程序要毫秒级需补 phi/宏/stdlib 与借用检查，或明确声明 unsafe 直出。

诚实结论：直出 asm 的编译延迟可做到个位数毫秒，不是完整 SA 工具链的毫秒级。
