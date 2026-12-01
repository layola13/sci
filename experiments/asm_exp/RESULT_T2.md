# RESULT T2 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| p1_arith | baseline | 46.274 | OK | rc=32 (exp 32) out=b'' (exp b'') |
| p2_if | baseline | 61.095 | OK | rc=11 (exp 11) out=b'' (exp b'') |
| p3_while | baseline | 69.040 | OK | rc=15 (exp 15) out=b'' (exp b'') |
| p4_call | baseline | 62.957 | OK | rc=42 (exp 42) out=b'' (exp b'') |
| p5_print | baseline | 59.561 | OK | rc=42 (exp 42) out=b'OK=42\n' (exp b'OK=42\n') |
| q1_arith | baseline | 52.532 | OK | rc=32 (exp 32) out=b'32\n' (exp b'32\n') |
| q2_while_sum | baseline | 45.008 | OK | rc=186 (exp 186) out=b'5050\n' (exp b'5050\n') |
| q3_call_if | baseline | 45.438 | OK | rc=11 (exp 11) out=b'42\n' (exp b'42\n') |
| std_test | std_test | 45.865 | OK | rc=3 (exp 3) out=b'3\n' (exp b'3\n') |
| t2_multi_func | multi-function | 40.783 | OK | rc=17 (exp 17) out=b'17\n' (exp b'17\n') |
| t2_nested_loop | nested-loop | 55.468 | OK | rc=60 (exp 60) out=b'60\n' (exp b'60\n') |
| t2_recursion | recursion | 57.377 | OK | rc=120 (exp 120) out=b'120\n' (exp b'120\n') |

本容器耗时基线（2026-12-01，本轮首测）：p1–p5 40.400–57.929 ms，
q1–q3 42.731–50.053 ms，std_test 44.841 ms；分解测量 emit 4–7 ms、
as/ld 各约 19 ms（前任记录的 7–21 ms 来自另一容器，见 RESULT*.md）。
以本轮基线作相对比较；明显回退视为缺陷。
