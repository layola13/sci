# RESULT T3 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。
顺序：f64 剩余形态 → 字符串 → rosetta 整数类；T2 已做形态不重做。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t3_gt_u64 | rosetta-int | 42.442 | OK | rc=0 (exp 0) out=b'389\n' (exp b'389\n') |
| t3_gt_i32 | rosetta-int | 39.244 | OK | rc=0 (exp 0) out=b'393\n' (exp b'393\n') |
| t3_unsigned_cmp | rosetta-int | 41.136 | OK | rc=0 (exp 0) out=b'353\n' (exp b'353\n') |

本容器 T2 基线约 34–56 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；
明显回退视为缺陷。T2 全量结果见 RESULT_T2.md。
