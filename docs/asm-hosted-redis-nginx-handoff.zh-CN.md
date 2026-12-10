# 直接 ASM：Redis 与 slanginx 的同源交接（Linux x86-64）

**这是功能入场证，不是吞吐结论。** 两个产品都是默认 roundtrip 优化、正式 hosted 链接的 x86-64 ASM 应用；未使用 LLVM 应用对象、优化降级、外加符号或应用补丁。LLVM ReleaseFast 只作对照。

## 输入与复建

- SCI 代码 `103bdeb120dd6e52f5684049d37edae470079618`，tree `a1f17b4a9742181cdb2da4a97b9e34aa3e8b69b7`；后续测试/文档提交不改编译器。两个驱动均从这套代码构建。
- [slaredis 固定源](https://github.com/layola13/slaredis/commit/5185d8c923c3a42474d3b64a461487016264328c)；其 SA 有 187,045 行，SHA-256 `49e035c55321c4e4dd6507ce7e7263831c6e1481579baa109004f47fa13e27cd`。
- [slanginx 固定源](https://github.com/layola13/slanginx/commit/2f9f8e2d75fabd8d469aec1ccbce1f861c42e280)；其 SA 有 42,780 行，SHA-256 `e68c0489ff75e359b8ecf2bd2bb771de6a29ab1b0504564f5fdba23c71f2fdb5`。
- 两臂共用 SLA 前端 0.1.8（插件文件 SHA-256 `97bbdee6d6fb0fffb46a51cc9cb4106671aa7fc3f78e740afa9b22c6ea652f11`）以及同一份 `libsa_std.a`（`bc63f4fbed321da17b5452944cfa46500a384fb5bed8642f0adc735fe3f02b64`）。Zig 0.17.0、GCC 14.2、ICU 74，LLVM-C 14 只用于对照。
- 依照[构建两个 SCI 驱动和 SDK 的命令](asm-hosted-slanginx.zh-CN.md)配置 `SCI`、`W`、`SA_ASM`、`SA_LLVM`、`SA_STD_DIR`、`SA_ASM_MODULES_ARCHIVE`。使用**本提交**，不要把旧交接中的历史 ASM 归档、驱动或 ELF 当作本版。使用工作盘上的专用目录。托管归档文件名是 **libsa_std_asm_modules.a**；本版构建器报告 289 objects、0 modules skipped；不使用 freestanding 归档。

设置 `REDIS_SRC` 与 `NGINX_SRC` 为上述两个真实 checkout 的绝对路径；`PATH` 上的 `sa` 应是上述 `SA_LLVM`，以供前端插件启动宿主。每个应用只生成一份 SA，两条后端消费同一文件：

```bash
set -eu
mkdir -p "$W/out" "$W/tmp"; export TMPDIR="$W/tmp"
for app in redis nginx; do
    src="$REDIS_SRC"; test "$app" != nginx || src="$NGINX_SRC"
    (cd "$src" && SLA_NO_FRESHNESS_CACHE=1 "$SA_LLVM" sla build src/main.sla --out "$W/out/$app.sa")
    wc -l "$W/out/$app.sa"; sha256sum "$W/out/$app.sa"
    "$SA_ASM" build-asm "$W/out/$app.sa" --asm-driver=hosted -o "$W/out/$app-asm"
    "$SA_LLVM" build-exe "$W/out/$app.sa" --release-fast -o "$W/out/$app-llvm"
    sha256sum "$W/out/$app-asm" "$W/out/$app-llvm"
done
```

本机产品/对照 ELF 的 SHA-256（独立工具链或链接元数据可导致全文件哈希不同）：

| 应用 | 默认优化 ASM | LLVM ReleaseFast |
|---|---|---|
| redis | `145a5b404695ed1b1e7f1a671ee1af72f5ff146930ff8b099c36e4d24a6613e2` | `24b7d6cfc05f238d94666ace18f886d2791e4d93bdd64f81ab62473e1e2b2dcc` |
| nginx | `8778a875a13988ca3ee5915e0631b5264508b62d99f8a24f3c5525c08ce09518` | `5788341cd10f1f9b13c4a14cb23b488e0dd97249e8bb215cb021231bdd07b335` |

## 先验证功能，再在同机计时

每次只启动自有回环服务。两臂功能测试都使用相同的可信宿主策略，不是权限隔离验收。不要带 `python -O`，断言必须运行。以下是最快的入场检查：

```bash
for arm in asm llvm; do
    for model in default poll; do
        SA_TASK_CARRIERS=1 python3 "$SCI/scripts/check_slaredis_hosted_resp.py" --binary "$W/out/redis-$arm" --work-dir "$W/tmp" --model "$model" --clients 4
        SA_TASK_CARRIERS=1 python3 "$SCI/scripts/check_slaredis_hosted_aof.py" --binary "$W/out/redis-$arm" --work-dir "$W/tmp" --model "$model"
    done
    for conn in keepalive churn; do
        SA_TASK_CARRIERS=2 python3 "$SCI/scripts/check_slanginx_hosted_http.py" --project "$NGINX_SRC" --binary "$W/out/nginx-$arm" --work-dir "$W/tmp" --clients 4 --connections "$conn"
    done
done
```

- 原始应用 ASM 功能格：Redis 12/12，默认 goroutine、显式 poll 各 6 格；nginx 12/12，真实复用原连接、每次新连接各 6 格。每组都测 1/2/默认 carrier × 1/4 个独立客户端。nginx 检查 32 B GET、HEAD、404 和 5/17 条准确日志。Linux CPU 允许集 0–8；Redis goroutine/nginx 进程实际线程为 3/4/11，Redis poll 在所有 carrier 配置下观测均为 1。不可把 carrier 开关当成已并行。
- 双后端、双 Redis 模型，5528 B AOF 均可由新进程读回：5200 B 内容逐字节一致，两个精确小数分值、排序、列表顺序、counter=2；绝对过期时间不因重启重置。这里不是断电、坏盘、全命令或长时压力验收。
- 完整计时独立做：Redis `n=100000,c=50,P=16`，至少 SET/GET/INCR，poll 与默认各自对自己的 LLVM；nginx 32 B `wrk -t2 -c50`，两臂同配置、同日志、同长/短连接模型。控制相同 CPU/worker、预热与请求分布，交错 AB/BA，报告每格吞吐中位数及离散、p99、错误、CPU/RSS。每项先按同源 ASM/LLVM 的 80%、90% 两档验收。随后单独与原生 Redis 或原生 nginx 在功能和负载对齐时比较，称为“打平”；100% LLVM 不等于已打平原生。各自报告尾延迟、正确性及资源消耗。

最新实测与逐轮数据见[同源性能记录](asm-hosted-redis-nginx-baseline.zh-CN.md)。
