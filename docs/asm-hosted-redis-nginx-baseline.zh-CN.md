# hosted ASM / LLVM：第一次同源定量验收

**结论：slanginx 中位吞吐过 80%，没有稳定过线；Redis 六项均未过 80%。** 产品是直接 ASM，分母是该应用自己的 LLVM ReleaseFast，不是原生 Redis/nginx。编译器实现、输入及二进制参见[固定交接](asm-hosted-redis-nginx-handoff.zh-CN.md)，当时公开的 SCI 树为 `f92e194eb6740c9c8ba9f0083b7b10e1555f292c`。这里没有测原生或其他语言。

| 工作负载 | ASM / LLVM req/s（各臂中位数） | 中位吞吐比 | p99 ms，ASM / LLVM |
|---|---:|---:|---:|
| Redis 默认 goroutine SET | 426,986 / 557,627 | 76.6% | 4.715 / 5.571 |
| Redis 默认 goroutine GET | 470,591 / 633,317 | 74.3% | 3.327 / 4.463 |
| Redis 默认 goroutine INCR | 417,684 / 594,320 | 70.3% | 4.215 / 2.667 |
| Redis poll SET | 775,380 / 2,219,512 | 34.9% | 2.415 / 0.719 |
| Redis poll GET | 1,060,207 / 2,243,590 | 47.3% | 1.795 / 0.811 |
| Redis poll INCR | 943,732 / 2,551,680 | 37.0% | 1.791 / 0.595 |
| slanginx 32 B 静态 GET | 178,972 / 212,573 | 84.2% | 10.83 / 41.93 |

[逐臂 CSV：全部 56 个计时值、p99、CPU、错误和日志计数](perf/asm-hosted-redis-nginx-57071469.csv)。每行来自一个真实正常流量窗口；p99 为**各次运行 p99 的中位数**，并非汇总所有请求所得的分位数。

- 同一 Linux x86-64 云机，允许 CPU 0–8，一次一个服务；每工作负载 4 对，交错 AB/BA。Redis 每臂新进程，关闭 AOF/鉴权；验证 SET/GET、递增值，预热 800，计时 100,000。客户端命令 `redis-benchmark -h 127.0.0.1 -p "$PORT" -c 50 -P 16 --csv --precision 3 -n 100000`，随后分别接 `SET benchkey abc`、`GET benchkey`（先写入）或 `INCR benchcount`。INCR 结束值须为 100800，另两项结束值须为 abc。48 个 arm 全部成功；客户端关于不支持 CONFIG 查询的预检提示单列，不是被测命令报错。默认服务 CPU 0–6/实际 9 线程，客户端 8；poll 服务 CPU 1/1 线程，客户端 2。不得把不同模型的绝对吞吐作同资源比较。
- nginx 两臂都用应用的原配置与真实默认 16 workers，只替换回环端口、私有 access log；服务 CPU 1–6，客户端 7–8。先做独立 32 B 字节检查，再用 `wrk -t2 -c50 -d1s --latency` 预热，`wrk -t2 -c50 -d5s --latency` 计时，长连接，唯一的 User-Agent 标签标记阶段。没有 wrk HTTP/socket 错误；真实日志的前后哨兵各一条，无截断或其他标签，各次 timed 日志比客户端完成数多 22–38 条（小于 c50 的在途范围；不是证明逐请求零丢失）。四对吞吐比 73.1%、82.9%、85.3%、105.5%；p99 跨臂波动大（ASM 5.26–63.84，LLVM 1.81–115.06 毫秒），不宣称尾延迟已经改进。
- 独立归因（不混入计时）：每臂 40 万次普通 poll SET，ASM/LLVM 的 read/write 数都是 25,102 / 25,001，字节数也一致；同量 INCR 都是 25,052 / 25,001。该窗服务器 CPU 分别为 SET 0.38 / 0.22 s、INCR 0.50 / 0.23 s。由此排除“这两组请求多发系统调用”这种解释，不能据此认定某个优化能追回全部差距。
- 下一关是每个同源工作负载先达到 80%，再达到 90%，同时不牺牲语义、错误率和尾延迟。之后再做与原生 upstream Redis/nginx 的同功能打平测试；Bun、Go 再后，Rust 最后。
