# RESULT-SIMD-DIAG — sa_std JSON 结构扫描：SIMD 为何慢于标量（任务 58）

## 0. 口径与证据来源

- 分支：`cb-58-simd-diag`，基线 `95157013`（段 55 的 SIMD scanner + bench harness）。
- **本段没有跑测试套件、没有跑基准、没有跑长构建**；所有性能判断来自代码与发射形态的静态分析。
- 自检只做了两件事，均在 2 分钟内：
  1. `zig ast-check src/runtime/sa_std/json.zig`（通过）；
  2. 对抽取出来的最小复现函数做 `zig build-obj -OReleaseFast -femit-asm`（`/tmp/zvec_min.zig`、`/tmp/zvec_old.zig`、`/tmp/ziter.zig`、`/tmp/ziter_new.zig`），用于对拍"修复前/修复后"的发射指令。**这是单文件发射检查，不是全量构建，也不是测试结果。**
- 引用实测数字：主会话在 25024 给出 `objarr_1m` 12.99(SIMD) vs 14.50(标量) MB/s、`strings_1m` 61.15 vs 92.35 MB/s；段 55 留在树内的 `RESULT-JSON-BENCH.md` 则记录 `objarr_1m` 88.20 vs 96.49、`strings_1m` 924.63 vs 125.79。两组数字的量级、乃至 strings 的方向都不一致。校验和两侧一致、token 流逐字节相同，故这更像是**构建形状/目标特性/机器差异**造成的发射差异，而不是算法或正确性问题。本文的裁定不依赖哪一组数字为准；修复针对的是对发射形状敏感的几处代码。

## 1. 两条路径的代码形态

- 标量：`StructIter(false).next()` 逐字节 `structIsSpecial`，每字节最多 9 次短路比较；遇到字符串由 `structStringEnd(..., false)` 同样逐字节找引号/反斜杠。
- SIMD：`StructIter(true)` 每 16 字节装载一个 `@Vector(16, u8)`，`structSpecialMask`（`json.zig:704`）用 9 次向量比较 + 8 次 OR 生成命中 mask；命中 lane 逐个消费；遇到字符串 `structStringEnd(..., true)` 先用 16 字节标量前缀，再进入向量扫描，并用 `firstStructLane` 取首个命中 lane；字符串结束后 `iter.reset(end + 1)`（`json.zig:872`）重建块状态。

## 2. 假设逐条裁定

### H1 每块调用/初始化开销 —— **部分支持（次要主因）**

- 支持证据：`structSpecialMask`（`json.zig:704-711`）对每 16 字节做 9 次向量比较（`"`, `\`, `{`, `}`, `[`, `]`, `,`, `:`, `<0x20`）再 8 次 OR。最小复现的发射里是 9 条 `vpcmpeqb kN, xmmM, ...`。
- 支持证据：`reset()`（修复前 `json.zig:731-743`）**每次字符串都无条件重载 16 字节并重建整个 mask**，即使 `from` 仍落在当前已装载块内。`structScanInto` 在每个字符串后调用它（`json.zig:872`）。对 `objarr_1m` 这种短字符串密集语料，这是一笔与收益无关的固定开销。
- 支持证据：`structStringEnd`（`json.zig:659-694`）对**每个**字符串先跑最多 16 字节标量前缀（`json.zig:661-669`），短串完全用不到向量；长串里每遇到一个 `\` 就从 `at+2` 重新装载并重建 mask（`json.zig:678-681`），转义密集的 `strings_1m` 会反复付这笔钱。
- 否定面：每 16 字节 9 次向量比较本身摊到每字节不到 1 条指令，不至于单独造成整体落后；真正把它放大的是 H4 的 lane 消费方式。

### H2 SIMD 形是否实际未向量化（发射回退标量）—— **否定"回退标量"，但支持"伪向量化/高延迟 lane 提取"变体**

- 否定回退标量：最小复现的 `-OReleaseFast` 发射里有 `vpcmpeqb`、`vmovdqu8 {k1}`、`vpminub` 等真正的向量/掩码指令；热循环里 `call` 计数为 0（修复前后均为 0），不存在逐 lane 的库函数调用。
- 但旧 `firstStructLane`（修复前 `json.zig:619-623`，`@select` + `@reduce(.Min)`）的发射是一条高延迟链：

  ```
  kmovd    k1, edi
  vpcmpeqd xmm0, xmm0, xmm0
  vmovdqu8 xmm0 {k1}, xmmword ptr [rip + .LCPI0_0]
  vpsrlw   xmm1, xmm0, 8
  vpminub  xmm0, xmm0, xmm1
  vphminposuw xmm0, xmm0      ; 水平 min，单独的长延迟
  vmovd    eax, xmm0
  cmp      al, -1
  mov      ecx, 16
  cmovne   ecx, eax
  movzx    eax, cl
  ```

  约 11 条指令，含一次掩码寄存器往返和一次水平归约。它位于 `structStringEnd` 的每 16 字节循环（`json.zig:678`）与 `structSkipWs`（`json.zig:648`，当前无调用者）上，直接影响长字符串语料。
- 对照：把同一函数改成 `u16` bitmask + `@ctz` 后，最小复现发射只有：

  ```
  or   edi, 65536
  tzcnt eax, edi
  ```

  2 条指令；`@ctz(0)` 返回位宽 16，与旧实现的"空 mask 返回 16"逐位等价。

### H3 边界检查成本 —— **支持（次要主因）**

- 修复前 `next()` 的 `while (self.lane < 16)` 内层循环（`json.zig:748`）发射里每次 lane 检查都带 `cmp r9, 15`；LLVM 没有把 `self.lane` 的上界检查消掉，因为它同时在内层和分支里被自增。
- slice 取 16 字节 `input[self.base..][0..16]`（`json.zig:759`）的前提判断在发射里表现为 `cmp r9, rsi` / `cmp r11, rsi`，属于可接受的块级检查，不是逐字节成本。
- 这些检查本身不大，但它们和 H4 的栈上 lane 数组叠加，放大了每个 token 的固定成本。

### H4 块间进位/状态保存开销 —— **强支持（主因）**

这是最明确的一条。修复前 `StructIter` 把 mask 存成 **`lanes: [16]bool` 栈上数组**，发射证据：

```
vmovups   xmmword ptr [rbp - 64], xmm1
vmovdqu   xmmword ptr [rbp - 39], xmm0
...
cmp       r9, 15
test      byte ptr [rbp + r9 - 39], 1
...
test      byte ptr [rbp + r9 - 38], 1
```

即：每块把向量 mask 溢出到栈，然后**逐 lane 从栈上 load + test + branch + 上界比较**才能取出一个特殊字节。对 `objarr`/`deep` 这类 token 密集语料，几乎每个 token 都要走一遍这条链；而标量路径是直接对寄存器里的字节做比较，没有这次内存往返。这解释了"结构密集时 SIMD 反而慢"。

修复后同一最小复现里 `test byte ptr [rbp...]` 计数为 **0**，lane 消费变成寄存器内的 `kmovd` + `tzcnt`：

```
kmovd r9d, k0
tzcnt r10d, r9d
```

### H5 函数调用边界 —— **否定（不是差异来源）**

- 两条路径都经 `structScanExport`（`json.zig:884` 附近）到 `scanStructOnce`（`json_bench.zig:72-81`），`simd` 是 `comptime` 参数；`scanStructOnce` 的 `if (simd)` 只是在两个静态调用点之间选择，不产生逐块/逐 token 调用。
- 发射证据：修复前后最小复现的热循环里 `call` 计数均为 0，`StructIter.next()` 在 `-OReleaseFast` 下被内联融合。因此调用边界对两条路径是对称的，不是 SIMD 落后的原因。

## 3. 主因排序

1. **H4 块间状态保存**：mask 以 `[16]bool` 栈数组承载，逐 lane load/test/branch + 上界比较；token 越密越吃亏。（`objarr`、`deep` 的主导项）
2. **H2 lane 提取的高延迟链**：`@select`+`@reduce(.Min)` 发射为掩码寄存器往返 + 水平 min，约 11 条指令；可由 2 条指令替代。（`strings` 长串的主导项）
3. **H1 每次字符串的 mask 重建 + 16 字节标量前缀 + 转义处重载**：对短串密集和转义密集语料都是纯额外开销。
4. **H3 边界检查**：叠加在 1/3 之上，量级较小。
5. **H5 函数调用边界**：非差异来源，排除。

## 4. 已实施的修复（仅 SIMD 路径）

改动全部在 `src/runtime/sa_std/json.zig`，标量路径的语句一行未动。

1. 新增 `structMaskBits`（`json.zig:618`）：`@bitCast(@Vector(16,bool), u16)`，bit i == lane i；LLVM 把 bool 向量放在单个 GPR 中，因此是一次寄存器移动。
2. 重写 `firstStructLane`（`json.zig:624`）：改为 `@ctz(structMaskBits(mask))`，空 mask 仍返回 16，语义逐位等价。
3. 重写 `StructIter` 的 SIMD 状态（`json.zig:722-798`）：`lanes: [16]bool` + `lane: usize` 改为 `mask: u16`；`next()` 用 `@ctz` + `mask &= mask -% 1` 消费 lane，去掉栈上数组和逐 lane 上界比较。
4. `reset()`（`json.zig:736`）增加同块快路径：若 `from` 仍落在已装载的 16 字节块内，只做 `mask &= (~0) << skip` 丢掉已消费 lane，不再重载和重建 9 比较 mask；跨块时才重载。尾部标量扫描、块对齐判断、`<0x20` 命中集、字符串跳读与错误返回全部保持原样。
5. 导出与开关不变：`sa_json_scan_scalar` / `sa_json_scan_simd` 两个入口、`scanStructOnce` 的 mode 2/3 选择原样保留。

语义等价要点：`@ctz(0) == 16`，与旧实现空 mask 返回 16 一致；同块快路径只清掉 `from` 之前的 lane，等价于旧实现的 `lane = from - base`；标量路径代码原封不动；token 打包与校验和口径未改。
单文件语义检查通过（`zig ast-check` 与最小复现的 `-OReleaseFast` 类型检查）。

## 5. 未验证事项与已知风险

- **未验证**：差分测试 `task52 SIMD structural scan is byte-identical to the scalar path`、全语料跑分、微基准复测——按分工留给主会话在 25024 执行。
- **未验证**：`u16` bitmask 的 lane 顺序（`bit i == lane i`）在不同目标特性下是否始终成立；发射检查所用工具链为 `/tools/zig/zig` 0.17.1、`-OReleaseFast`。若 25024 使用不同 `-O` 档或目标，`@bitCast` 的优化程度可能不同，但语义与 lane 顺序由语言定义保证。
- 残留成本：`structStringEnd` 的 16 字节标量前缀和转义处的块重载仍在（H1 的一部分未动），因为改动它们会触碰短串/悬空转义的边界语义；若 strings 类语料仍不达标，可作为下一段候选。
- `structSkipWs`（`json.zig:639`）目前无调用者，其 SIMD 分支随 `firstStructLane` 一起受益但未单独验证。
- 段 55 与 25024 数字的方向冲突未在本段复现；修复是按代码/发射证据做出的，效果须由主会话的复测裁定。

## 6. 微基准脚手架

`experiments/asm_exp/json_bench/micro_scan.py`：只取现有 bench runtime 的 mode 2（scan-scalar）与 mode 3（scan-simd），同一语料、固定迭代数，交错重复，输出两种路径的 MB/s、中位 ns 与校验和；加 `--assert-faster` 后，校验和不一致或 SIMD 未更快时以非零码退出。它不测 parse、不测既有 `std.json.Scanner`。本段未运行它超过 2 分钟冒烟，实际跑分由主会话在 25024 执行。
