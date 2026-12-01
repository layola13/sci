# RESULT T2 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t2_br_null | br_null | 39.964 | OK | rc=0 (exp 0) out=b'BN\n' (exp b'BN\n') |

本容器耗时基线（2026-12-01，本轮首测）：p1–p5 40.400–57.929 ms，
q1–q3 42.731–50.053 ms，std_test 44.841 ms；分解测量 emit 4–7 ms、
as/ld 各约 19 ms（前任记录的 7–21 ms 来自另一容器，见 RESULT*.md）。
以本轮基线作相对比较；明显回退视为缺陷。
