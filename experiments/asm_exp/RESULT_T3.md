# RESULT T3 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。
顺序：f64 剩余形态 → 字符串 → rosetta 整数类；T2 已做形态不重做。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t2_pointer_casts | pointer-casts | 55.728 | OK | rc=14 (exp 14) out=b'8,5,0,-1,4294967295,1,1,\n' (exp b'8,5,0,-1,4294967295,1,1,\n') |
| t2_atomics | atomics | 50.105 | OK | rc=99 (exp 99) out=b'10,10,15,12,8,9,10,7,1,99,0,99,\n' (exp b'10,10,15,12,8,9,10,7,1,99,0,99,\n') |
| t2_atomic_minmax | atomic-minmax | 88.741 | OK | rc=9 (exp 9) out=b'10,3,7,2,9,\n' (exp b'10,3,7,2,9,\n') |
| t3_cstring_macro | rosetta-int | 56.158 | OK | rc=0 (exp 0) out=b'5\n' (exp b'5\n') |

本容器 T2 基线约 34–56 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；
明显回退视为缺陷。T2 全量结果见 RESULT_T2.md。
