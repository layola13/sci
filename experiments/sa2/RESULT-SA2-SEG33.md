# SA2 第 33 段：定长缓冲声明 + 下标读写糖（去汇编味普查 B 类第 1 名）

分支 `sa2`，起点 `93b86889`（队列启动时实际 HEAD，第 34 段之后）。**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §107–111、
新验收脚本 / 语料，以及 9 份带全量扫描的旧 accept 脚本的新形态排除项；
未动编译器与 SA 管线其他部分。

本文件同时承担用户 2026-12-03 17:28「ASM 优先」令第一步的**前置卫生登记**：
seg-33 残留已在本段验收收口；seg-35 全树无任何未提交工作（见 §5），原样保留、不提交。

## 0. 结论摘要

1. **纯下降、零新语义**：`buf NAME TYPE LEN [raw]` 发出 `stack_alloc` + 逐槽零
   存储（`raw` 只发分配）；`a[i]` 读/写落到与手写版相同的 `off`/`addr`/`load|store`
   链。元素宽度由声明类型算，越界检查不在本段，运行时/检查器口径不变。
2. **c03/c09 逐字节对拍全过**：两份 `*.seg33.sugar.sa2` 的展开与既有手写
   `*.expanded.sa` **逐字节相同**，`sa check` ok，`sa run` 退出码 15/10 不变。
3. **响亮拒绝全过**：未声明缓冲下标、非缓冲绑定下标，以及缺类型/缺长度、
   非法上下文、复合下标、重定义、不支持类型、协议名冲突共 10 个具名负例 +
   2 个负例文件，均 rc=1、具名错误 + `.sa2` 源行号。
4. **验收全绿**：展开器单测 **210/210**（194 基线 + 16 新增 `segment33`）；
   `accept_buffer_index.sh` **162/0**；17 个旧 accept 脚本全 0 fail；
   `env -u SA_PLUGIN_DEV zig build test` **393/403 passed、4 skipped、6 failed**
   （第 34 段记录 392/403、4 skipped、7 failed：通过 +1、失败 −1，计数只增不减）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；无新形态语料 v12/v13 逐字节
   对照 141 份可展开 + 7 份同形拒绝零差异；梯子 rc=0、覆盖行数不变。
5. **覆盖率梯子零变化**：不向探底语料添加可写性协议行；`covered` 仍为 13,406，
   数值不因本段变化。
6. **编号冲突处置**：第 34 段先提交并占用 §102–106，本段按「续写、沿前段编号
   体例」接 §107–111，不追改第 34 段正文；早先写进代码的 §102–106 引用已校准到
   §107–111（见 §4）。

## 1. 用户例与逐字节证据

| 对照 | 糖版展开 vs 手写 oracle | `sa check` | `sa run` 退出码 |
|---|---|---|---|
| `compare/c03_for_sum.seg33.sugar.sa2` | `cmp` 与 `compare/c03_for_sum.expanded.sa` 逐字节相同 | ok | 15 |
| `compare/c09_memaddr.seg33.sugar.sa2` | `cmp` 与 `compare/c09_memaddr.expanded.sa` 逐字节相同 | ok | 10 |
| `examples/buffer_index/zero_init.sa2` | n/a（新形态） | ok | 4 |
| `examples/buffer_index/variable_index.sa2` | n/a（新形态） | ok | 3 |

c03 的 `buf data i64 5 raw` + 5 次字面量下标写 +
循环内 `v = data[i]`，展开后与手写 `stack_alloc 40` + 5 条 `store` +
`__sa2_e_1 = mul i, 8` / `off = __sa2_e_1` / `addr = ptr_add data, off` /
`v = load addr+0 as i64` 完全一致；c09 为宽度 1，变量下标折成
`addr = ptr_add data, i`，无 `off` 行，与手写版一致。

**作者行数对照（有效行 = 去空行与 `//` 注释）**：

| 文件 | SLA 基线 `.sla` | 手写 SA2 `.sa2` | 第 33 段糖版 | 对 SLA 倍数 |
|---|---|---|---|---|
| c03_for_sum | 8 | 20 | 18 | 糖版 2.25×（手写 2.50×） |
| c09_memaddr | 8 | 18 | 17 | 糖版 2.13×（手写 2.25×） |

c03 省 2 行（声明前的字节数心算 + 循环里三行地址链折成一行下标读）；
c09 省 1 行（宽度 1 的地址链折成一行下标读，声明仍需 `raw` 以逐槽手写初始化）。
第 34 段的行内条件糖版（c03 18 行 / c09 16 行）与本段形状不同：前者省 `more`
寄存器但与本段互斥，本段糖版仍按第 34 段的 `more` 写法对拍，未混用两段形态。

## 2. 响亮拒绝

10 个具名负例（rc=1 + 具名错误 + 行号）与 2 个负例文件：

| 负例 | 具名错误 |
|---|---|
| 未声明读 `x = data[i]` / 未声明写 `data[i] = 1` | `BufUndeclaredReceiver` |
| 寄存器绑定读/写（`data = stack_alloc 40` 后下标） | `BufNotBufferBinding` |
| `buf data` / `buf data i64` | `BufMissingType` / `BufMissingLen` |
| `x = 1 + data[0]` | `BufIndexBadContext` |
| `x = data[0 + 1]` | `BufIndexMalformed` |
| 同作用域重复声明 | `BufRedefinition` |
| `buf data ptr 2` | `BufElemTypeUnsupported` |
| 已有 `off` 寄存器后变量下标 | `BufIndexTempCollision` |

`examples/buffer_index/neg_undeclared.sa2`、`neg_nonbuffer.sa2` 各 rc=1 + 行号。
`buf = alloc 8` 的寄存器名与 `[MACRO]` 指令行逐字保持原样（单测覆盖）。
越界下标**不**检查，与 SA 现状一致。

## 3. 全量回归与门

- `env -u SA_PLUGIN_DEV zig test src/sa2/expand.zig`：**210/210**（新增 16 例
  `segment33`：零初始化、`raw`、字面量/变量下标、c03/c09 逐字节、宽度 1 折叠、
  块作用域遮蔽、各类响亮拒绝、协议名冲突、确定性、scope-exit auto-! 不变）。
- `accept_buffer_index.sh`：**pass=162 fail=0**（2 正例 + 2 逐字节配对 +
  10 具名负例 + 2 负例文件 + 141 对照 + 7 同形拒绝）。
- 17 个旧 accept 脚本（含 `accept_memaddr.sh`、`accept_loop_cond.sh`）全 `RC=0`、
  `fail=0`；新形态排除项仅剔除本段语料，不改各自口径。
- `env -u SA_PLUGIN_DEV zig build test`：**393/403 passed、4 skipped、6 failed**，
  第 34 段记录 392/403、4 skipped、7 failed；失败项仍是 wasm/js matrix 与本环境
  既有 SA 单测，计数只增不减（本段不改发射器以外的管线）。
- harden1 `check.sh`：8/8；harden2 `check.sh`：9/9 + runtime `(32, "")`。
  `final-check.txt` 中 vec 行的缓存命中波动（1426→1428）与本段无关，已还原到 HEAD。
- 三利用率文件 `verify=true`、探针 `(32, "")`；`ladder.py` rc=0，
  覆盖行数 `covered=13,406` 与第 34 段记录相同，不因本段变化。
- 全量无新形态语料 v12（`dc21ef0f`）vs v13 逐字节零差异。
- python 复跑产生的 `experiments/sa2/__pycache__`、`util/__pycache__` 已清除。

## 4. DESIGN 章节与编号说明

`SA2-DESIGN.md` 新增 §107–111：定位、语法与声明纪律、下降规则、负例与边界、
验收/覆盖率/版本与对拍口径。第 34 段先于本段落提交，已占用 §102–106，故本段
接续编号而非抢占；其正文未作任何追改。`src/sa2/expand.zig` 里早先（seg-33 首跑时）
写下的 §102–106 引用已统一校准到 §107–111，错误串里的 § 号随之更新；
`fail()` 输出的错误名与行号格式不变，accept 脚本的负例匹配不受影响（复跑已验证）。

## 5. seg-35 状态登记（前置卫生要求）

对全树（tracked + untracked）检索 `seg35` / `segment 35` / `phase 12` /
参数自动释放相关标记，**未发现任何 seg-35 未提交工作**：无 `expand.zig` 的
auto-! 参数改动、无 `examples/` 语料、无 `accept_*.sh`、无 `RESULT-SA2-SEG35.md`。
`cb-queue/done/35-param-auto-release.FAILED.prompt` 仅存规格，未落地为工作区改动。
因此 seg-35 判为**未成形**，按用户令原样保留（无物可保留）、不提交；本节即为登记。

## 6. 工作区隔离与清树

- 既有残留 `experiments/asm_exp/RESULT_ALL_DEMOS.md`（3,744 行增删的他人/主会话
  改动）与 `experiments/sa2/bloat_survey.py`（278 行，他人/主会话）全程未碰、
  不纳入本段提交。为满足「git status 空才进第二步」，二者以
  `git stash push -u -m 'pre-asm-cleanup: foreign residuals (not seg33/seg35)'`
  原样收进 stash（stash ref 见提交后记录），可随时 `git stash pop` 恢复。
- 其余未提交项全部属 seg-33，均在本段提交内；本段提交后 `git status` 为空。
