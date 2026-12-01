# RESULT T3 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。
顺序：f64 剩余形态 → 字符串 → rosetta 整数类；T2 已做形态不重做。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t3_zext_i8 | rosetta-int | 43.462 | OK | rc=0 (exp 0) out=b'383\n' (exp b'383\n') |
| t3_zext_i16 | rosetta-int | 55.324 | OK | rc=0 (exp 0) out=b'384\n' (exp b'384\n') |
| t2_pointer_casts | pointer-casts | 50.089 | OK | rc=14 (exp 14) out=b'8,5,0,-1,4294967295,1,1,\n' (exp b'8,5,0,-1,4294967295,1,1,\n') |
| t3_trunc_widths | rosetta-int | 45.157 | OK | rc=0 (exp 0) out=b'396\n' (exp b'396\n') |
| t3_trunc_64 | rosetta-int | 49.871 | OK | rc=0 (exp 0) out=b'397\n' (exp b'397\n') |
| t3_mem_u32_i32 | rosetta-int | 43.058 | OK | rc=0 (exp 0) out=b'378\n' (exp b'378\n') |

本容器 T2 基线约 34–56 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；
明显回退视为缺陷。T2 全量结果见 RESULT_T2.md。
