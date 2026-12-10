# 同源 Redis：真正耗在哪里？

固定[算术阶段](asm-hosted-unsigned-div.zh-CN.md) `a836ffff` 的原 Redis 汇编、同源 LLVM 产品的四个编译单元对象、同一 SDK，然后分别链接一个相同的 C 诊断入口。只改符号可见性和原 main 的名字，原始代码段不改、不抄写内核逻辑。结果不是服务器吞吐：没有套接字，是用 64 个普通 INCR 相关样本在同核直接调用真实的编译函数，六对交错次序、计单线程 CPU 时间，检查数据结果。

| 函数和输入 | 中位 CPU ns/调用，ASM / LLVM | ASM / LLVM CPU 时间 | 各对时间比 |
|---|---:|---:|---:|
| SipHash，9 字节键 | 44.45 / 15.69 | 2.83× | 2.65–3.04× |
| 有符号十进制解析，普通正数 | 31.69 / 15.08 | 2.10× | 1.65–2.29× |
| 从 9 字节内容起点找 CRLF | 21.16 / 7.10 | 2.98× | 2.39–3.35× |
| view 字节相等，等长 9 B、半数匹配 | 32.07 / 7.36 | 4.36× | 4.06–5.21× |
| 完整合法 INCR 命令视图解析 + 按应用方式释放所属两块内存 | 112.42 / 50.54 | 2.22× | 1.87–2.59× |

[60 个逐臂计时及调用数量](perf/asm-redis-function-costs.csv)。数字越低越好；完整解析包含若干较小函数，不能相加。整个函数调用包含共同调用方的校验成本，绝对数不是服务纳秒拆账。当前 LLVM 字节比较的机器码也保留两处边界检查，所以后续针对短循环寄存器/寻址，不靠删检查。另一个既有样本里，INCR 的 `writeHandle` 146 个命中有 145 个在含 write 系统调用及返回点的同一 8 字节桶，SET 为 102/104。这不能把该比例归给 Zig 包装层本身，也不能用相同系统调用次数推定内核 CPU 开销相同。

```sh
# 固定输入、原运行库和链接依赖的准备方法见上述阶段文档。
python3 scripts/profile_redis_compiled_functions.py --asm-s "$ASM_OUT/redis.s" \
  --llvm-objects "$LLVM_OUT" --native-archive "$SA_STD_DIR/libsa_std.a" \
  --module-archive "$SA_ASM_MODULES_ARCHIVE" --out "$OWNED_WORK/redis-fn-run" --cpu 1
# 仅检查源代码段不变和常规结果可加 --smoke-only；该模式不给性能分。
```
