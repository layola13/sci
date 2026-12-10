# hosted x86-64：确定的无符号常数除法

**实验分支，未合并主线。** 原先 Redis 数字解析函数内有一条、格式化函数内有五条动态执行的硬件 `divq` 指令位置；新汇编这些位置均改成精确乘高位/移位。不是改写 Redis 算法，也不删除检查。下表是完整应用在一组长窗里的结果，不是推断的 LLVM 百分比。

| 300 万次 INCR，每种模型 4 对 | [上一 ASM 候选](asm-hosted-scalar-loops.zh-CN.md)→本阶段 req/s，各臂中位数 | 配对吞吐范围 | p99 ms | 服务进程 CPU s |
|---|---:|---:|---:|---:|
| poll | 775,719→880,361（+13.5%） | 1.030–1.420× | 2.943→2.403 | 3.745→3.340 |
| 默认 goroutine | 371,026→400,624（+8.0%） | 0.985–1.100× | 4.627→4.327 | 23.910→22.340 |

[16 个服务逐臂数据](perf/asm-unsigned-div-incr.csv)。同源 ASM 对 ASM，不是与 LLVM 对拍。标准 INCR、50 客户端、P16、预热 800，轮换 AB/BA；每个服务的最终值为 3000800，所有被测命令通过；与上一阶段相同绑核、配置及客户端。**反向证据**：[取实际应用解析函数作独立单线程测量](perf/asm-unsigned-div-parser.csv)，4096 个平常的正十进制数分布在 1 至 300 万，64 字节函数入口对齐，交换两个函数的链接顺序，每臂 2,097,152 次、每种顺序六对；线程 CPU ns/次的中位数分别从 27.33→28.91 与 26.73→28.60（更慢）。不能把前表全部归功于解析器，不能外推重现的增速、尾延迟或原生打平；也不能把旧窗口的 ASM/LLVM 比值乘上这些增幅。当前没有该候选的 nginx 吞吐数字。

**允许的变换。** 仅对 hosted 默认优化下显式 `udiv` / `urem` 的已知正除数生效。2 的幂用位运算；其他情况仅在宽整数计算能证明整个 u64 定义域商不变时才用乘高位。余数从原数减去商乘原除数；仅处理已知可编码范围。未经证实的奇数、动态除数、零、带符号操作保留旧路径。生成过程的后置清理同时保留一操作数 `mulq` 隐式读取的 RAX；这不是对某一个程序形状特判。详细不等式见 [unsigned_div.zig](../src/emit_x86/unsigned_div.zig)。

**复核。** 保持前一阶段相同的源、编译器选项、SDK、原生运行库；[构建方法](asm-hosted-redis-nginx-handoff.zh-CN.md)。候选 Redis / nginx ELF SHA-256 为 `bfeb54ff60856bff5481504b8bdc81e5dfa3f6b2a0e48a9f669e929e2806c960` / `f6b26c7a20f2071f97a267a969edaba2eaacdc47594b39b2e232fa7f10e1db7b`。

```sh
zig test src/emit_x86/unsigned_div.zig -O Debug
zig test src/emit_x86/mod.zig -O Debug --test-filter 'hosted high product preserves'
python3 scripts/check_asm_unsigned_div.py --sa "$SA_ASM" --work-dir "$OWNED_WORK"
```

C 与真实编译、汇编、链接的产物比对 1,085,440 个商/余数/控制结果，不执行零除。实际 Redis/HTTP 两套受控功能矩阵 24/24；default/poll AOF 重启均通过；另以普通正负整数跨过十进制位数边界，102 个独立 RESP 回复与数学期望相符。真实应用的哈希/数字解析独立参考 1,864 项全过。本阶段的下一关是独立的长窗与同源 LLVM，不给未测工作负载计分。
