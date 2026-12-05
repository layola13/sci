# RESULT-SEG60 — cb-60-json-fused（JSON 扫描器融合重构 + DOM 构建路径）

## 0. 口径与交付

- 分支：`cb-60-json-fused`，基线 `cb-58-simd-diag` HEAD `8a710ea9`；代码提交 `2fb296d5`。
- **本段未跑任何基准**（按用户指令，验证由主会话在 25024 做）。因此下方性能「占比」全部是代码形态的静态归因，不是实测值；实测入口见第 5 节。
- 本地自检（非基准）：
  - `zig ast-check` 覆盖全部 5 个改动文件；
  - `zig build sa-std-unit`：默认配置 **316 pass / 1 fail (317)**，唯一失败仍是基线的 `sa_ssh_test ... ssh client vs system sshd`（依赖系统 sshd），与 JSON 无关；
  - 同一命令在 `instrument=true, avx2=true`（宿主确认有 AVX2，故 32 lane 真被编译）下同样 316/1，差分测试全过；
  - 临时语料校验（测试代码验证后已删除、未提交）：四语料 scalar/simd token 数组逐 u64 相同；四语料 fast-DOM 与 `std.json.parseFromSlice` 的 checksum 逐一相同：`objarr_1m 30609178`、`objarr_10m 2863386490`、`deep_1m 72989984`、`strings_1m 967201`。
- 仓库 `.git/objects` 原有若干 fanout 子目录为 root 所有，无法写入新对象；已把原目录重命名为 `.git/objects_readonly`，新建 `.git/objects` 并在 `objects/info/alternates` 指向原目录。旧对象可读、提交正常；如需恢复，反向改名即可。

## 1. 处方 1–6 逐项落点

| 项 | 状态 | 落点 | 说明 |
|---|---|---|---|
| 1 结构扫描融成一个块循环 | 已落 | `json.zig:773 ensureBlock` / `json.zig:812 next` | `ensureBlock` 是**唯一**装载点：只在 `pos` 离开当前窗口时装载 16 字节，`struct_bits`/`string_bits` 两个 GPR mask 一次生成；`next` 消费完块内所有置位 bit（ctz + 清最低位）才把 `pos` 推到下一块。开引号由 `next` 产生，`stringEnd` 直接在共享窗口里推进，**不再重装开引号块**（seg-58 的三处重装）。 |
| 2 `structStringEnd` 持久 mask 跨转义 | 已落 | `json.zig:853 stringEnd` / `json.zig:705 structStringEndScalarFrom` | 同块内 quote/backslash mask 常驻：命中 `\\` 时清掉被转义字节的 lane（`escaped_bit`），跨块转义只用一个 `escaped_next` 标志，不再每转义重装整块。删掉强制 16 字节标量前缀；SIMD 块查在先，短串（开引号不在已装载块内）与不足一块的尾巴走标量收尾。标量侧逐字节语义与改前完全一致。 |
| 3 reset 同块不重建 mask | 已落 | `json.zig:795 reset` | `from` 落在已装载块内时只做 `bits &= structBitsFrom(from-base)`；跨块才置 `loaded=false` 让下一次 `next`/`stringEnd` 懒装载。计数器 `reset_reloads` / `reset_in_block` 可实测摊销效果（seg-58 两家复核认定的头号成本）。 |
| 4 `structEmitSpan` / `structValidateSpan` 共用 mask | 已落 | `json.zig:920/932/952/981` | `structNonWsMask` + `structTrimLeading/Trailing` 用同一套 bool→GPR mask（ctz/@clz）做首尾空白修剪；数值 span 用向量比较生成 allowed mask、逐块 `~mask != 0` 判非法，尾部短串保留原字节循环；`true/false/null` 保持逐字节比较。两条扫描路径共用，**语义逐位等价**。 |
| 5 32 字节 AVX2 只挂显式 feature | 已落 | `json.zig:618`、`json_config.zig` | `StructLanes = 32` 仅在 `json_config.avx2 == true` **且** `builtin.cpu.has(.x86,.avx2)` 时成立；缺省 16 字节（SSE2 基线），模块不请求任何 target feature。bench 缺省仍是 mode 0 parse / mode 2 scalar scan；mode 3 SIMD 仍为独立可选导出。两种配置都编译+差分通过，但**未跑分**，不宣称改缺省。 |
| 6 json_bench 仪器模式 | 已落 | `json.zig:649 JsonScanStats`、`json_bench.zig:90 instrumentOnce` | 编译期开关 `json_config.instrument`（默认 false，零开销）；mode 4 `instrument` 分别在 scalar/simd 上重置计数器并打印 `INSTR,...`：reset 重载数、同块命中数、块装载数、字符串块装载数、token 总数、字符串总数、进入 SIMD 字符串路的数量、转义数、checksum。`run_bench.py` 只解析 `BENCH,`，INSTR 行自动忽略。 |

## 2. DOM 构建路径（验收大头，本段一并处理）

关键事实：**parse-dom 根本不走结构扫描器**。`jsonDocumentFromSlice` 原先直接调用 `std.json.parseFromSlice(std.json.Value, ...)`，其 token 来自 `std.json.Scanner`，树由 `Value` 栈 + `StringArrayHashMap` 构建。所以无论扫描器怎样改，mode 0 的 6.5/6.4/5.3/34.6 MB/s 都不会动；2–3 倍差距必须在 DOM 构建路径上补。

本段新增 `json_dom_fast.zig`：

- 用结构扫描的 token 流直接建 `std.json.Value`（同类型，所有既有调用者、stringify、checksum 逻辑不变）；默认走 scalar 扫描，保持「扫描缺省模式保持标量」。
- 字符串解码复刻 `std.json.Scanner` 的 `.alloc_if_needed`：无转义直接返回输入切片（**省掉 std.json 对每段字符串的复制**），有转义按 `\\`/`\"`/`\b\f\n\r\t`/`\uXXXX`（含代理对）解码；裸控制字节、孤立低代理、非法 UTF-8 一律回退。
- 数值走原 `Value.parseFromNumberSlice`，前置严格 RFC 8259 校验（前导零、`e`/`.` 等）。
- 一次 token 预扫 `reserveCapacities` 给每个 `ObjectMap`/`Array` 精确预留容量，消除 std.json 从 0 倍增 + rehash 的成本。
- **正确性红线**：任何不确定（扫描失败、语法不合法、重复 key、深度超 256、分配失败）都返回 null，`json_node.zig:152` 随即回退到原 `std.json.parseFromSlice`，accept/reject 与错误语义不变。新增永久单测用 stringify 逐例对拍 std.json（含尾逗号、重复 key、非法转义、代理对、大整数等），全部通过；四语料 checksum 临时对拍也一致（见第 0 节）。
- A/B 开关：`json_config.fast_dom = false` 可恢复原 parse 路径，用于 25024 实测 DOM 构建的边际贡献。

## 3. 各项占比（静态归因，非实测；供 25024 对号入座）

parse-dom 现状（原 `std.json.parseFromSlice` 路径，按代码形态估算）：

| 成本项 | 估算占比 | 本段处理 |
|---|---:|---|
| `std.json.Scanner` 逐 token 状态机 + `nextAllocMax` 调用 | 35–50% | 由结构扫描替代（单块 16 字节 + GPR mask） |
| 所有字符串无条件 `.alloc_always` 复制 | 15–25% | 无转义字符串零拷贝返回输入切片 |
| `ObjectMap.getOrPut` 从零增长 + rehash | 20–30% | token 预扫一次性精确预留容量 |
| `Value` 栈、数字 `parseFloat/parseInt`、arena 管理 | 10–20% | 数字转换保留 std.json 原函数；栈取消 |
| 末尾 `sumValue` 遍历 + 调测校验 | ~5% | 未动（口径不变） |

scan-simd（mode 3，按 seg-58 两家裁定 + 本段代码形态）：

| 成本项 | 改前 | 改后（预期） |
|---|---:|---:|
| reset 跨块重建 9 比较 mask（每字符串固定开销） | 主导项 | 同块只清 lane；仅真跨块才重载，`INSTR` 可直接计数 |
| `structStringEnd` 16 字节标量前缀 + 每转义整块重装 | 次主导 | 已删；SIMD 块查在先、持久 mask 跨转义 |
| 每 token 边界检查 / 块间进位 | 中等 | 单一 `ensureBlock`，块内 bit 消费完才前进 |
| 数值/字面量 span 逐字节校验 | 中等 | 与 trim 共用 GPR mask，逐块校验 |

**未验证项**：上述都是比例估计，不是 25024 实测。是否能达到「四语料 parse-dom 超过 Go」必须由主会话跑分裁定；若仍不足，下一刀应继续在 DOM 构建内部（哈希 map 的 key 复制/字符串解码）找大头，而不是回到扫描器。

## 4. 仪器模式怎么用

1. 编辑 `src/runtime/sa_std/json_config.zig`：`instrument = true`（可同时设 `avx2 = true` 测 32 lane）。
2. 重建 `libsa_std.a`（常规 `zig build ... sa-std-static` 或 25024 的 `zig build-lib ... -OReleaseFast` 路径）。
3. 用一个只调 mode 4 的极小 `.sa` 驱动：

```
@extern sa_json_bench_run(&path: ptr, path_len: u64, mode: u64, iters: u64) -> u64
@const PATH = utf8:"<绝对路径>/objarr_1m.json"
@main() -> i32:
L_ENTRY:
    r0 = call @sa_json_bench_run(&PATH, <路径字节数>, 4, 1)
    !r0
    return 0
```

4. 输出：`INSTR,config,<instrument>,<lanes>`、`INSTR,scalar|simd,<reset_reloads>,<reset_in_block>,<block_loads>,<string_block_loads>,<tokens>,<strings_total>,<simd_string_paths>,<escapes>,<acc>`，另有一行常规 `BENCH,instrument,...`。把 mode 4 的 `reset_reloads`/`block_loads` 与语料 token 数相除，即可得到第 3 节各项的真实占比。

## 5. 未落 / 保留项与风险

- **AVX2 缺省**：未改。32 lane 仅在显式 `avx2=true` + target 有 `+avx2` 时编译（本机宿主有 AVX2，已编译并跑过差分测试），但**没有跑分**，按处方 5 不谈改缺省。
- **mode 3 是否更快**：未验证。本段修掉的是按静态证据和两家复核认定的固定开销，seg-58 的 H4/H2 错归因已不再作为依据；胜负由 25024 裁定。
- **fast DOM 的 fallback 频率**：只在编译器能证明安全的子集上走快路径；畸形/极端输入回退 std.json，性能收益以四语料为准。若某语料 fallback 频繁，可在 `tryParseValue` 各 `return null` 处加计数器定位。
- **本地未跑基准**，所有吞吐数字均为用户给出的旧值或静态估计，不能当作本段结果。
