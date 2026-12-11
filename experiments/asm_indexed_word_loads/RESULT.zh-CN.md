# 阶段裁定：取数指令真实变少，但 Redis 的 80% 门槛没有过

**不采用为默认。** 旧/新 ASM 只差一个默认关闭的发射器实验，LLVM 是两个 SLA 应用各自的同源优化版本，不是原生 Redis/nginx，也没有在 ASM 服务中调用 LLVM。代码见[受测阶段](https://github.com/layola13/sci/commit/4fead79bc2dbf3220f0180053414ad5e99aed8c7)及[构建和真实路径证明](README.zh-CN.md)；不是应用层 patch。吞吐比例均先在每轮内相除，再取中位数，不是两个独立中位数相除。以下为同一 Linux x86-64 机器内交错顺序的一次测试，不是跨主机结论。

## Redis：官方客户端 P16/c50 的峰值和尾延迟
每个 arm 独立启动相同环境的服务进程。poll 服务核 1，客户端核 2；默认服务核 0–6、客户端核 8，不设置 carrier 环境变量。每个 arm 有 800 次预热；普通回复和计数的前后条件全部通过。官方 redis-benchmark 不逐个校验其计时响应的 payload，因此另外做下节的完整响应实验，不能把两种 p99 混在一起。
| 窗口/模式 | 命令 | 原 ASM / 候选 / LLVM req/s（各自中位） | 候选/LLVM（同轮中位；范围） | ≥80% 轮数 | 候选相对原 ASM | 原 / 候选 / LLVM P99 ms |
|---|---|---:|---:|---:|---:|---:|
| 100k/poll | SET | 1,029,258 / 1,266,635 / 2,013,557 | 52.40%（46.0–74.0%） | 0/4 | +9.78% | 1.899 / 1.347 / 0.639 |
| 100k/poll | GET | 1,333,570 / 1,342,826 / 2,040,816 | 63.39%（44.1–81.7%） | 2/4 | +2.05% | 1.439 / 2.219 / 0.451 |
| 100k/poll | INCR | 1,048,529 / 1,081,113 / 1,739,262 | 61.63%（53.8–72.8%） | 0/4 | +3.23% | 1.567 / 1.455 / 0.631 |
| 100k/default | SET | 455,772 / 529,234 / 594,714 | 87.21%（76.2–98.9%） | 2/4 | +19.00% | 4.403 / 2.751 / 3.043 |
| 100k/default | GET | 481,656 / 428,132 / 608,399 | 83.09%（53.9–100.4%） | 2/4 | +3.49% | 4.707 / 4.231 / 3.959 |
| 100k/default | INCR | 467,657 / 524,967 / 719,462 | 72.95%（69.3–95.3%） | 1/4 | +12.32% | 3.383 / 3.823 / 2.243 |
| 1m/poll | GET | 1,204,819 / 1,212,860 / 2,263,024 | 53.27%（41.2–68.5%） | 0/4 | -0.27% | 1.503 / 1.687 / 0.583 |
| 1m/default | INCR | 411,284 / 411,574 / 598,093 | 68.23%（63.6–86.5%） | 1/4 | +0.41% | 4.783 / 3.675 / 2.955 |

所有 96 个 arm 的顺序、请求数、工具 p99、进程 user/system CPU、核与负载都在 [redis-service.csv](redis-service.csv)，`asm/trial/llvm` 即旧/新/LLVM。短窗里默认 SET 和 GET 中位越过 80%，不代表稳定；更不能抵消其他命令失败。独立百万长窗的 GET 和 INCR 相对旧 ASM 只有 −0.27% 和 +0.41%；后端比仅 53.27% 和 68.23%。函数级见证不能换算成整服务吞吐；本次实际轨迹计数为 4096 次，各 4 个命中位置，见 [evidence.json](evidence.json)。

固定每秒 15 万、相同 31 字节命令与 11 字节回复、50 连接 P16 的独立检查，四轮三臂共 240 万条。每个计时止于收到且验证完整 RESP frame；GET 检查实值，INCR 核对返回次序、范围和每个数唯一，绝不把固定供给率当作峰值吞吐。完整回复 p99（旧 ASM/候选/同源 LLVM，ms）为 poll GET **2.268/0.885/2.796**；默认 INCR **5.415/3.900/3.771**。短窗有明显波动，不能据此声称所有尾延迟改善；官方百万 poll GET p99 反而变差。见 [redis-complete.csv](redis-complete.csv)。

## nginx：区分原定时 wrk 和读尽后的整窗
同一固定 32 B 静态文件、默认合并 worker 配置、真实访问日志、服务核 1–6 / 客户核 7–8。常规定时 wrk 2 客户线程、50 个连接、第 4 轮 keepalive 的 LLVM 臂停表附近出现两条 200/0 B 日志；此前仅 10 个 arm 满足严格日志校验。保留失败记录，不把定时 wrk 当作完整通过，亦不能把两条记录归因为 ASM。两个异常的原行号、状态计数、日志哈希见 [evidence.json](evidence.json)。

改用固定完成数、仍是两客户线程、50 个同时连接、每连接只保留一个在途请求的普通网页客户端，逐一核验 HTTP 成功、Content-Length 32 和实际完整正文。最后一个回复校验完才关连接。每个 arm 精确核对实文件日志行（含预热和前后探针），两种模式每个计时请求的 socket 个数亦核验；它是**独立诊断，不是 wrk 峰值**。

| 模式，每 arm 计时量 | 旧 ASM / 候选 / LLVM req/s（各自中位） | 候选/LLVM 配对中位（四轮范围） | p99 ms，旧/候选/LLVM |
|---|---:|---:|---:|
| 50 个持久连接，20 万 | 205780 / 211451 / 204847 | 97.6%（95.7–107.1%） | 0.655 / 0.562 / 0.696 |
| 每请求新建并关闭，2 万 | 80867 / 83887 / 73486 | 114.1%（86.1–129.9%） | 1.257 / 1.278 / 1.204 |

264 万条计时回复与 264 万条计时日志在每个负载分段的数量和正文长度均相符；各 arm 的正常退出意味着每个已发请求均得到了正确完整的 32 B（本 fixture 的日志行内容相同，行数校验不是日志唯一 ID 校验）。换连 p99 比 LLVM 高，不能宣称全面打平。原始 [nginx-drained.csv](nginx-drained.csv) 保留 p50/p95/p99、实收数、实开连接数、每臂压缩前日志哈希、服务器 CPU ticks 和负载。

## 编译成本
两轮 AB/BA、每个状态各 2 次。用相同顺序控制、冻结的 SA 和同一 SDK，实际调用 `build-asm ... --asm-driver=hosted`，包括生成汇编和链接，不包括此前 SLA 前端；“空输出”不是清空 OS/SDK cache。每次核验生成的汇编 SHA。中位 wall：Redis 空输出 6.476→6.573 s、立即重建 6.313→6.264 s，峰值 RSS 约 +5.1%；nginx 空输出 1.331→1.418 s、立即重建 1.381→1.489 s，RSS +2.6% 至 +2.7%。不能声称这项实验降低编译成本。详见 [compile.csv](compile.csv)。

## 复跑
```sh
# 用 README 重建并保留两个 ASM；LLVM 来自同一冻结输入的项目 LLVM 流程。
python3 scripts/compare_slaredis_hosted.py --asm "$OFF" --trial "$ON" --llvm "$LLVM" --bench "$REDIS_BENCH" --model poll --command GET --server-cpus 1 --client-cpus 2 --requests 1000000 --rounds 4 --out "$NEW/poll-get"
cc -O2 -std=c11 -Wall -Wextra -Werror experiments/asm_loop_frame_homes/complete_reply.c -o "$NEW/resp-client"
python3 experiments/asm_loop_frame_homes/check_complete_reply.py --off "$OFF" --on "$ON" --llvm "$LLVM" --client "$NEW/resp-client" --out "$NEW/resp-drained"
cc -O2 -std=c11 -Wall -Wextra -Werror -pthread experiments/asm_indexed_word_loads/nginx_drained.c -o "$NEW/http-client"
python3 experiments/asm_indexed_word_loads/check_nginx_drained.py --off "$NGINX_OFF" --on "$NGINX_ON" --llvm "$NGINX_LLVM" --project "$SLANGINX_SRC" --client "$NEW/http-client" --out "$NEW/http-drained"
python3 experiments/asm_indexed_word_loads/check_compile.py --cli "$SCI" --redis-sa "$REDIS_SA" --nginx-sa "$NGINX_SA" --reference-products "$PRODUCTS" --out "$NEW/builds"
```
`PRODUCTS/{redis,nginx}/{off,on}.s` 是前一阶段整份已核验汇编，`NEW` 是新的工作盘目录。默认 Redis 对应服务核 0,1,2,3,4,5,6、客户核 8；短窗依次替换 SET/GET/INCR，输出目录不得互相复用。Linux x86-64、单机 loopback、一种机器的 SDK 和 worker 配置；不声称其它 OS、硬件或应用已过。计时 ELF 与排除 CLI 帮助文件后重建的 ELF 分别记录：完整文件 SHA 不同（可含文件名等非运行段差异），四份对应的整份汇编、链接代码和已核验静态/初始化段逐字节相同，再跑两种 Redis 模型/重启和 nginx 连接模式均通过。
