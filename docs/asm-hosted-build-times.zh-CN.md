# 同源发布构建：Redis 首次更快，不代表热构建或 nginx 更快

Linux 6.18.64 x86-64，CPU 0–8；两臂使用相同 SLA 插件、原生标准库和工作盘，分别启动两个从**同一 SCI 树**构建的 ReleaseFast 驱动。下表是**编译耗时，不是服务器吞吐**。每个应用、后端、条件 3 次，共 24 次构建。构建 ELF 在每臂立即复建后作两种正常功能验证，共 24/24，通过不等价于安全审计或服务性能达标。

| 应用 / 工作条件 | ASM 前端 + 后端；总计中位 (秒) | LLVM 前端 + 后端；总计中位 (秒) | 配对 LLVM 总时间 / ASM 总时间，中位 [最小, 最大] |
|---|---:|---:|---:|
| Redis，新目录、强制前端 | 1.066 + 6.613；7.534 | 1.013 + 14.127；15.044 | **1.94×** [1.81, 2.00] |
| nginx，新目录、强制前端 | 0.420 + 1.424；1.975 | 0.420 + 1.167；1.587 | **0.84×** [0.67, 0.89] |
| Redis，原位立即重建 | 0.751 + 6.218；6.958 | 0.765 + 0.117；1.058 | **0.15×** [0.11, 0.18] |
| nginx，原位立即重建 | 0.213 + 1.407；1.597 | 0.193 + 0.081；0.281 | **0.17×** [0.16, 0.19] |

比值大于 1 才是 ASM 快。总计先把**该次**前后端 wall time 相加再取中位，所以不必等于分项中位相加。Redis 新目录的配对后端倍率为 2.14×；该工作负载符合「首次总构建 1.5–3×」预测，但不能推广。当前两项目原位重建均是 LLVM 更快。重复组保留 LLVM 的 CGU 对象；记录到两臂所有 SA/ELF 修改时间均变化，没有据此断言哪个内部缓存命中。未清 Linux page cache；不计工具链 bootstrap、插件安装、SDK/标准模块预编译、源码归档、哈希或功能验收。未另测仅修改一个源文件的增量情形。

[24 次完整记录](perf/asm-hosted-build-wall.csv)包含采样次序、主机负载、每阶段 wall/user/system、进程树等待返回的 max RSS、输入与最终产品完整 SHA-256。固定顺序为 ASM→LLVM、LLVM→ASM、ASM→LLVM，每轮两个应用顺序也交替；独立于服务及 CPU 诊断计时。UTC 17:50:58–17:52:49 为各次启动时刻，1 分钟 load 0.27–1.21。三个样本不是置信区间。

## 可复测条件

- SCI 为公开 `4df7da0cc81a8e42593791a7786824ce8f70e509` 的等树本地提交 `a726cf71808ef03addf52564af2a8927e0a9ab0a`，tree `d37951345505b86b20a0aa3d5feead6228628d78`。两编译器的动态依赖分别验证为不含/含 LLVM；ASM CLI SHA-256 `cf16d70db7d7ad55155b6a0f9036a3375aef8dad004e92fb19ba2e357fbda0ee`，LLVM CLI `fb39426011eaf84b382a62cdb4d125e6ee9711d5db0b078eceaa63aca7a34e68`。Zig 0.17，LLVM 14，GCC 14.2，binutils 2.44。构建驱动、SDK、依赖与插件的命令见[发布复建说明](asm-hosted-slanginx.zh-CN.md)。
- slaredis `5185d8c923c3a42474d3b64a461487016264328c`，tree `91e18d0b577940dd202f3f5e9cac7ca865a53c26`。slanginx `2f9f8e2d75fabd8d469aec1ccbce1f861c42e280`，tree `374a8b33e6a088d0862f137a3bbec19a2054d8dc`。每个新臂只从各自固定树的跟踪 `src/` 重新提取，不复用源码生成物。SLA 0.1.8 插件 SHA-256 `97bbdee6d6fb0fffb46a51cc9cb4106671aa7fc3f78e740afa9b22c6ea652f11`。两输入各次均为同一个 SA 文件的字节（187,045/42,780 行，完整指纹在 CSV）。
- SDK 原生库 `bc63f4fbed321da17b5452944cfa46500a384fb5bed8642f0adc735fe3f02b64`、ASM 标准模块归档 `b3a4b17b97afd8e9e58bae164b0c2e7f1dec3c6831ec4cbbaf50c8b10a542363`。这不是用 LLVM 应用对象替代 ASM；两种产品独立链接。

下列是单臂步骤。预先把上述工具准备好；用可写工作盘的绝对路径设定 `CASE, APP_REPO, REV, APP, SLIM, LLVM`，其中 APP 是 redis 或 nginx，REV 必须对应上述 tree；为每个应用、轮次、后端提供全新的 CASE。在 PATH 中提供指向上述 LLVM-enabled CLI 的 `sa`（用于共同前端）。按上述次序分别设置 ARM=asm 或 llvm。原实验以单调钟计两个进程、在每次结束后校验 SA 字节；不计脚本、目录和校验开销。

```bash
set -eu
mkdir -p "$CASE"/{project,out,work,cache}
git -C "$APP_REPO" archive "$REV" src | tar -x -C "$CASE/project"
export TMPDIR="$CASE/work" XDG_CACHE_HOME="$CASE/cache" SA_STD_FLATTEN_CACHE_DIR="$CASE/cache/flatten"
unset SA_NO_INCREMENTAL SLA_NO_FRESHNESS_CACHE
for mode in fresh repeat; do
  if [ "$mode" = fresh ]; then export SLA_NO_FRESHNESS_CACHE=1; else unset SLA_NO_FRESHNESS_CACHE; fi
  (cd "$CASE/project" && "$LLVM" sla build src/main.sla --out "$CASE/out/$APP.sa")
  if [ "$ARM" = asm ]; then
    (cd "$CASE/out" && "$SLIM" build-asm "$CASE/out/$APP.sa" --asm-driver=hosted -o "$CASE/out/$APP-app")
  else
    (cd "$CASE/out" && "$LLVM" build-exe "$CASE/out/$APP.sa" --release-fast -o "$CASE/out/$APP-app")
  fi
done
```

在真实 ELF 上按[正常功能矩阵](asm-hosted-redis-nginx-handoff.zh-CN.md)使用 2 carriers、4 clients 跑 Redis poll/default 或 nginx keepalive/churn。不要混入耗时。在固定环境的独立复验中另行直接调用相同 ASM CLI 三次，固定同一绝对 SA、产品名、工作目录、TMPDIR、标准库、环境和选项，每次留存 ELF、汇编、分节摘要和功能结果。[6 次记录](perf/asm-hosted-build-fixed-path.csv)：每个应用三次的汇编、ELF 的 `.text/.rodata/.data` 和 GNU build-id 全同；全 ELF SHA 各异，所有有文件内容的节中只有符号字符串表 `.strtab` 不同。每个独立 ELF 均通过两个正常模式，12/12。不能声称产品逐字节可复现。

三个计时工作目录的最终 `.text` 亦分别相同。Redis 的这组目录与独立固定路径组之间，输入 SA 仍相同，但生成代码存在栈槽位置差别；其中配置、输出名与输入来源路径并非单变量对照，不把差别归因给路径、缓存或随机性。nginx 两个组的 `.text` 相同。结果不替代[部署性能](asm-hosted-frame-store-source.zh-CN.md)。
