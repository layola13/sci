# Redis：同源 GET 与短只读循环实验

正式分支程序仍是 [a836ffff 的无符号运算版](asm-hosted-unsigned-div.zh-CN.md)；本文没有更改默认代码、应用逻辑或权限。三臂都使用同一份 SA 输入、workload 和真实本机 TCP。这里的 LLVM 是本应用的 ReleaseFast，不是原版 Redis。

| GET，四轮，每臂 300 万请求 | 公共 ASM / LLVM（req/s，中位） | ASM / LLVM | p99（ms） | 每请求服务 CPU 配对中位差，user / system |
|---|---:|---:|---:|---:|
| poll | 1,238,601 / 2,693,169 | 46.0% | 1.467 / 0.591 | +235 / +185 ns |
| 默认 goroutine | 414,709 / 588,240 | 70.5% | 3.931 / 3.367 | +1,405 / +712 ns |

[24 臂顺序、时间、吞吐、p99、两类 CPU 和结果](perf/asm-get-short-loop-controls.csv)。poll 的公开 ASM/LLVM 四对为 45.6%、47.4%、51.7%、44.1%；默认 68.7%、70.3%、83.9%、69.7%。**没有稳定达到 80%。** 客户端 50 个连接、P16，预热 800，普通命中 GET 同一键。每臂启动新服务，开头检查 SET/GET/两次 INCR，末尾独立读回 `abc`，benchmark 未报命令错误，进程仍在；不是说逐条检查了 300 万个回复的字节。poll 服务 CPU 1、客户端 2；默认服务 CPU 0–6、客户端 8；未设置 carriers。公共 ASM ELF SHA-256 `bfeb54ff60856bff5481504b8bdc81e5dfa3f6b2a0e48a9f669e929e2806c960`，LLVM `24b7d6cfc05f238d94666ace18f886d2791e4d93bdd64f81ab62473e1e2b2dcc`。

**已否决的试验，不替换公开代码。** 短只读循环寄存器试验（ELF `a85ed3c5d605282758c84ef90426390dc755d63e76fbddc6b4c59ee05642ad9c`）在实际 span 比较函数里把栈帧引用从 28 减为 11，两条越界终止路径都保留。对相同 18 个已验证的模 64 入口位置分别做六对比较，半命中/半不匹配的合法 9 字节输入，每臂 1,048,576 次；各偏移的试验/公开版 CPU 耗时中位数比在 0.645–0.814 之间，跨偏移中位 0.733。真实 GET 结果相反：poll 仅 1,140,091 req/s（−8.0%，四对三慢），p99 1.875 ms；默认 424,803 req/s（+2.4%，两快两慢），p99 4.063 ms。不能从微测外推服务吞吐，不能把布局变化或单一函数分配视作整个差距的根因。

## 重跑

先按[两个后端构建说明](asm-hosted-redis-nginx-handoff.zh-CN.md)准备同输入的二进制。使用 Linux 工作盘上的新目录，`$W` 不用 /tmp。下例的数字为本次机器的 CPU 编号，其他机器需选可用且不重叠的集合，记录变化。该脚本不联系远程服务，仅启动指定的本地程序。

```sh
python3 scripts/compare_slaredis_hosted.py --asm "$ASM_REDIS" --llvm "$LLVM_REDIS" \
  --bench "$REDIS_BENCH" --model poll --command GET --server-cpus 1 --client-cpus 2 \
  --out "$W/get-poll"
python3 scripts/compare_slaredis_hosted.py --asm "$ASM_REDIS" --llvm "$LLVM_REDIS" \
  --bench "$REDIS_BENCH" --model default --command GET --server-cpus 0,1,2,3,4,5,6 --client-cpus 8 \
  --out "$W/get-default"
```

若另有独立试验 ELF，增加 `--trial "$TRIAL_REDIS"`，按三臂轮换顺序运行；仅两臂时采用 AB/BA。固定版本客户端；脚本保存产品和客户端 SHA、逐臂 stdout/stderr、CPU、p99 及控制值结果。构建时间、单函数 CPU、服务吞吐不能互换。

## 独立 I/O 诊断，不是验收跑分

在同一命令上加 `--io-diagnostic --rounds 2 --requests 400000`，换一个新输出目录，可用 GET 或 INCR。[16 臂进程计数](perf/asm-get-incr-io-account.csv)。`/proc/PID/io` 的 syscr/syscw 和 rchar/wchar 是进程读写调用数/字节，不是所有系统调用的计数，也不等于磁盘 I/O。全部臂 read_bytes/write_bytes 均为零。

- poll 两后端同命令的字节完全相同，写调用都是 25,001，读调用最多相差 38；GET 读/写 10,800,077 / 3,600,062 字节，INCR 12,400,077 / 3,491,465。对应约 16 个请求/写，读写量解释不了前表的 poll CPU 差。
- 默认模型并不相同：GET 的 ASM/LLVM 分别有 33,585–34,621 / 27,771–31,065 次读；INCR 37,694–41,248 / 31,090–32,476。各臂写调用约 50,000，传输字节近似。此处包含非 socket 的读写，不能断言额外读为重试，也不能将其定为唯一根因。当前环境不准许 ptrace，未取得完整 syscall 分类；没有调整宿主权限或用受追踪耗时替代验收。
