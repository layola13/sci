# hosted x86-64：大标量叶循环的独立寄存器候选

本阶段是 **dot 实验分支上的候选**，未合并主线。对照为 [前一版直接 ASM](asm-hosted-redis-nginx-baseline.zh-CN.md)，不是 LLVM 或原生 Redis。只验证以下流量。在每臂 300 万次 INCR 的对照里，两种模型的吞吐和 CPU 一致改善，p99 中位数均退约 6%。并非全面性能胜利，不能据此宣告完成 80%/90% 关卡。

| Redis 同源 ASM，4 对，数值为各臂中位数 | 候选前→后 req/s | 各配对吞吐增幅 | p99 ms 前→后 | 服务进程 CPU 秒 前→后 |
|---|---:|---:|---:|---:|
| poll | 832,971→885,619 | +3.1% 至 +9.2% | 2.091→2.219 | 3.530→3.305 |
| 默认 goroutine | 354,211→372,672 | +3.4% 至 +6.9% | 4.871→5.183 | 24.795→23.655 |

[32 个逐臂观察](perf/asm-hosted-scalar-loops.csv)包含先做的 40 万次短窗和 300 万次长窗；前者的 poll 比值横跨 0.80–1.22，不作获益结论。每种模型分别在同机按 AB/BA 轮换；只跑一个服务。poll 服务 CPU 1、客户端 2；默认服务 CPU 0–6、客户端 8。所有臂均预热 800 次，然后 `redis-benchmark -h 127.0.0.1 -p "$PORT" -c 50 -P 16 --csv --precision 3 -n 3000000 INCR benchcount`（短窗用 400000）；每臂新进程、独立回环端口，末值必须为 3000800 或 400800。记录 /proc 进程 user/system CPU，100 tick/s。两组均无被测命令错误。短/长窗都不是与 LLVM 的新对拍。未在本次测试中调整应用、超时、客户端或安全边界。

**实现与限制。** 在 hosted 分模块、默认优化的有回边大函数中，只对已知的整数、访存及控制流等有限操作开放；调用、未知指令、动态栈和七个及以上入参保留原路径。只使用 SysV AMD64 非易失通用寄存器，每个寄存器在整个调用期只属于一个变量；不为已识别的取地址栈存储分配寄存器。完整 Redis 的 SipHash / 有符号十进制解析里访问 rbp 的静态文本处数分别 397→249、104→36；两者均从无寄存器 home 到五个。静态计数不是动态节省的指令数。全量 nginx/Redis 重建正常；本轮没有测这个候选的 nginx 性能，也不支持跨平台/一般函数的性能推论。

重建采用[同一套已钉输入、SLA 前端、SDK 与正式 hosted 命令](asm-hosted-redis-nginx-handoff.zh-CN.md)；从公开基线 `cd8eb9ce` 和本候选分别保存 Redis 的 `.s`。本次候选 Redis/nginx ELF SHA-256 分别为 `f6a63fd3b085c0db18a54dde7ef7c64bef9e1b14da352ba89fe5d22b112bf17c`、`33abe5f0c764fd63d51b63991bd96ab0aaceac9996610c5580109f9eba7ba456`；相应 `.s` 为 `fd2b5c0ba1f14bf1f368604be21b2782530c9dd680a513a5537c6667472df753`、`4d794b0657b1fcbafa7b6f076346c4254f168861e0f4b11a4ae6296629b988ed`。

```sh
zig test src/emit_x86/mod.zig -O Debug --test-filter 'hosted scalar loop homes honor'
python3 scripts/check_slaredis_asm_scalar_oracle.py --before "$OLD/redis.s" \
  --candidate "$CANDIDATE/redis.s" --work-dir "$OWNED_WORK"
```

第二条检查真实生成函数的寄存器保存确实激活，并用独立参考逐项验算 1,864 个普通哈希/整数值。独立使用交接中的 HTTP/RESP 两套脚本，Redis 默认/轮询与 nginx 长连接/短连接、1/2/默认 carriers、1/4 客户端各 12 格全部通过；Redis 两种模型的 AOF 重启、原始绝对过期、列表、小数和准确值均通过。此前漏识别真实源位置行的候选两份汇编完全相同：已丢弃其计时，不计作优化。后续应与当窗 LLVM 对拍并继续查尾延迟，不能相乘不同窗口的比值。

### 同源 LLVM 独立对拍

上述候选的 [16 个同窗 ASM/LLVM 臂](perf/asm-hosted-scalar-incr-llvm.csv)（每种模型 4 对，300 万次/臂，固定同一客户端、绑核与命令，16/16 最终值精确）。对照是原交接的同源 LLVM ReleaseFast Redis，ELF SHA-256 `24b7d6cfc05f238d94666ace18f886d2791e4d93bdd64f81ab62473e1e2b2dcc`。

| INCR | ASM / LLVM req/s | 中位数比（配对范围） | p99 ms，ASM / LLVM | 服务进程 CPU 秒，ASM / LLVM |
|---|---:|---:|---:|---:|
| 默认 | 398,979 / 566,163 | 70.5%（64.4–80.6%） | 4.115 / 3.615 | 22.395 / 15.850 |
| poll | 779,592 / 2,076,412 | 37.5%（36.3–49.4%） | 2.495 / 0.987 | 3.765 / 1.395 |

两个模型的中位数都没有达到 80%。默认臂单次超过 80% 不算达标。这组没有重测 SET、GET 或 nginx，不沿用其旧值声称本候选已经过线；也没有测试原生 Redis。
