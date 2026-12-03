# SA2 第 30 段：函数入口标签默认补入（用户 2026-12-03 亲令「L_ENTRY 这种都不要，默认增加」）

分支 `sa2`，起点 `d868209f`（第 29 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §87–91、
新验收脚本 / 语料，以及三份既有 `.sa2` 语料各补一行显式 `L_ENTRY:`；
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与
`experiments/sa2/bloat_survey.py` 未碰、不纳入提交；Python 复跑产生的
`experiments/sa2/__pycache__` 与 `experiments/sa2/util/__pycache__` 已清除，
`harden2/final-check.txt` 的缓存命中波动已还原。

## 0. 结论摘要

1. **纯结构下降、零新语义**：顶层 `@name(...) -> type:` 函数头之后，若函数体
   首行（跳过空行/注释）不是 `L_<ident>:` 标签，展开器在首行前插入一行裸
   `L_ENTRY:`；展开结果与作者手写 `L_ENTRY:` 的版本**逐字节相同**。
2. **SA 侧口径已核证**：flattener 只要求标签形如 `L_<ident>:`，`L_ENTRY`
   无特权，首个标签即入口；`L_ENTRY` 是 llvm2sa / CLI 库包装器的规范名而非
   强制名。补入名按用户亲令与手写 oracle 取 `L_ENTRY`（§1）。
3. **用户例三块全过**：第 28 段 P 例、第 29 段 string 例与 take 手工/改写配对
   去掉 `L_ENTRY:` 后，展开与已提交 oracle 逐字节相同；build-exe 后运行退出码
   分别 **7 / 5**，与带标签版一致（§2）。
4. **逐字节不变**：213 份既有 `.sa2` 中 v9/v10 展开零差异。动手前只有 3 份语料
   的 4 个函数头缺标签，已在那 3 份源码显式补上 `L_ENTRY:`，使全部语料回到
   「作者已写标签」分支（§6）；无需新增任何 accept 新形态排除项。
5. **验收全绿**：展开器单测 **160/160**（146 基线 + 14 新增 `segment30`）；
   15 个 accept 脚本全 0 fail（新 `accept_entry_label.sh` **125/0**）；
   `env -u SA_PLUGIN_DEV zig build test` **393/403 passed、4 skipped、6 failed**，
   通过数不减、失败数持平；harden1 8/8、harden2 9/9 + runtime `(32, "")`；
   三利用率文件 `verify=true`、探针 `(32, "")`；109 份无新形态 `.sa2` 的
   v9/v10 对照零差异。
6. **负例/边界**：其它名标签 `L_START:` 原样保留、不重复补入且与 v9 逐字节相同；
   空函数体选择**补**（不引入新错误面），依据见 §5。
7. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt，如实报告不凑数。

## 1. SA 侧入口标签要求核证（展开依据）

| 来源 | 事实 |
|---|---|
| `src/flattener/line_classifier.zig:482-497` | 标签行词法：修剪后 `L_` + ≥1 标识符字符 + `:`；`L_ENTRY` 无特权，`L_FOO` / `L_BODY` / `L_START` 均合法，`L_:` / `LOOP:` 非法 |
| `sa check` 实测 | `@main() -> i32:` 后首行 `L_ENTRY:` / `L_FOO:` / `L_BODY:` 均 `check ok`；`MY_START:` / `LOOP:` 报 `ForbiddenSyntax / InvalidSyntax`；完全不写标签的直线函数也 `check ok` |
| `src/llvm2sa/translate.zig:54,73-88` | 同形先例：逐函数体 `need_entry_label = true`，跳过空行，首行不是标签就补 `L_ENTRY:`；首行是标签则 `need_entry_label = false` |
| `src/cli/build_lib.zig:353` | `@export` 包装体固定写 `@export ... -> ty:\nL_ENTRY:\n`，说明 `L_ENTRY` 是规范名 |

**判定**：SA 侧不认特定名——首个标签即入口，标签名只需 `L_<ident>`。因此补入
名按用户亲令与手写 oracle 对齐为 `L_ENTRY`，不臆造「SA 只认 L_ENTRY」的约束。

## 2. 用户三块例子的逐字节对照

块一（第 28 段 P 例）：`compare/c05_field.sugar.sa2` 去掉 `L_ENTRY:` 后展开，
与已提交 `compare/c05_field.sugar.expanded.sa` 逐字节相同（15 行，含头注释）；
`sa check` ok，`sa build-exe` 后运行 **exit=7**。

块二（第 29 段 string 例）：`compare/c07_string.seg29.sugar.sa2` 去掉
`L_ENTRY:` 后展开，与第 25 段已提交的 `compare/c07_string.sugar.expanded.sa`
逐字节相同；`sa check` ok，`sa build-exe` 后运行 **exit=5**。

块三（第 29 段 take 手工/改写配对）：`compare/c07_take.seg29.sugar.sa2`
去掉 `L_ENTRY:` 后展开，与 `compare/c07_take.seg29.hand.expanded.sa` 及
v10 展开的手工版三方逐字节相同。

三块的关键展开行均未被本段触碰：`struct P` 的 `stack_alloc 16` /
`store p+0` / `load p+0`、phase-3 的 `__sa2_e_0 = add x, y`、
`: string` → `: ptr` 擦除与 `load sl+Slice_len` 等全部原样；唯一变化是
作者删去 `L_ENTRY:` 后由展开器补回同一行。

## 3. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| 顶部注释 | 新增 Phase 9 说明，指向 SA2-DESIGN.md §87–91 |
| `isEntryLabelLine` / `isEntryLabelSkippable` | 与 flattener 同口径的 `L_<ident>:` 判定；空行/注释跳过 |
| `parseBlock` | 顶层 `need_entry_label` 状态机：函数头置位；真实体行非标签则插 `.generated = "L_ENTRY:"` 后清位；是标签则直接清位；EOF 仍有标志则末尾补入 |
| `expander_version` | `sa2-expand-v10`（缓存键失效） |
| 测试 | 新增 14 个 `segment30` 单测 |

未碰 `let` / `const` / struct / Vec / string / 表达式层既有规则；插入节点是
裸 `L_ENTRY:`，不进入 `declName` / `!` / `transfer` / `return` 的 phase-2
跟踪，不改变 temps 编号与 `br` 标签分配。

## 4. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **160/160**（146 基线 + 14 `segment30`） |
| `env -u SA_PLUGIN_DEV zig build test` | **393/403 passed、4 skipped、6 failed**（动手前基线 393/403、4 skipped、6 failed；通过数不减、失败数持平） |
| `bash experiments/sa2/accept_entry_label.sh` | **125/0**：3 用户块 + 2 不重复负例 + 空体/多函数边界 + 109 份全量对照 + 6 份同形拒绝 |
| 其余 14 个 accept 脚本 | 7/7、11/11、8/8、8/8、6/6、7/7、12/12、14/14、118/0、129/0、131/0、135/0、130/0、136/0，全 0 fail |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**（`effective_equal=True`、runtime `(32, "")`） |
| 全量无新形态对照 | 以 `d868209f` 的 v9 展开器为基准：109 份可展开既有 `.sa2` + 6 份同形拒绝件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / `sa build-exe` / `sa run` | 三用户块 check ok、run exit 7 / 5；其它名标签与空体样例 check ok |

`zig build test` 的 6 项失败与第 29 段基线相同（wasm archive 缺失、
js 后端形态、`run test` 环境/后端失败、unit-framework 故意失败样本），
输入均不经 `src/sa2/expand.zig` 的新路径。

## 5. 负例与边界

| 形态 | 处理 | 结果 |
|---|---|---|
| 显式 `L_START:`（其它名入口标签） | 原样保留、不补 `L_ENTRY:`；v10 与 v9 逐字节相同 | PASS |
| 显式 `L_ENTRY:` 前有空行/注释 | 不重复补入，输出仅一个 `L_ENTRY:` | PASS |
| 多函数部分有标签部分无 | 逐函数独立判定：2 个补入 + 1 个 `L_BODY:` 保留 | PASS |
| 空函数体（头后即 EOF/下一函数头） | **补**：插入裸 `L_ENTRY:` | PASS |
| `L_SA2_` / `__sa2_` 保留前缀 | 既有 `ReservedPrefix` 边界不变 | 单测 PASS |

**空函数体二选一取「补」**：本段定位是纯插入、零新语义；「拒绝」会新增
错误面并改变既有可展开输入的 rc，与硬约束冲突。补入后 SA 是否接受空函数体
由 `sa check` 在展开后判断，不属展开器职责。

## 6. 既有语料逐字节不变（含 3 份语料的处理）

动手前扫描 213 份 `.sa2`：只有 3 份的 4 个函数头首行不是标签——

| 文件 | 函数头 | 处理 |
|---|---|---|
| `experiments/sa2/harden1/mutex.sa2` | `@__mutex_lock_spin(...)` | 源码显式补 `L_ENTRY:`（+1 行） |
| `experiments/sa2/harden1/once.sa2` | `@__once_wait_ready(...)` | 源码显式补 `L_ENTRY:`（+1 行） |
| `experiments/sa2/harden2/vec.sa2` | `@export sa_vec_new()`、`@export sa_vec_free(...)` | 源码显式补 2 处 `L_ENTRY:`（+2 行） |

这 4 行源码插入使它们回到「作者已写标签」分支：v9 与 v10 对**同一份当前源码**
的展开逐字节相同，全量 213 份 `.sa2` 零差异，无需在任何旧 accept 脚本里追加
新形态排除项。代价如实登记：harden2 的 `vec` 自报 `sa2_lines` 由 1426 变
1428、`save` 由 7 变 5；`effective_equal` 仍 True，runtime 探针不变。
未为凑数回退展开规则，也未把标签算进覆盖率分子。

`experiments/sa2/out/e29-neg-cross_fn_leak.sa2` 的第二个函数由 accept 脚本
每次运行时生成且无标签（属 `out/`，不在全量对照集）：v10 会为其补入
`L_ENTRY:`，但该负例仍按原源行号报 `StringNotLiteralBound`，rc=1，
`accept_string_receiver.sh` 129/0 不受影响。

## 7. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / 28 / 29 / **30** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**。补入的是函数头后的入口标签，不改变探底语料中
可写性糖的展开形态，按 §44 纪律不计分子；未为数字放宽任何既有边界。

## 8. 失败 / 缺口登记

1. **标签词法按 flattener 口径**：`L_<ident>:` 才视为显式入口标签；
   `MY_START:` / `LOOP:` 这类非 `L_` 名在 SA 侧本就非法，本段不透传为入口标签
   （首行若写成它们，会补入 `L_ENTRY:` 再把非法行原样输出，由 `sa check` 拒绝）。
2. **注释跳过口径**：函数头与首标签之间的 `//` / `/*` / `*` / `*/` 行跳过；
   首行是注释而体行是指令时，`L_ENTRY:` 插在注释之后、指令之前，
   与作者把标签写在注释之前的手写版不是同一形态（用户两块例无此形态）。
3. **不做跨函数推断**：入口标签判定只看紧随函数头的首行，不扫描函数体内部；
   嵌套块里的标签不参与判定。
4. **SA 所有权边界**不变；本段不触碰 `!` / `transfer` / `return` 的旧规则。
5. 既有边界（浮点、`EXPAND`、构造期 owned 值等）一概不放宽；本段无已知新失败用例。

## 9. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）：小火车
splice89 fresh check 已于 13:06 广播结束（rc=0，284,054 行全过），盒上无
`#28844` 单重活独占公告，`HEAVY-RUN.lock` 不存在；另有 Sunny 起的
`sa sla test /home/ctyun/g23-probe/q_binkeys3.sla` 在跑。本段全程轻活：
单文件 `zig build-exe` 探针、`zig test src/sa2/expand.zig` 单模块、
单文件 expand / `sa check` / `sa build-exe` + run、Python 源码扫描
（ladder / util/account / 全量对照）。**未**启动 `sa sla check` fresh check
或逐 mod 二分，未触碰 `HEAVY-RUN.lock`；盒上他人进程均非本段启动。
`env -u SA_PLUGIN_DEV zig build test` 是全量测试步，按用户指定口径跑了一次。

## 10. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG30.md`（本文件）、
  `experiments/sa2/accept_entry_label.sh`；
  `SA2-DESIGN.md` 新增 §87–91。
- 修改：`src/sa2/expand.zig`；
  `experiments/sa2/harden1/mutex.sa2`、`experiments/sa2/harden1/once.sa2`、
  `experiments/sa2/harden2/vec.sa2` 各补显式 `L_ENTRY:`（共 4 行）。
- 未碰：`experiments/asm_exp/RESULT_ALL_DEMOS.md` 既有改动、
  `experiments/sa2/bloat_survey.py`、第 23–29 段原始对照产物、
  `harden2/final-check.txt`（缓存波动已还原）。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；完工即停，等主会话验收。
