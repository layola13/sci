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
