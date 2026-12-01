# RESULT T3 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。
顺序：f64 剩余形态 → 字符串 → rosetta 整数类；T2 已做形态不重做。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t3_shr_signedness | rosetta-int | 66.661 | OK | rc=0 (exp 0) out=b'390\n' (exp b'390\n') |
| t2_shifts | right-shifts | 52.195 | OK | rc=36 (exp 36) out=b'25,-4,15,\n' (exp b'25,-4,15,\n') |

本容器 T2 基线约 34–56 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；
明显回退视为缺陷。T2 全量结果见 RESULT_T2.md。
