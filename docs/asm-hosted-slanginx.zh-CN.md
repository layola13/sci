# slanginx：同源 hosted ASM / LLVM 对拍交接（Linux x86-64）

**先验收可运行性，再量性能。** 这里的产品是 SCI 直接输出 x86-64 汇编、走正式 hosted 驱动链接的 ELF。LLVM 只构建对照，不为产品提供应用对象；原生 nginx 也不是本对拍的分母。

## 固定输入

| 项目 | 本次用的版本 / 校验 |
|---|---|
| SCI 代码 | `5fc2756992fc58b22e7e8b682f50eff80743c28c`，tree `dfc71786ca6d9d78959ca8dd2d34b02dd988a1ac`；本地分支 `dot-asm-nginx-hosted-frontend`。若 Git 服务提交元数据不同，须匹配 tree。 |
| slanginx | [公开固定提交](https://github.com/layola13/slanginx/commit/2f9f8e2d75fabd8d469aec1ccbce1f861c42e280)，tree `374a8b33e6a088d0862f137a3bbec19a2054d8dc`。本地等树提交 `4d99a1c65347cc9236ba4e759480d78fe044ac39`。 |
| SLA 前端 | 两臂共用已安装的 sla 0.1.8；实际 .so SHA-256 `97bbdee6d6fb0fffb46a51cc9cb4106671aa7fc3f78e740afa9b22c6ea652f11`。同机可查看 sa_plugin_sla `359ed05fb00ec34867d1aa6ac9bed5cb3fe88e8c`；没有单凭 checkout 推断已安装包的构建来源。 |
| 共同 SA 输入 | 42,780 行，SHA-256 `e68c0489ff75e359b8ecf2bd2bb771de6a29ab1b0504564f5fdba23c71f2fdb5`，不改应用、宏或临时变量名。 |
| 运行时和平台 | Linux x86-64，Zig 0.17.0、GCC 14.2，LLVM-C 14（仅对照）、ICU 74。两臂的原生 `libsa_std.a` 是同一文件（SHA-256 `bc63f4fbed321da17b5452944cfa46500a384fb5bed8642f0adc735fe3f02b64`）；本次直接沿用 d18b4db3 已构建的库，两个代码修复没有修改运行时或标准库源码。 |

本机实物收据（SHA-256）：无 LLVM 的 SCI 驱动 `13d53f6b706d8aef81c1475cb51680b2669e37d7bdeea6b19730f73549229f6e`，同提交新构建的 LLVM 驱动 `52e935054a9c4d74ccec6f2684273c2b9c6bcffcd7ef546a70eb72485f125648`。重新运行前端，与原 SA 逐字节相同。最终 **ASM ELF** 为 `07cc922e564fed6bdc4e1c63e843a83c2328022b76b4e7ffdbefd42f048b946d`；**LLVM ELF** 为 `5788341cd10f1f9b13c4a14cb23b488e0dd97249e8bb215cb021231bdd07b335`。两者都通过下列功能门，性能窗口尚待独立跑。

## 复建（不依赖本机的缓存路径）

前置：正常安装上述版本的 Zig、系统 C 编译器、ICU 开发库和 LLVM 14 开发库；SLA 插件已安装到 `SA_PLUGINS_HOME`。在可写的工作盘上设置以下**绝对路径**：`SCI` 为含代码提交和本交接的 SCI 工作树；`APP` 为上述 slanginx；`W` 为此次专用空目录；`LLVM_INC`、`LLVM_LIB` 是上述 LLVM-C 的 include / lib。若依赖不在系统搜索目录，向以下 Zig 命令补 `--search-prefix "$DEPS"` 并设置相应的 `LIBRARY_PATH`、`LD_LIBRARY_PATH`。不要借用其他项目正在写的输出，不要写入 /tmp。

从 SCI 仓库构建两个驱动。独立、全新的 local cache 保证各自只找出一个结果；这是备用的便携复建方法，不以这些步骤计入应用构建耗时。

```bash
set -eu
mkdir -p "$W"/{tmp,sdk,tools,out}
export TMPDIR="$W/tmp"
(cd "$SCI" && zig build sa-slim-compile -Dllvm=false -Doptimize=ReleaseFast \
    --cache-dir "$W/cache-slim")
(cd "$SCI" && zig build sa-cli-compile -Dllvm=true -Doptimize=ReleaseFast \
    -Dllvm-include-dir="$LLVM_INC" -Dllvm-lib-dir="$LLVM_LIB" -Dllvm-lib-name=LLVM-14 \
    --cache-dir "$W/cache-llvm")
mapfile -t s < <(find "$W/cache-slim/o" -type f -name sa-slim)
mapfile -t l < <(find "$W/cache-llvm/o" -type f -name sa)
test "${#s[@]}" = 1 && test "${#l[@]}" = 1
SA_ASM=${s[0]}; SA_LLVM=${l[0]}

(cd "$SCI" && zig build sa-std-static -Dllvm=false -Doptimize=ReleaseFast \
    --prefix "$W/rt")
cp -a "$SCI/sa_std/." "$W/sdk/"
cp "$W/rt/lib/libsa_std.a" "$W/sdk/libsa_std.a"
export SA_STD_DIR="$W/sdk"
ln -s "$SA_LLVM" "$W/tools/sa"; export PATH="$W/tools:$PATH"
python3 "$SCI/scripts/prep_asm_std_archive.py" --sa "$SA_ASM" --root "$SCI" \
    --out "$W/asm-stdlib" --jobs 4
export SA_ASM_MODULES_ARCHIVE="$W/asm-stdlib/libsa_std_asm_modules.a"
```

期望模块归档为 **289 objects、0 skips**；本次 hosted 模块包 SHA-256 为 `28475208dd4e5215a4c4a0f3370d16ee030452cdc64dd10b3a741e3ac47a8c64`。不要改用供 freestanding 使用的 `libsa_std_asm.a`，不要添加临时应用对象。详见[正式 hosted 链接说明](asm-hosted.md)。独立环境的调试路径/工具链可能改变 ELF 字节；不能用“哈希不同”直接推断语义，也不能据此跳过版本和功能校验。

只跑前端一次，输出给两臂。在受控开发环境中，若已安装插件要求开发模式，可像本次一样明确设置 `SA_PLUGIN_DEV=1`。

```bash
(cd "$APP" && SLA_NO_FRESHNESS_CACHE=1 "$SA_LLVM" sla build src/main.sla \
    --out "$W/out/slanginx.sa")
wc -l "$W/out/slanginx.sa"; sha256sum "$W/out/slanginx.sa" "$SA_ASM" "$SA_LLVM"
"$SA_ASM" build-asm "$W/out/slanginx.sa" --asm-driver=hosted -o "$W/out/slanginx-asm"
"$SA_LLVM" build-exe "$W/out/slanginx.sa" --release-fast -o "$W/out/slanginx-llvm"
sha256sum "$W/out/slanginx-asm" "$W/out/slanginx-llvm"
```

ASM 默认优化档是 `roundtrip`。不要向 `build-asm` 传仅 LLVM 支持的 `--release-fast`，不要把它改成通过 LLVM 下游链接应用代码的命令。

## 入场门及性能窗口

```bash
python3 "$SCI/scripts/check_asm_hosted_layout.py" --sa "$SA_ASM" --work-dir "$W/tmp"
for arm in asm llvm; do
    python3 "$SCI/scripts/check_slanginx_hosted_http.py" --project "$APP" \
        --binary "$W/out/slanginx-$arm" --work-dir "$W/tmp"
    (cd "$APP" && SA_POLICY_ALLOW_ALL=1 python3 tests/log_backpressure.py \
        "$W/out/slanginx-$arm" --work-dir "$W/tmp" --workers 16 --clients 4 --count 8)
done
```

第一项要真实返回 37 和 42。第二项使用仓库默认的 merged/worker 设置，只改回环端口和专有日志；验证真实 32 B 正文、HEAD、404，4 个并发客户端各自的 4 个响应走**同一个 TCP socket**，17 条 access 记录不能缺或重，进程须持续存活。第三项检查 32 个请求和含就绪请求的 33 条完整日志。这里显式使用测试宿主的相同可信策略，不是沙箱安全验收。命令、默认端口和日志位置不应指向线上服务。

性能另跑，使用同一主机、同一 32 B `www/hello.txt`、同一组默认 16 workers、同一真实日志/keepalive 语义、相同 CPU 配额和客户端绑核。每次只启动一臂；从 `$APP` 启动，`SLANGINX_CONFIG` 指向私有副本（只改变回环端口及日志），用相同的显式宿主策略。准备就绪、同样预热后例如：

```bash
wrk -t2 -c50 -d30s --latency "http://127.0.0.1:$PORT/hello.txt"
```

至少 4 对 A/B 交替顺序（AB/BA），保留各次吞吐、p99、请求/状态/连接错误、日志完整性、CPU 时间/RSS、机器负载与绑核、完整命令和哈希。**每个工作负载**以其自身 LLVM 中位吞吐作分母：80% 达标、90% 优秀、100% 打平；p99、语义正确性、错误和资源消耗分开报告，不能用吞吐掩盖退化。构建耗时（冷热缓存、前端、后端、链接）另开窗口。此交接是功能门已过，**没有**由小流量烟测推出任何吞吐等级。

### carrier × 客户端并发：不要混成一个参数

SA 调度器的 carrier、slanginx 的应用 worker、操作系统线程数、客户端连接数是四个不同量。烟测先固定 nginx 原样的 merged/16 workers 和两臂相同的 CPU 掩码。改变 `SA_TASK_CARRIERS` 而不改客户端，或只改客户端；`default` 必须 **unset**，不能人为替换成 16。Linux 自身还有 main/计时线程，所以一 carrier 不是一条 OS 线程。若另测严格单核，再增加独立 lane，仅将服务端 `taskset -c <一个核>`，客户端绑其他核，不要混进同 carrier 的主对照。

固定小流量每臂 12 格 HTTP：1/2/默认 carrier × 1/4 clients × 持久连接/逐次新建。持久连接检查同一个 socket，短连接要求新的 TCP 端点并明确 `Connection: close`。每客户端各 4 个普通响应；含就绪请求，日志恰为 5 或 17 行。Redis 每臂也是 12 格：1/2/默认 carrier × 1/4 clients × 默认 goroutine / 显式 poll；各自私有键的 PING/SET/GET/INCR/RPUSH/LRANGE 均校验具体值。本烟测 AOF/auth 关闭，不替代对应独立验收。

```bash
# 在真实额外运行中设置 REDIS_ASM / REDIS_LLVM（同一 slaredis SA 输入）。
for arm in asm llvm; do
    if test "$arm" = asm; then redis="$REDIS_ASM"; else redis="$REDIS_LLVM"; fi
    for carriers in 1 2 default; do
        if test "$carriers" = default; then unset SA_TASK_CARRIERS; else export SA_TASK_CARRIERS="$carriers"; fi
        for clients in 1 4; do
            for connections in keepalive churn; do
                python3 "$SCI/scripts/check_slanginx_hosted_http.py" --project "$APP" \
                    --binary "$W/out/slanginx-$arm" --work-dir "$W/tmp" \
                    --clients "$clients" --connections "$connections"
            done
            for model in default poll; do
                python3 "$SCI/scripts/check_slaredis_hosted_resp.py" --binary "$redis" \
                    --work-dir "$W/tmp" --clients "$clients" --model "$model"
            done
        done
    done
done
unset SA_TASK_CARRIERS
```

本轮公开 nginx 基线两臂 24/24 格通过；同一 CPU 掩码 0–8，1/2/默认 carrier 下进程实际观察到 3/4/11 条 OS 线程。Redis 已验 LLVM 对照 12/12；单线程 poll 服务在各 carrier 设置下都观察到 1 条 OS 线程，不能按设置宣称它获得了多线程并行。任何候选在启动、连接、状态、返回字节或日志完整性上失败，该格标记“未通过功能门，不得计性能”，不写 0 req/s，更不引用别的版本的 poll 成绩。按同一矩阵另开低/高并发性能窗口；HTTP 的 c50 和 Redis n100000/c50/P16 才能用于既有工作负载的阈值判断。
