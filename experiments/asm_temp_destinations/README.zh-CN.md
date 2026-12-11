# 先量真实分母，再改发射器

上一项[索引寻址](../asm_indexed_word_loads/RESULT.zh-CN.md)去掉了被反复执行的指令，但没有显著提高 Redis 长窗吞吐。因此不继续追单个叶函数：先在冻结的 **默认 ASM** 上按实际执行的控制流计数。SLA 命令直接经过实际的 parse/classify/exec，普通回复逐个校验；不改应用、哈希种子或服务产品。该见证既不是 Redis 网络基准，也不是硬件 PMU，不能把指令占比换算成吞吐。

| 每个正常请求 | SLA 指令 | 访问私有帧位置 | 显式 64 位 MOV 读/写 | 显式被调保存寄存器 push+pop |
|---|---:|---:|---:|---:|
| GET benchkey | 4,061 | 1,263 | 643 / 590 | 80 |
| INCR benchcount | 6,080 | 1,804 | 960 / 779 | 110 |

GET 中，view_parse / siphash13_span / parse_i64_range / view_eq_vec 各执行 759 / 618 / 504 / 457 条；INCR 中，parse_i64_range / append_i64 / view_parse / siphash13_span 执行 1256 / 870 / 759 / 712 条。仅 SipHash 里的两个高频栈槽虽各使用 47 和 45 次，但即使把这 92 个访问点完全消除，它们也只占普通 GET/INCR 应用指令位置的 2.27%/1.51%；这不代表等量周期或真实可消除的指令。上一试点那四个索引点合计 11 条，只覆盖普通 GET 应用指令的 0.27%。

**下一道试点门槛**：只考虑跨这些真实热例程出现，且能在 CFG 上独立证明的发射器规则。初步离线按执行次数筛选“普通 MOV/LEA 先写临时寄存器、随后复制给最终目标，而旧目标对所有后继均无读”这一种形状，有 237/4061（GET）与 390/6080（INCR）条候选；这仍是筛查，不是已交付代码、指令或者速度。内存宽度/顺序、标志、隐含寄存器、未证明外部边一律保守；不重用另一项默认关闭的实验。实际产品激活、ABI、真实输入、和上一阶段相同的三臂峰值/完整尾延迟/编译成本均是另外的门槛。

## 复跑与边界
Linux x86-64。源码是 [slaredis 7e63f7d4](https://github.com/layola13/slaredis/commit/7e63f7d40c142ad6119fbc6bb8b91f175e1a628f)；相同 SA/SDK 和 [SCI 阶段](https://github.com/layola13/sci/commit/4fead79bc2dbf3220f0180053414ad5e99aed8c7)的默认 hosted 输出，整份 ASM SHA-256 为 `784b3605867ddd744384df702ef8e358822302a0677141cd60185a7d4b3ca573`。

```sh
python3 experiments/asm_temp_destinations/count_hot_blocks.py --asm "$REDIS_OFF_S" --native-archive "$SA_STD_DIR/libsa_std.a" --module-archive "$SA_ASM_MODULES_ARCHIVE" --out "$NEW_OUTPUT"
```

每一个受支持的 SLA 函数按标签和控制转移分割基本块；在块前临时保存和还原 FLAGS，统计该块执行次数，再乘该块原本的指令及操作数数目。该产物绝不计时。冻结树上覆盖 578 个 SLA 函数、29,018 个块，两次独立链接各返回相同的 16,384 条正确普通响应及完全相同的计数，另有 setup。四种单键 fixture 包含基准键与较长键，详见 [逐函数完整计数](path-budget.csv)。不含网络、系统调用耗时、运行时库消耗、调度、缓存延迟或多键整体分布；如果输入树改变，应重新列明覆盖，绝不跨版本套用。
