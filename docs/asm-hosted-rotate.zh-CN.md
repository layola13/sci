# Hosted x86-64：64 位循环移位

在 [cde20d8a](https://github.com/layola13/sci/commit/cde20d8ad09817d1da3dc56505609519cbc3beeb) 的实际 Redis keyed hash 中，30 处由两次移位、拼接和中间落栈实现的旋转改为 x86-64 基本指令 `rolq`；寄存器保存策略不变，栈帧引用从 249 减到 177。没有替换哈希算法、变更随机种子或去掉检查。

匹配的是 `(x << a) | (x >> b)` 的原机器字语义：同一 64 位输入，a、b 是 1–63 的常数且和为 64，右移必须是逻辑右移，两项结果不逃逸、各只有一次定义和使用。无法证明、窄输入、额外使用、两种输入、动态位数或中间有其他效果时保留旧路径。[选择规则](../src/emit_x86/rotate_idiom.zig)、[独立 C 算术验证入口](../scripts/check_asm_rotate.py)；命名测试与 63 种位数、5 类不合并对照合计 278,528 项独立编译结果正确。

## 真实 TCP，对照不换分母

每格四组三臂：同输入旧 ASM（无符号除法版）、新 ASM、应用自己的 LLVM ReleaseFast；不是原生 Redis。每臂新服务、800 预热、300 万次、50 客户端、P16，相同输入和绑核；[便于逐臂复核的原始数据](perf/asm-rotate-services.csv)。每臂均验证普通 SET/GET/INCR，最后检查命中值或计数 3000800；48/48 完成。p99 是各臂的中位，不等于吞吐结论。

| 模型 / 命令 | 旧 ASM / 新 ASM / LLVM，req/s | 新/旧，新/LLVM | 新比旧更快的配对 | p99，旧 / 新 / LLVM ms |
|---|---:|---:|---:|---:|
| poll GET | 1,232,088 / 1,349,540 / 2,737,338 | +9.5%，49.3% | 4/4 | 1.427 / 1.267 / 0.579 |
| poll INCR | 965,093 / 947,315 / 2,077,288 | −1.8%，45.6% | 2/4 | 1.723 / 1.827 / 0.907 |
| 默认 GET | 429,962 / 417,524 / 609,261 | −2.9%，68.5% | 2/4 | 4.247 / 4.243 / 3.663 |
| 默认 INCR | 377,522 / 389,535 / 555,922 | +3.2%，70.1% | 2/4 | 3.991 / 4.191 / 3.531 |

**只有 poll GET 在本窗四对一致改善**，新/旧为 106.7%、107.2%、103.9%、117.2%。本窗没有一项达到 80% 的总体门槛，不能称 INCR 普遍提速、尾部更稳或与原生打平。保持四个固定 TCP 组合；按 [重跑命令](asm-redis-get-controls.zh-CN.md) 在 `--asm` 传旧版，`--trial` 传本版，`--llvm` 传原应用对照。

## 隔离校验

- 原应用 hash 的旧/新真实叶函数分别摆在模 64 的 0、8、16、24、32、40、48、56 偏移；运行时检查函数地址。每个偏移六对，臂顺序交错，普通 9 字节键，1,048,576 次/臂，以独立 SipHash-1-3 结果作校验。48/48 对新版本更快；各偏移的新/旧中位线程 CPU 耗时比为 0.750–0.812，跨偏移中位 0.771。见 [96 臂原始数据](perf/asm-rotate-equal-offsets.csv)。单函数收益不能普遍外推到 TCP。
- 额外 1,864 个真实产品 hash/有符号解析函数结果与独立参考一致。Redis poll / 默认、nginx 复用 / 新连接，各在载体 1 / 2 / 默认和客户端 1 / 4 的普通功能矩阵 24/24 通过；两种 Redis 模型的 AOF 双进程重启都验证了同一到期时刻、列表顺序、两个小数、5200 字节值和计数。未用 nginx 冒烟替代 HTTP 跑分，未将旧 nginx 速度移作本版本成绩。
- 新 Redis ELF SHA-256 `b576d8e9053999edec93d04d6ac76961555cad5458d01cca923997c8cb4e6073`；nginx `a0030d5667d0dfe97458704a3b14cf9aea305659aecc992fc9d5bb3d4249d1f4`。原始 SA 输入、插件、SDK 和对照见[托管构建说明](asm-hosted-redis-nginx-handoff.zh-CN.md)。

```sh
zig test src/emit_x86/mod.zig -O Debug --test-filter 'hosted rotate requires'
python3 scripts/check_asm_rotate.py --sa "$SA_ASM" --work-dir "$W/rotate"
python3 scripts/check_slaredis_asm_scalar_oracle.py --before-has-homes \
  --before "$OLD/redis.s" --candidate "$NEW/redis.s" --work-dir "$W/rotate-oracle"
```
