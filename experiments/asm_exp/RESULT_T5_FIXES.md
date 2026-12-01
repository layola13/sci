# RESULT T5 — 修复构造的最小语料验收（asm 路，不测 LLVM）

口径：`asm_emit` → `as --64` → `ld -static` 单次墙钟计时；
输出对预期 = 退出码 + stdout 字节逐项相等。

| 语料 | 构造 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| t5_dyn_stack | e3-dynamic-stack | 87.497 | OK | rc=0 (exp 0) out=b'11\n22\n33\n' (exp b'11\n22\n33\n') |
| t5_many_args | sysv-7plus-args | 70.720 | OK | rc=0 (exp 0) out=b'28\n36\n' (exp b'28\n36\n') |
