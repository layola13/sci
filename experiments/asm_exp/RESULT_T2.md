# RESULT T2 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| p1_arith | baseline | 43.516 | OK | rc=32 (exp 32) out=b'' (exp b'') |
| p2_if | baseline | 55.128 | OK | rc=11 (exp 11) out=b'' (exp b'') |
| p3_while | baseline | 50.155 | OK | rc=15 (exp 15) out=b'' (exp b'') |
| p4_call | baseline | 41.108 | OK | rc=42 (exp 42) out=b'' (exp b'') |
| p5_print | baseline | 47.644 | OK | rc=42 (exp 42) out=b'OK=42\n' (exp b'OK=42\n') |
| q1_arith | baseline | 38.485 | OK | rc=32 (exp 32) out=b'32\n' (exp b'32\n') |
| q2_while_sum | baseline | 44.381 | OK | rc=186 (exp 186) out=b'5050\n' (exp b'5050\n') |
| q3_call_if | baseline | 42.019 | OK | rc=11 (exp 11) out=b'42\n' (exp b'42\n') |
| std_test | std_test | 45.444 | OK | rc=3 (exp 3) out=b'3\n' (exp b'3\n') |
| t2_atomic_minmax | atomic-minmax | 43.371 | OK | rc=9 (exp 9) out=b'10,3,7,2,9,\n' (exp b'10,3,7,2,9,\n') |
| t2_atomics | atomics | 41.480 | OK | rc=99 (exp 99) out=b'10,10,15,12,8,9,10,7,1,99,0,99,\n' (exp b'10,10,15,12,8,9,10,7,1,99,0,99,\n') |
| t2_br_null | br_null | 40.271 | OK | rc=0 (exp 0) out=b'BN\n' (exp b'BN\n') |
| t2_call_indirect | call-indirect | 41.097 | OK | rc=83 (exp 83) out=b'42,41,\n' (exp b'42,41,\n') |
| t2_fallible | fallible-? | 42.615 | OK | rc=7 (exp 7) out=b'7\n' (exp b'7\n') |
| t2_float | f64-ops | 34.721 | OK | rc=9 (exp 9) out=b'5,1,1,1,1,3,6,\n' (exp b'5,1,1,1,1,3,6,\n') |
| t2_float_edges | float-edges | 42.645 | OK | rc=0 (exp 0) out=b'16777216,16777217,1,1,1,\n' (exp b'16777216,16777217,1,1,1,\n') |
| t2_int_ops | integer-ops | 37.927 | OK | rc=27 (exp 27) out=b'23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n' (exp b'23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n') |
| t2_multi_func | multi-function | 36.026 | OK | rc=17 (exp 17) out=b'17\n' (exp b'17\n') |
| t2_nested_loop | nested-loop | 44.359 | OK | rc=60 (exp 60) out=b'60\n' (exp b'60\n') |
| t2_panic | panic | 37.221 | OK | rc=77 (exp 77) out=b'P' (exp b'P') |
| t2_pointer_casts | pointer-casts | 37.915 | OK | rc=14 (exp 14) out=b'8,5,0,-1,4294967295,1,1,\n' (exp b'8,5,0,-1,4294967295,1,1,\n') |
| t2_recursion | recursion | 46.263 | OK | rc=120 (exp 120) out=b'120\n' (exp b'120\n') |
| t2_shifts | right-shifts | 38.744 | OK | rc=36 (exp 36) out=b'25,-4,15,\n' (exp b'25,-4,15,\n') |
| t2_stack_array | stack-array | 38.052 | OK | rc=26 (exp 26) out=b'26\n' (exp b'26\n') |
| t2_width_types | i32-i64-unsigned | 34.556 | OK | rc=7 (exp 7) out=b'-1,4294967295,-1,255,-2,65535,-7,4294967296,\n' (exp b'-1,4294967295,-1,255,-2,65535,-7,4294967296,\n') |

本容器耗时基线（2026-12-01，本轮首测）：p1–p5 40.400–57.929 ms，
q1–q3 42.731–50.053 ms，std_test 44.841 ms；分解测量 emit 4–7 ms、
as/ld 各约 19 ms（前任记录的 7–21 ms 来自另一容器，见 RESULT*.md）。
以本轮基线作相对比较；明显回退视为缺陷。
