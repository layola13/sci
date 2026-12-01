# RESULT T4 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。
清单与 sci 语法面出处见 GAPS_T4.md；一个构造一笔提交、一条语料一行。

| 语料 | 构造 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t2_int_ops | integer-ops | 77.040 | OK | rc=27 (exp 27) out=b'23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n' (exp b'23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n') |
| t2_stack_array | stack-array | 84.692 | OK | rc=26 (exp 26) out=b'26\n' (exp b'26\n') |
| t2_width_types | i32-i64-unsigned | 62.508 | OK | rc=7 (exp 7) out=b'-1,4294967295,-1,255,-2,65535,-7,4294967296,\n' (exp b'-1,4294967295,-1,255,-2,65535,-7,4294967296,\n') |
| t4_assign | assign | 39.357 | OK | rc=0 (exp 0) out=b'42,42,42,-7,-1,3,\n' (exp b'42,42,42,-7,-1,3,\n') |
| t4_borrow | borrow | 45.571 | OK | rc=0 (exp 0) out=b'42,7,42,\n' (exp b'42,7,42,\n') |
| t4_cap_prefix | cap-prefix | 39.761 | OK | rc=0 (exp 0) out=b'5,5,5,5,\n' (exp b'5,5,5,5,\n') |
| t4_const | const-literals | 72.398 | OK | rc=0 (exp 0) out=b'6,0,42,\n' (exp b'6,0,42,\n') |
| t4_decl_heads | decl-heads | 63.807 | OK | rc=0 (exp 0) out=b'7,9,\n' (exp b'7,9,\n') |
| t4_def | #def | 63.111 | OK | rc=0 (exp 0) out=b'7,35,10,\n' (exp b'7,35,10,\n') |
| t4_early_return | early-return | 73.772 | OK | rc=0 (exp 0) out=b'9,6,\n' (exp b'9,6,\n') |
| t4_loc | #loc | 78.626 | OK | rc=0 (exp 0) out=b'5,\n' (exp b'5,\n') |
| t4_native | native-asm | 41.776 | OK | rc=0 (exp 0) out=b'1,42,\n' (exp b'1,42,\n') |
| t4_panic_msg | panic-msg | 44.902 | OK | rc=73 (exp 73) out=b'T4PANIC\n' (exp b'T4PANIC\n') |
| t4_rawcast | raw-cast | 48.011 | OK | rc=0 (exp 0) out=b'37,\n' (exp b'37,\n') |
| t4_transfer | transfer | 61.481 | OK | rc=0 (exp 0) out=b'11,\n' (exp b'11,\n') |
| t4_variadic | va-start/arg/end | 82.715 | OK | rc=0 (exp 0) out=b'0,0,\n' (exp b'0,0,\n') |
| t4_widths | prim-widths | 57.086 | OK | rc=0 (exp 0) out=b'0,777,286331153,1,\n' (exp b'0,777,286331153,1,\n') |

本容器 T2/T3 基线约 34–100 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；
明显回退视为缺陷。T2 见 RESULT_T2.md，T3 见 RESULT_T3.md。
