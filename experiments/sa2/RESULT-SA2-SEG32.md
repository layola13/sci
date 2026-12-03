# SA2 第 32 段：内嵌 SA 逃生舱（用户 2026-12-03 亲提「可以 embed sa 汇编、用特殊符号内嵌」，主会话定形）

分支 `sa2`，起点 `6f83f4bd`（第 31 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §97–101、
新验收脚本 / 语料，以及 8 份带全量扫描的旧 accept 脚本的新形态排除项；
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；复跑产生的 `experiments/sa2/util/__pycache__` 已清除，
`harden2/final-check.txt` 的缓存命中波动已还原。

## 0. 结论摘要

1. **恒等下降 / 零新语义**：`@sa:` 块头发射零字节；其后缩进更深的连续行以
   新 `Node.sa_block` 逐字发出，展开器不解析、不替换、不做宏处理，也不进入
   phase-2 所有权跟踪。内嵌 SA 由下游 `sa check` 原生验证，与写在 `.sa`
   文件里无区别。
2. **用户例与端到端全过**：`@take` 的 `@sa:` 版展开与手写 `.sa` oracle
   **逐字节相同**且该 oracle `sa check` ok；混合文件（糖 `@main` 调用内嵌体
   `@take`）build-exe 运行 **退出码 5**。
3. **硬约束守住**：既有 `.sa2` 语料展开逐字节不变——133 份可展开语料的
   v11/v12 逐字节对照零差异，6 份同形拒绝行为不变；`zig test` 与
   `zig build test` 全绿（后者既有失败数不增）。
4. **验收全绿**：展开器单测 **190/190**（178 基线 + 12 新增 `segment32`）；
   17 个 accept 脚本全 0 fail（新 `accept_sa_block.sh` **148/0**）；
   `env -u SA_PLUGIN_DEV zig build test` **394/403 passed、4 skipped、5 failed**
   （第 31 段基线 393/403、4 skipped、6 failed：通过数 +1、失败数 -1）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；三利用率文件 `verify=true`、
   探针 `(32, "")`；全量无新形态对照零差异。
5. **负例两类各一**：空内嵌块、表达式位置 `@sa:`，全部 rc=1、具名错误 +
   源行号。嵌套由构造排除，不另设深度限制。
6. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt，如实报告不凑数。

## 1. 用户例逐字节对照与端到端

改写版 `compare/c07_take.seg32.embed.sa2`：函数签名仍用 SA2 的
`@take(sl: string) -> i64:`，函数体换成 `@sa:` 块，块内是用户手写的 SA
原文（`load Slice_len/Slice_ptr`、`add`、`!sl`、`return` 等）。展开产物与
`compare/c07_take.seg32.pure.sa`（纯手写 SA，`@take(sl: ptr)` + `L_ENTRY:`）
**逐字节相同**（`cmp` 通过），且该纯 SA oracle 自身 `sa check` ok。

混合端到端 `examples/sa_block/mixed.sa2`：`@main` 用第 25/29 段糖写
`sl = "abcd"`、`n = sl.len`，用第 31 段调用糖写 `r = take(sl)`，被调函数
正文完全来自 `@sa:` 块。展开后两种形态各归其位：

```
@take(sl: ptr) -> i64:
L_ENTRY:
    n = load sl+Slice_len as u64
    p = load sl+Slice_ptr as ptr
    r0 = n as i64
    tmp = add r0, 1
    r = tmp
    !sl
    return r

@main() -> i32:
L_ENTRY:
    @const __sa2_str_0 = utf8:"abcd"
    ...
    r = call @take(sl)
    return r
```

`sa check` ok，`sa build-exe` 后运行 **退出码 5**。

## 2. 缩进规范化口径（先核 SA 对前导空白的容忍度）

SA 文本不是缩进敏感的：结构靠标签与分支，不靠缩进。核证方法：把 `@take`
函数体整体用 **8 个空格**缩进后交 `sa check`，结果 `check ok: instructions=9`；
即前导空白在 SA 侧没有语义，规范化只服务于逐字节对拍，不赋予缩进任何语义。

口径：**每条块内行去掉恰好 `@sa:` 块头那么宽的前导空白**，其余字节（含更
深层级的相对缩进、行尾空白）原样保留。块头 4 空格、正文 8 空格时，发射正文
正好落在 4 空格，与手写 SA 一致；块头在第 0 列时宽度为 0，即完全逐字透传。
空行不算「更深缩进行」，因此会结束块，与 §3 的空块判据一致。

另核证 SA 语法事实：SA **不接受**中缀 `r = r0 + 1`（实测 `ForbiddenSyntax` /
`line 6`），手写 SA 必须是三地址 `tmp = add r0, 1`。所以块内写的是已下降好的
SA 指令；作者写中缀时展开器照样逐字透传，由 SA 检查器按其口径拒绝
（`examples/sa_block/verbatim.sa2` 即此性质的展开-only 正例）。

## 3. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| `Node` | 新增 `sa_block: []const u8` 变体 |
| `containsSaToken` | quote/comment-aware 探测 `@sa:`，要求 `@sa` 后紧跟 `:` |
| `collectSaBlock` | 收集连续更深缩进行，按块头宽度 dedent，返回 null 表示空块 |
| `parseBlock` 语句分支 | 紧随第 30 段入口标签判定之后：独占一行的 `@sa:` 开块并吃掉正文；其余位置的 `@sa:` 响亮拒绝 |
| `emitNodes` | `.sa_block` 只做 `appendSlice`，无跟踪、无守卫、无改写 |
| 错误族 | `EmptySaBlock` / `SaBlockNotStatement` |
| `expander_version` | `sa2-expand-v12`（缓存键失效） |
| 测试 | 新增 12 个 `segment32` 单测 |

块头排在入口标签判定之后，因此函数头后的 `@sa:` 会先得到 `L_ENTRY:`，
且 `@sa:` 不是入口标签、也不是可跳过的空行 / 注释，判定行为确定。块内容
从不被送回 `parseBlock`，所以块内再写 `@sa:` 只是普通 SA 文本行，
**嵌套由构造排除**，无需递归深度限制或特殊状态。

## 4. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **190/190**（178 基线 + 12 `segment32`） |
| `env -u SA_PLUGIN_DEV zig build test` | **394/403 passed、4 skipped、5 failed**（第 31 段基线 393/403、4 skipped、6 failed；通过数 +1、失败数 -1） |
| `bash experiments/sa2/accept_sa_block.sh` | **148/0**：逐字节 oracle + 端到端 exit 5 + 零解析正例 + 嵌套排除正例 + 2 负例 + 133 份全量对照 + 6 份同形拒绝 |
| 其余 16 个 accept 脚本 | 6/6、7/7、8/8、8/8、11/11、12/12、14/14、118/0、125/0、129/0、130/0、131/0、135/0、136/0、148/0，全 0 fail |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**（`effective_equal=True`、runtime `(32, "")`） |
| 全量无新形态对照 | 以 `6f83f4bd` 的 v11 展开器为基准：133 份可展开既有 `.sa2` + 6 份同形拒绝件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / `sa build-exe` / `sa run` | 纯 SA oracle ok；混合文件 exit 5 |

`zig build test` 的 5 项失败与第 30/31 段基线同源（wasm archive 缺失、js 后端
形态、`run test` 环境/后端失败、unit-framework 故意失败样本），输入均不经
`src/sa2/expand.zig` 的新路径；失败数较基线还少 1，通过数只增不减。

## 5. 负例清单（均 rc=1、具名错误 + 源行号）

| 负例 | 错误名 |
|---|---|
| 块头后无更深缩进行（空块） | `EmptySaBlock` |
| `r = @sa:`（表达式位置） | `SaBlockNotStatement` |

单元测试另覆盖：逐字节等价、块内不解析（中缀 / `const` 名原样保留）、dedent
保留相对缩进、块内 `@sa:` 透传、注释中的 `@sa:` 非边界、if 语句块内的 `@sa:`、
块内赋值不触发自动 `!`、混合文件、重复展开确定性、块头在第 0 列。

## 6. 既有形态不变与新形态排除

八份带全量扫描的 accept 脚本（`accept_call.sh`、`accept_const.sh`、
`accept_entry_label.sh`、`accept_string.sh`、`accept_string_receiver.sh`、
`accept_struct.sh`、`accept_struct_field.sh`、`accept_vec.sh`）各追加两行新形态
排除项：`examples/sa_block/*` 与 `compare/c07_take.seg32.embed.sa2`。目的是让
这些脚本的「v(N-1)/v(N) 逐字节对照」只覆盖**没有使用本段新形态**的语料，
避免把新逃生舱误计入旧段覆盖率；与第 29/30/31 段做法一致。其余 9 个 accept
脚本未改。

新增的三份新形态 `.sa2` 不进入旧脚本对照集，由新 `accept_sa_block.sh` 单独
验收；纯 SA oracle 是 `.sa` 文件，本就不参与 `.sa2` 扫描。

## 7. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / 28 / 29 / 30 / 31 / **32** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**：`@sa:` 改变的是作者输入形态，不是生成 SA 的协议行；
探底 `.sa2` 语料里没有用逃生舱改写的行，按 §44 纪律不计入分子。未为数字放宽
任何既有边界。

## 8. 失败 / 缺口登记

1. **保留前缀仍全局先检**：`L_SA2_` / `__sa2_` 的全文件检查先于解析，块内不
   豁免；需要在块内写这两类名字时请换普通标识符。既有语料与新增例均不依赖此行为。
2. **空行结束块**：无缩进的空行不算更深缩进行，会结束当前 `@sa:` 块。需要在
   块内留白时请写带缩进的空白行。
3. **不解析即不校验**：块内 SA 的正确性完全交给下游 `sa check`；展开器不会因为
   块内出现中缀、未知指令、未声明名字而提前报错，这是「零新语义」的应有之义，
   不是漏检。
4. **SA 所有权边界不变**：`!` / `transfer` / `return` 与构造期 owned 值等既有
   规则一概不放宽；块内内容更是不参与 phase-2 跟踪，由 SA 原生口径自行判定。
5. **不做跨文件推断**：与第 31 段一致，`@import` 来的函数不登记；本段无已知新失败用例。

## 9. 战略注记（写进本节，不实现）

`@sa:` 块是存量手写 `.sa` 迁入 `.sa2` 的桥：整个函数先原样搬入块中，逐字节
对拍确认迁移无误，再逐段把块内 SA 换成第 20–31 段的糖。`sa2_std` 的迁移按
这条路走——先落地为 `@sa:` 块并通过逐字节对拍，再逐段替换糖面，从而把
「迁移」与「改写语义」彻底解耦。

## 10. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）：未见
`#28844` 单重活独占公告，`HEAVY-RUN.lock` 不存在。本段全程轻活：单文件
`zig build-exe` 探针、`zig test src/sa2/expand.zig` 单模块、单文件 expand /
`sa check` / `sa build-exe` + run、Python 源码扫描（ladder / util/account /
全量对照）。**未**启动 `sa sla check` fresh check 或逐 mod 二分，未触碰
`HEAVY-RUN.lock`；盒上他人进程均非本段启动。`env -u SA_PLUGIN_DEV zig build test`
是全量测试步，按用户指定口径跑了一次。

## 11. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG32.md`（本文件）、
  `experiments/sa2/accept_sa_block.sh`、
  `experiments/sa2/compare/c07_take.seg32.pure.sa`、
  `experiments/sa2/compare/c07_take.seg32.embed.sa2`、
  `experiments/sa2/examples/sa_block/{mixed,verbatim}.sa2`；
  `SA2-DESIGN.md` 新增 §97–101。
- 修改：`src/sa2/expand.zig`；8 份旧 accept 脚本各追加 2 行新形态排除项。
- 未碰：`experiments/asm_exp/RESULT_ALL_DEMOS.md` 既有改动、
  `experiments/sa2/bloat_survey.py`、第 23–31 段原始对照产物、
  `harden2/final-check.txt`（缓存波动已还原）。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；完工即停，等主会话验收。
