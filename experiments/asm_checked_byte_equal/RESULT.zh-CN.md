# 实测裁定：比较循环约减半；Redis 仍未通过同源 80%，不启用

旧 ASM 为 A；候选 ASM 为 B；L 是相同应用、相同冻结 SA 的 LLVM release-fast。B 只在编译器进程显式设置开关时启用，不会选 LLVM 兜底。[编译器检查点](https://github.com/layola13/sci/commit/4f973621302f2cc62fc3c0aa48a7d5a49dfb517b) 与基线差异局限于带双侧检查的字节相等循环。没有改 Redis、slanginx、主分支或默认行为。

## 1. 先分清比较函数和实际服务

正常、相等的 10 字节键，直接调用每次 **33.67 / 20.26 / 8.11 ns**；11 字节 **41.15 / 21.53 / 9.55 ns**；64 字节 **212.55 / 110.29 / 42.07 ns**。10 字节首字节就不同是 **4.95 / 3.36 / 2.19 ns**。从真实产品对象取函数，比较完整返回值；11 种长度、6 种相等/不等/别名形状、32 组合法输入，三臂 792 个计时样本。原始两臂观察另有 528 行。[原始数据](direct.csv)。这是线程 CPU 时间，不能直接换算成网络请求数。LLVM 也是逐字节检查，不是 SIMD。B 的循环仍有更多跳转和内联的终止块；没有硬件计数证据证明剩余差距都来自某种指令或布局。

Redis 在 613 个保留 frame 签名的函数中恰好两个具名实例改变；其余汇编未变。nginx 的完整汇编以及链接后的 .text/.rodata/.data 均未变。两种 ELF 的整体哈希仍可能不同，不能以 build-id 或 SHA 的差异冒领激活。每种真实产物、对象段与测试客户端指纹见 [inputs.json](inputs.json)。

## 2. Redis 峰值容量：同窗三臂，没有一项稳定 4/4 达标

列内顺序为 **A / B / L**。千请求/秒与 p99 为各臂四轮中位；相对值是四个**同轮比值**的中位，不是这三个独立中位相除。short 每臂 10 万，long 每臂 100 万。C=50、P=16、另有 800 个预热请求。poll 服务/客户端分别绑核 1/2；默认模型分别为 0–6/8。服务、并发热身及每一臂的存储后置条件均正常，无缺失计时臂；redis-benchmark 不逐条验证所有定时负载，另见完整回包窗。[96 个原始臂，包括用户/系统 CPU、顺序、负载和哈希](redis-service.csv)。

| 窗 / 模型 / 命令 | 千请求/s A/B/L | B 比 A 吞吐变化 | B/L 中位 [最小,最大]；≥80% 轮数 | p99 ms A/B/L |
|---|---:|---:|---:|---:|
| short poll SET | 1034 / 1081 / 2380 | 6.0% | 41.1% [33.8%, 64.6%]; 0/4 | 1.679 / 1.611 / 0.687 |
| short poll GET | 1035 / 1031 / 2786 | 13.3% | 42.5% [30.4%, 63.3%]; 0/4 | 1.831 / 1.755 / 0.539 |
| short poll INCR | 895 / 959 / 2232 | 14.0% | 43.7% [39.3%, 46.2%]; 0/4 | 2.351 / 1.955 / 1.115 |
| short default SET | 481 / 513 / 685 | 4.3% | 74.9% [70.8%, 80.5%]; 1/4 | 3.099 / 3.323 / 2.607 |
| short default GET | 564 / 421 / 637 | -16.6% | 60.8% [56.0%, 94.1%]; 1/4 | 2.727 / 5.927 / 4.939 |
| short default INCR | 473 / 494 / 649 | 4.4% | 78.9% [64.0%, 92.7%]; 2/4 | 4.023 / 4.143 / 2.467 |
| long poll GET | 1365 / 1423 / 2874 | 4.7% | 51.5% [41.1%, 54.4%]; 0/4 | 1.399 / 1.487 / 0.551 |
| long default INCR | 448 / 461 / 583 | -0.5% | 71.9% [66.7%, 86.6%]; 1/4 | 5.043 / 4.735 / 3.155 |

短窗默认 GET 的 B 相对 A 变差，长窗 poll GET 的峰值 p99 中位也变差，不能只挑叶函数的好看数字。长窗 poll GET 到当轮 L 的 80% 还差约 **250 ns/条**（配对吞吐的墙钟倒数差；不是某个函数的 CPU）。与正常 10–11 字节键只剩约 12 ns/次的对 LLVM 叶函数差相比，继续单抠这个叶不可能作为可信的达标计划。每条真实请求的具体调用次数、系统段与排队须另外对齐；两个口径不能直接相加。

## 3. 完整回复 p99 与 HTTP 独立回归

固定到达率 15 万/s，Redis poll GET 的完整回包 p99（A/B/L）**3.062/2.232/1.999 ms**，默认 INCR **11.884/7.467/5.199 ms**。24 个臂，每臂 10 万条，**240 万个定时回包**逐条验真。此处验证了候选在固定负载的尾部表现，不是峰值吞吐，也不推翻峰值 poll GET 的 p99 反向。[逐臂数据](redis-complete.csv)。

nginx 是它自己的 ASM 和 LLVM，而非上游原生 nginx。相同 32 B 文件、同配置、默认服务模型、写真实访问日志。服务核 1–6，客户端 7–8。drained 客户端分 50 路、双线程，读完每个响应并逐个核对日志；wrk 为 -t2 -c50，1s 预热+3s 测量。B 的应用 .text 不变，A/B 的变动是对本机噪声的现场对照，**不**是该规则的 nginx 收益。

| HTTP 窗 | 千请求/s A/B/L | B/L 配对；≥80% | p99 ms A/B/L | 严格记录合格臂 |
|---|---:|---:|---:|---:|
| drained keepalive | 194.1 / 171.3 / 225.4 | 84.9% [63.2%, 108.3%]; 2/4 | 0.658 / 0.962 / 0.618 | 12/12 |
| drained churn | 74.6 / 73.9 / 75.0 | 97.4% [92.0%, 111.4%]; 4/4 | 1.386 / 1.134 / 1.161 | 12/12 |
| wrk keepalive | 203.4 / 204.3 / 221.2 | 92.3% [82.3%, 96.0%]; 4/4 | 8.300 / 8.030 / 25.250 | 12/12 |
| wrk churn | 69.0 / 70.6 / 65.2 | 严格窗口未通过，不计分 | 3.205 / 1.950 / 3.350 | 1/12 |

drained 两种连接模式合计 **264 万**个 32 B 正文与同数定时访问记录全部匹配。wrk churn 的 12 臂中有 11 臂记录了 0 B 的 HTTP 200 行（热身或定时截断期间），三种产物都出现；不能用它宣称严格容量达标，也不能断定客户端完整收到过短正文。[drained](nginx-drained.csv) · [wrk 原始](nginx-wrk.csv)。

## 4. 构建代价、验收边界与复跑

同一编译器、同一冻结 SA 输入、相同官方 hosted build-asm+链接；每种输出状态每臂两次，AB/BA 交错。空输出目录不是冷 OS 缓存；立即重建也未清宿主/SDK 缓存；不含 SLA 前端。未测这一窗的 LLVM 编译耗时，不能外推总构建升速。墙钟为中位，RSS 为最大值。16 臂汇编字节均与各自参照完全一致。[逐臂构建](compile.csv)。

| 应用/输出状态 | 秒 A/B | 峰值 MiB A/B |
|---|---:|---:|
| redis empty_output | 6.818 / 6.314 | 262.4 / 262.6 |
| redis immediate_rebuild | 6.352 / 6.175 | 262.2 / 262.7 |
| nginx empty_output | 1.358 / 1.324 | 85.5 / 85.6 |
| nginx immediate_rebuild | 1.328 / 1.286 | 85.5 / 85.6 |

正常功能：12 组 Redis 模型 × carrier × client 的精确响应；两个模型的独立 AOF 重启验证 TTL、LRANGE、浮点分值、5200 B 文本与计数值；8 组 nginx 保持连接/新建连接的 GET/HEAD/404 和真实访问日志检查。已记录的峰值吞吐和 p99 **不支持启用**。

复跑：先按[源代码小节](README.md)生成两种真实 ASM 产品，再用同一冻结 SA 的 LLVM release-fast 产品做 L。所有新输出建在工作盘，逐窗串行、不要与构建并发。

* [峰值驱动](../../scripts/compare_slaredis_hosted.py)：`--asm A --trial B --llvm L --bench REDIS_BENCHMARK --model poll --command GET --server-cpus 1 --client-cpus 2 --rounds 4 --requests 1000000 --out NEW`。默认模式改为 `default`、`0,1,2,3,4,5,6`、`8`。短窗另见上表。
* [Redis 完整回包](../asm_loop_frame_homes/check_complete_reply.py)：`--off A --on B --llvm L --client COMPLETE_CLIENT --requests 100000 --rate 150000 --out NEW`。用同目录 complete_reply.c 的已核对客户端。
* [HTTP 完整正文](../asm_indexed_word_loads/check_nginx_drained.py)：`--off A --on B --llvm L --project SLANGINX --client DRAINED_CLIENT --rounds 4 --keepalive-n 200000 --churn-n 20000 --out NEW`。另用 [wrk 窗](check_nginx_wrk.py) 的 `--wrk WRK --rounds 4 --seconds 3` 代替客户端与请求数。不删除真实日志而假装记录一致；生成的原日志仅在 gzip 回读校验后由对应测量器释放。
* [编译预算](check_compile.py)：`--cli SA_SLIM --redis-sa REDIS_SA --nginx-sa NGINX_SA --reference-products DIR --out NEW`；参照目录中 `redis/off.s`、`redis/on.s` 和 nginx 的同名文件应与指纹一致。沿用同一 `SA_STD_DIR`、`SA_ASM_MODULES_ARCHIVE`、库与工作盘上的 `TMPDIR`。
