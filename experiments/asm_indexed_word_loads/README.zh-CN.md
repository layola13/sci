# hosted x86-64：缩短已通过边界检查的字长索引取数
本实验从[上一阶段](https://github.com/layola13/sci/commit/e84512c73e24ae5203bafb9af24b9064ecbbff00)的树开始。只通过 `--asm-index-loads=on` 启用，默认关闭；不能和上一阶段的 `--asm-loop-homes=on` 叠加。本实验没有修改运行时、应用、键名与数据结构，也不把 LLVM 用作运行时回退。下列功能与激活证据本身不是性能达标结论。

## 为什么是这个位置
已发布[原应用试点](../asm_loop_frame_homes/README.zh-CN.md)把目标函数栈访问减少，但实际总指令并未随之减少。本次从真实 Redis 的 `sla__idx_probe_view__sret` 普通命中路径出发；四个实际执行的检查后索引块，各有八条指令读取栈中的 index、base，再读数据。未改动比较、越界分支、调用和内存访问次数/顺序。

* 保守形式：原八条缩为六条；加法标志、地址和两个临时寄存器在最后一条数据读取前均与旧实现一致。只处理已建立的私有固定栈帧内、8 字节对齐的字长槽。
* 缩放寻址形式：只有在所有可达后继均证明 RCX、R11 及条件标志在使用前失活时才从八条缩为三条。部分寄存器别名、可能读标志的分支、不可识别指令、未证明的调用/边或预算不足都会退回六条；不假设本地调用保留调用者保存寄存器。不依赖第二个可能改写的窗口证明第一个窗口失活。
* 函数结构、读宽或连续指令形状不符则原样输出。此规则只针对实际 GNU 汇编；不宣称适用于任意机器码或可观察任意指令点寄存器的调试器。

## 构建与独立核验
采用同一冻结 SA、同一 hosted SDK 与模块归档，保留标准构建入口。将下列环境变量和路径替换成自有工作盘上的文件，`OUT` 是新的输出目录；`ZIG`、`SCI` 为项目可用的 Zig 和此树实际构建出的 SCI 路径。
```sh
"$ZIG" test -O ReleaseSafe src/emit_x86/indexed_word_loads.zig
python3 experiments/asm_indexed_word_loads/check_machine.py --zig "$ZIG" --out "$OUT/machine"
"$SCI" build-asm "$SA" --asm-driver=hosted --asm-index-loads=off -o "$OUT/off"
"$SCI" build-asm "$SA" --asm-driver=hosted --asm-index-loads=on -o "$OUT/on"
python3 experiments/asm_indexed_word_loads/check_products.py --old-bin "$OUT/off" --new-bin "$OUT/on" --old-s "$OUT/off.s" --new-s "$OUT/on.s" --target sla__idx_probe_view__sret --out "$OUT/redis-activation.json"
```
nginx 运行同一流程，省略 Redis 专用的 `--target`。运行前按项目的 [hosted 流程](../asm_loop_frame_homes/README.zh-CN.md)设置相同的 `SA_STD_DIR`、`SA_ASM_MODULES_ARCHIVE` 和系统链接器库路径。产品核验不是文本 grep：逐一解释整份汇编的每个变化，再独立反汇编链接产物。编译时输出的相邻 `.s` 文件也必须保留。

| Linux x86-64；同份 SA 与 SDK | 实际改写 | 原 / 新 ELF SHA-256 |
|---|---|---|
| [slaredis 7e63f7d4](https://github.com/layola13/slaredis/commit/7e63f7d40c142ad6119fbc6bb8b91f175e1a628f) | 103 个函数，共 389 处：369 个六条形式、20 个三条形式 | `17aa5f349500c45d665d53889ef74d6d334fba1e2a46b766cb3dd6c9ea5852a6` / `feb7095ad25f9c901187bc7f988686008633a50a5ccc8d1c9a88813280ccfca5` |
| [slanginx 2f9f8e2d](https://github.com/layola13/slanginx/commit/2f9f8e2d75fabd8d469aec1ccbce1f861c42e280) | 7 个函数共 7 处，均六条 | `703402792e162d1d0698a48a8dede64ed60d9fba625754ce05392905731de1ff` / `13eedab1d0d9e47f8e8dfb6c986d8a5177251f5649edce342ac9d62684c325b5` |

默认关闭时，两个应用生成的整份汇编均与各自原来冻结的产物逐字节一致。Redis 目标函数 340→329 指令，1413→1380 B，115→115 个显式栈访问；一处调用与七个返回不变。普通单键探针的两个独立产物各得到 4162 个正确响应，均保留两个 SysV 哨兵和隐藏返回指针。另取 4096 次已命中的完整块计数：在新旧一致的执行轨迹中，四个实际命中位置各执行 4096 次；每次少执行 11 条，共 45056 条。这是由实际控制流和对应指令长度推导，不是硬件 PMU 或每次请求总指令数。

另验三项带名 Zig 测试；生成汇编与 C 在 4096 个正常数组位置比较取值、寄存器与定义的标志。应用候选完成 Redis 的 poll/default × 1/2/默认 carrier × 1/4 客户 12 组合及两种模型的普通 AOF 重启；nginx 通过 32 B 文件、HEAD/404、keepalive 和新连接、实文件日志。尚未据此确认吞吐、完整响应 p99、编译预算或 80% 门槛；不更改发布默认值。

阶段提交刻意保持公共 CLI 帮助文件与上一阶段逐字节一致；实验开关只在本文说明。按此更窄的源树重建 CLI、重新编译两应用的四个产物，并独立核验新旧输出的整份汇编及可执行/静态数据段相同。

后续独立性能裁定与逐轮原始数据：见[阶段结果](RESULT.zh-CN.md)。
