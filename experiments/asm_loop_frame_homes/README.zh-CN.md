# 实验：给私有循环栈槽一个不跨别名的寄存器位置

**仅试点，默认关闭。** 基线是已发布 SCI [阶段提交](https://github.com/layola13/sci/commit/d85cec05e2d2cf96c6c88cf7e929fdb4319c05fc)（树 `fd7c8f3dfee86d28565513e0c730fcbfe9e67bd2`），不是 SCI 当前 main。Redis 源码固定为 [slaredis 7e63f7d4](https://github.com/layola13/slaredis/commit/7e63f7d40c142ad6119fbc6bb8b91f175e1a628f)，公共输入 SA 的 SHA-256 为 `af95487ab246aad2638818f9a23b321b40460d3f69c494361a959f77bde5438f`。目标来自先前的[真实产物归属与提案](https://github.com/layola13/slaredis/blob/e7072710f1bf191eca7575153f9da37eb8972b3c/docs/bench/emitter-review-next-step.md)。实现没有应用名、函数名或键名特判，不替换运行时。

### 做了什么，哪些情况不动

优化基于 hosted x86-64 roundtrip 最终的每函数指令。只处理一个闭合、可识别的普通整数循环：在本单元内直接调用一个已经实际发射过、不导出、不调用其他函数、机器指令证实不碰 R12/R13 的叶子。越界的跳转目标、不认识的操作、间接/外部调用或向前引用均保守回退。只有 8 字节对齐的负 RBP 位移能入选，且函数中所有可见的帧访问必须是完整 64 位 MOV；一旦拿到帧地址、使用部分宽度、改变 RSP 或存在未证明的别名就回退。对易失、原子、wipe、宏内建等来源标志另行拒绝。不会把取地址的出参对象放到寄存器。

对最多两个频繁在回边范围中读取的真实物理槽做控制流可达性检查：从入口传播“尚未有完整定义”，在完整写处杀死该状态；若能到达该槽的一次读，跳过该槽。所选寄存器在**整个函数**中独占，不在 join 或循环头猜测上一个迭代的值。所有原始读取/写入只改 MOV 操作数；在原有槽中保存调用方 R12/R13，在所有正常返回前恢复。没有额外栈空间，无新增调用，隐藏 sret 指针的数值、目标存储、每次完整输出、FLAGS 和 16 字节对齐保持不变。编译器仅在显式开启时使用本试点。

### 复跑

用[正式 SDK 与驱动构建说明](../../docs/asm-hosted-slanginx.zh-CN.md)准备 `SA_ASM`、原生 SDK、同一 `libsa_std_asm_modules.a`；所有 `WORK` 均为自己的项目工作盘。然后：

```sh
zig test src/emit_x86/loop_frame_homes.zig -O ReleaseSafe
"$SA_ASM" build-asm "$WORK/redis.sa" --asm-driver=hosted --asm-loop-homes=off -o "$WORK/old"
"$SA_ASM" build-asm "$WORK/redis.sa" --asm-driver=hosted --asm-loop-homes=on  -o "$WORK/new"
python3 -B experiments/asm_loop_frame_homes/check_redis_abi.py \
  --old-asm "$WORK/old.s" --new-asm "$WORK/new.s" \
  --native-archive "$SA_STD_DIR/libsa_std.a" --module-archive "$SA_ASM_MODULES_ARCHIVE" \
  --out "$WORK/abi-new-directory"
```

夹具需要 C 编译器、binutils 和 ICU；如本地 SDK 不在系统搜索路径，用 `LIBRARY_PATH` 指定含 ICU 链接名的目录，用 `LD_LIBRARY_PATH` 指定运行时库。实际产品函数仅在本**非计时**夹具外部包一层寄存器哨兵。独立旧/新两臂均在 4,162 次正常探测调用上留下完整相同的结果：验证真实的隐藏输出指针，两个保存寄存器，混合的有/无、64 键 SET、GET、INCR 完整回复。另跑过 Redis 两模型 × 1/2/默认载体 × 1/4 客户端的正式 ELF、正常 AOF 冷重启与 nginx 32 B 的持久和新连接。夹具不证明所有 SA 指令或平台。

### 激活≠通过性能门槛

关闭试点的 Redis 与 nginx 的正式输出汇编和原生产汇编逐字节相同。Redis 开启后只改变 4 个表索引探测函数；真实 `idx_probe_view__sret` 中显式帧访存 115→96，包括入场保存和所有退出恢复，不是动态 spill/reload 数量。976 B 栈帧、一个直接调用、七条返回路径均保留。nginx 的 239 个函数汇编均未改变；不要给相同代码的链接噪声计分。

第一轮六格、每格 4 轮 × 三臂，100,000 条/c50/P16。新 ASM/同源 LLVM 的逐轮比值中位数：默认 SET/GET/INCR 为 77.09%/77.67%/66.68%，poll 为 49.82%/62.04%/47.02%。单项都未稳定达标。默认 INCR 短窗 p99 从旧 ASM 3.447 变为 4.923 ms（LLVM 3.127）。保留可独立复查的默认关闭试点，而不是默认提速承诺。包含噪声的短窗不能证明每次同方向变化；须看独立长窗及实际构建开销。

## 实验结论：不上默认

[全 96 个真实服务计时臂](service.csv)含每轮顺序、二进制哈希、两类 CPU、线程、负载、rps、p99、普通前后置核对；[二进制归属、精确段哈希与完整功能验收](inputs.json)。下表比值先逐轮求、后取中位；“过线”是每项 4 轮中达到 80% 的轮数，不按命令、模型或窗口混合。纯 ASM 旧/新及同一 SA 的独立 LLVM ReleaseFast，Redis 7.0.15 客户端，50 个持久连接、P16、每臂 800 预热，独自运行；poll 服务 CPU 1、客户端 2，默认服务 0–6、客户端 8。

| 窗口／命令 | 新 ASM/LLVM；过线 | 新/旧 ASM；胜轮 | 客户端报告 p99 ms：旧/新/LLVM |
|---|---:|---:|---:|
| 10 万 默认 SET | 77.09%；1/4 | 93.50%；2/4 | 3.203 / 3.579 / 3.103 |
| 10 万 默认 GET | 77.67%；0/4 | 110.22%；3/4 | 3.203 / 3.143 / 2.615 |
| 10 万 默认 INCR | 66.68%；1/4 | 84.76%；1/4 | 3.447 / 4.923 / 3.127 |
| 10 万 poll SET | 49.82%；0/4 | 86.59%；1/4 | 1.431 / 1.555 / 0.707 |
| 10 万 poll GET | 62.04%；1/4 | 103.47%；2/4 | 1.155 / 1.067 / 0.411 |
| 10 万 poll INCR | 47.02%；0/4 | 105.85%；3/4 | 1.555 / 1.491 / 0.683 |
| 独立百万 poll GET | **51.29%；0/4** | **105.68%；4/4** | **1.555 / 1.439 / 0.575** |
| 独立百万 默认 INCR | **77.30%；1/4** | **94.45%；1/4** | **3.399 / 3.687 / 3.071** |

百万窗 poll GET 新/LLVM 四轮为 49.4、53.2、48.7、65.2%；默认 INCR 为 77.9、81.2、76.7、66.6%。相应旧/新/LLVM 的用户＋系统 CPU 中位数，poll GET 是 780/745/365 ns/条，默认 INCR 是 7,145/7,405/5,270 ns/条。官方客户端窗口核对正常预置和最终值，没有声称逐字节检查过计时段中所有 RESP。复跑示例（默认 INCR 换 `--model default --command INCR --server-cpus 0,1,2,3,4,5,6 --client-cpus 8`）：

```sh
python3 -B scripts/compare_slaredis_hosted.py --asm "$WORK/old" --trial "$WORK/new" \
  --llvm "$WORK/same-source-llvm" --bench "$REDIS_BENCHMARK" --model poll --command GET \
  --server-cpus 1 --client-cpus 2 --rounds 4 --requests 1000000 --out "$WORK/new-matched-poll-get"
```

**完整回包的校验另算。** 为避免将 redis-benchmark 报告的 p99 当作全部字节抵达时间，用[独立、固定负载的客户端](complete_reply.c)从每条连接发出 P16 到应用读到每条 RESP 的最后一字节计时；同一 recv 中完整的回复共用时间戳。轮询 50 条持久连接，仅本机，目标 15 万条/秒，GET 与 INCR 单条请求均 31 B、单条回复均 11 B；每轮每个 GET 值、每个完整 INCR 数字（范围、唯一性和同连接顺序）都核对。[原始 24 臂](complete-reply.csv)共 **240 万**个正式回复；不是压力上限得分。逐臂真实吞吐在约 15 万的固定目标附近。poll GET 的完整回包 p99 旧/新/LLVM 为 **0.973/1.029/0.514 ms**（新比旧两快两慢）；默认 INCR 为 **3.699/5.515/3.237 ms**（新比旧三慢一快）。因此不能宣称尾延迟普遍改善。这样复跑：

```sh
cc -O2 -std=c11 -Wall -Wextra -Werror experiments/asm_loop_frame_homes/complete_reply.c -o "$WORK/complete-client"
python3 -B experiments/asm_loop_frame_homes/check_complete_reply.py --off "$WORK/old" --on "$WORK/new" \
  --llvm "$WORK/same-source-llvm" --client "$WORK/complete-client" --out "$WORK/new-complete-replies"
```

**发射层的因果边界。** 正式 ELF 中目标函数实有机器指令 **340→356**、字节 **1,413→1,442**、显式读写帧的 MOV **115→96**。将每个原 MOV 的槽操作数换成寄存器本身不删除这条 MOV；入口保存和七条返回路径恢复增加了静态指令。给上面的 ABI 命令增加 `--count-frame-moves`（新的输出目录）：在未改变生产文件的独立计数副本中，对一个已存在的普通单键执行 4,096 次真实查找，两个进程仍用各自正常随机密钥；逐一比较所有原标签的执行次数，完全相同。每次真实调用显式帧读 **41→34**、写 **43→39**，总计 **84→73（−13.1%）**。新数值包括每次 2 个保存和 2 个恢复。两臂每条回复、隐藏目的地址、非易失寄存器均正确。计数改变指令、不可用于计时；它只证明该函数和键形状的显式帧访问，不测硬件推测、缓存未命中或 PMU spill，不可把 −13.1% 外推为整服务收益。

**编译预算。** [8 条构建原始数](builds.csv)，同一个实际 CLI、固化 SA、工作盘和 SDK，两组 AB/BA，每个输出目录首次构建后立即再构。操作系统、工具链和 SDK 缓存未清，不是整机冷启，不含不变的 SLA 前端。空输出目录旧/新墙钟中位 6.587/6.174 s，逐对新旧比 86.95%、101.64%（不能据此称编译变快）；立即再构为 6.327/6.504 s，逐对 102.93%、102.68%。峰值 RSS 约 268,352→279,4xx KiB（约 +4.1%）。这两次样本没有超出预先建议的 +5% 墙钟/+10% RSS 限制，但次数少，不是长期保证。

**结论与下一步。** 没有达到稳定 80%，不默认启用、不合并。nginx 新/旧 ASM 的汇编及链接完成的 `.text/.rodata/.data` 全部逐字节相同，两种连接形态均正常；不拿相同代码多次重链的抖动领性能功劳。若另行扩大发射器工作，先看实际热块能否直接消费活跃标量或索引寻址、减少指令总量，而不是仅换 MOV 的来源；需对 FLAGS、宽度、汇合点活跃性、隐式 ABI 保留证据。没有实现或证实该下一步。
