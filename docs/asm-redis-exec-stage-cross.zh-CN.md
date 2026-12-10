# Redis：同一批普通 GET / INCR 的 CPU 差距主要在哪一段？

结论：在**离线真实产品函数**中，优先看执行、存储与回复编码这一组，其次才是解析。不能换算成网络服务器提速，也不能用混合产物跑服务或交付。

| 同一进程计时口径，ASM 比 LLVM 多用的线程 CPU ns/请求 | GET 中位 [范围] | INCR 中位 [范围] |
|---|---:|---:|
| 三段都 ASM 对三段都 LLVM，8 组 | 177.96 [148.03, 245.84] | 237.90 [223.55, 265.04] |
| 独立纯后端链接的原对照，8 组 | 172.38 [161.53, 205.96] | 234.27 [97.56, 288.27] |
| 解析的顺序平均差值 | 67.05 [23.03, 88.32] | 68.93 [58.54, 106.50] |
| 分类的顺序平均差值 | 10.21 [−34.20, 22.54] | 9.01 [−21.11, 20.44] |
| 执行及其存储/应答对象的顺序平均差值 | **103.58 [89.37, 187.45]** | **151.13 [132.98, 187.25]** |

只换执行后端、固定其余两段，GET/INCR 分别 **32/32** 次 LLVM 少用 CPU；中位 102.25 / 150.07 ns。这是被测机器、固定对象、固定输入的比较。三部分的中位不要求相加等于总中位；分析脚本逐组验证，三部分的**六种切换顺序平均**之和等于当组 AAA–LLL。分类不足以解释差距；另有个别相近组合受波动影响，两种链接布局及独立纯产物可用来审视反例。没有把任一组解释为单个函数、系统调用或网络 p99 的贡献。

## 实验约束

- 固定 [checked-calloc 生产代码](asm-hosted-fresh-zero-contract.zh-CN.md) 的真实 Redis ASM 输出、slaredis `5185d8c` 的同一 SA 和该应用 LLVM 发布的 4 个原始对象。对完整一段的执行（哈希、查找、数值处理、应答等）不重写实现。三段的结果不包含网络、线程调度或日志。混搭**只在离线诊断调用程序中进行**，不是生产服务器、回退机制或发布方案。
- 将 ASM 与 LLVM 产品中各自已定义的外部符号及对它们的引用分开命名。ASM 仅另开放 6 个已有入口；验证 ASM 和 LLVM 实际输入 `.text` 字节保持不变，全部 7,387 / 8,968 个 `.text` 重定位的偏移、类型和预期目标名逐条核对。未做与这两条验证无关的“所有 ELF 完全相同”声明。[完整物料与诊断 ELF 指纹](perf/asm-redis-exec-stage-artifacts.json)。
- 两种链接顺序，同进程二进制对每个阶段选择原函数。每个 GET/INCR、每个链接顺序、每轮均跑全部 8 种组合，加 2 个分别链接的纯后端控制；4 轮、顺序翻转/轮换，合计 **160 臂**。普通 RESP P16，每臂 384,000 个请求，固定 CPU 1，线程 CPU 钟，不与服务或构建计时并行。
- GET 从存在的 key 获取 abc；INCR 从 0 开始。先验证两边对 parse 记录状态、消费量、每个参数字节区间、分类码的一致解读，32/32 个组合/命令/布局成功。每次执行批次逐字节对比独立生成的**完整**应答。Store 和输出 Vec 均由执行侧创建/变更；输出 Vec 由创建方释放。解析产物按原释放方式交还相同的原生堆。预先创建常规输入和期望值不计时。
- 两个独立纯后端对照不含另一侧对象；它们用[原有纯产物调用夹具](asm-redis-hot-functions.zh-CN.md)。它与新调用程序不是逐指令相同，因此纯对照只验证差距方向与量级，不用相减计算某层成本。

[160 臂原始数](perf/asm-redis-exec-stage-cross.csv)，包括命令、链接顺序、轮次、调用数与 RSS。已有项目的同机 socket 吞吐和 p99 见[独立服务对照](asm-hosted-frame-store-source.zh-CN.md)。

## 重跑

在可写工作盘按[正式发布复建](asm-hosted-redis-nginx-handoff.zh-CN.md)准备独立的原始产品。CPU 必须在本进程的亲和范围，新输出目录不能预先存在。若没有纯调用夹具，可先按[原工具](../scripts/profile_redis_compiled_functions.py)的 `--memory-path --smoke-only` 生成；省略两个 `--pure-*-caller` 选项时只运行主因子，不再声称有独立纯对照。

```sh
python3 scripts/profile_redis_stage_cross.py --asm-s "$ASM_OUT/redis.s" \
  --llvm-objects "$LLVM_OUT" --native-archive "$SA_STD_DIR/libsa_std.a" \
  --module-archive "$SA_ASM_MODULES_ARCHIVE" --pure-asm-caller "$PURE/asm-functions" \
  --pure-llvm-caller "$PURE/llvm-functions" --cpu 1 --rounds 4 --batches 24000 --out "$WORK/new-cross"
python3 scripts/summarize_redis_stage_cross.py "$WORK/new-cross/cross.csv"
```

`--smoke-only` 只验证正常协议、对象与 ABI，不算性能。生产目标仍是**纯 ASM**；要判断优化有效，须重跑同源 ASM/LLVM 实际服务窗口、记录吞吐/p99/错误和资源，而非把以上纳秒直接加到目标比例上。
