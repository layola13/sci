# SA2 第 34 段：while / for 头行内条件表达式（去汇编味普查 B 类第 2 名）

分支 `sa2`，起点 `dc21ef0f`（第 32 段提交，即队列启动时实际 HEAD）。**只本地提交、
不 push**。本段按主会话 2026-12-03 裁定修订 `SA2-DESIGN.md` §1.2 / §1.4 / §0 表格
的旧标注，新增 §102–106，新增配对语料与 `accept_loop_cond.sh`，并在展开器单测里
追加 4 例 `segment34`。未改发射器行为（`expander_version` 仍为 `sa2-expand-v12`），
未动编译器与 SA 管线其他部分。

## 0. 结论摘要

1. **能力已具备，标注过期**：`parseLoop` 自 phase-3（第 19 段）起即把头条件交给
   `expandCondition`，与 `if` 头走同一 `parseExpression` + `evalCondExpr`，表达式类
   完全一致；循环入口发射表达式、体尾 `jmp L_SA2_loop_N_cond` 回到同一标号，
   故每个迭代重算一次。旧标注「条件必须是单个标识符、表达式会被拒绝」与代码
   不符，本段按主会话裁定改写并写明论证。
2. **逐字节对拍全过**：c03/c04/c09 与 while_count/for_sum 五个行内条件版，展开
   与各自新增的同形手写 SA oracle **逐字节相同**；`sa check` 全 ok，`sa run`
   退出码 15/6/10/5/15 全部不变。对应「现 more 手工版」的求值点逐点同形、
   表达式指令逐字节相同（详见 §2 口径说明）。
3. **负例一(三类形态)全过**：`if` 头拒绝的 `sle i, 5` / 复合 `and` 形态，在
   `while` 与 `for` 头同样 rc=1、`BadCondition` + `.sa2` 源行号。
4. **回归全绿**：展开器单测 **194/194**（190 基线 + 4 新增）；17 个既有 accept
   脚本 + 新 `accept_loop_cond.sh`（**145/0**）全 0 fail；`zig build test`
   **392/403 passed、4 skipped、7 failed**（同环境干净基线 390/403、4 skipped、
   8 failed、1 crashed：通过 +2、失败 -1、崩溃清零）；harden1 8/8、harden2 9/9
   + runtime `(32, "")`；三利用率文件 `verify=true`、探针 `(32, "")`；全量无新
   形态 v12/v13 逐字节零差异；梯子 rc=0。
5. **作者行数**：五个文件各省 2 行有效源码（正是入口与体尾两次手工
   `more = <expr>`），有效行数 20→18 / 14→12 / 18→16 / 19→17 / 19→17。

## 1. 裁定与论证（DESIGN §1.2 修订）

原 §1.4 第 1 条写「`<cond>` 必须是单个 SA 标识符……`while slt i, 5 { ... }`
这类表达式会被拒绝（边界：新语义）」；§0 铁规表把条件表达式列为禁止项。

主会话 2026-12-03 裁定覆盖该标注，理由逐字落实在 §1.2 / §102：

- 表达式层落地后 `if` 头行内条件已在册通行——`compare/c02_branch_ternary.sa2`
  的 `if a > 5` 展开为 `__sa2_e_0 = sgt a, 5` + `br`，oracle 在册。
- `while` / `for` 与 `if` 的唯一差别是**回边重算**：`if` 条件只求值一次，
  循环条件每次迭代求值一次。
- 作者现正手工把同一表达式在体尾再写一遍（c03/c04/c09 三个 compare 循环
  文件 + while_count/for_sum 两个 examples 全中），求值点与次数逐点对应，
  故行内条件属纯结构下降，不是新语义。

修订后口径：`if` / `while` / `for` 接受完全相同的条件表达式类；旧的单标识符
写法保持可用、展开逐字节不变；仍拒绝的是表达式文法之外的形态（`if` 拒绝则
`while` / `for` 同样拒绝）。

## 2. 逐字节对拍与求值点对应

### 2.1 配对例（行内条件版 vs 手写 SA oracle）

| 配对 | 源（有效行） | oracle | `sa check` | `sa run` |
|---|---|---|---|---|
| `compare/c03_for_sum.seg34.sugar.sa2` | 20→18 | `compare/c03_for_sum.seg34.hand.sa` | ok | 15 |
| `compare/c04_while_gcd.seg34.sugar.sa2` | 14→12 | `compare/c04_while_gcd.seg34.hand.sa` | ok | 6 |
| `compare/c09_memaddr.seg34.sugar.sa2` | 18→16 | `compare/c09_memaddr.seg34.hand.sa` | ok | 10 |
| `examples/loop_cond/while_count.sa2` | 19→17 | `examples/loop_cond/while_count.sa` | ok | 5 |
| `examples/loop_cond/for_sum.sa2` | 19→17 | `examples/loop_cond/for_sum.sa` | ok | 15 |

五组均经 `cmp` 逐字节相同（含头注释与行尾换行）。旧单标识符版
`c03_for_sum.sa2` / `c04_while_gcd.sa2` / `c09_memaddr.sa2` 的展开与既有
`*.expanded.sa` oracle 亦逐字节相同。

### 2.2 与「现 more 手工版」的逐点对应（以 c03 为例）

| 求值点 | 手工 more 版产生 | 行内条件版产生 | 对应关系 |
|---|---|---|---|
| 入口 | `__sa2_e_0 = slt i, 5` + `more = __sa2_e_0`，`br more` | `L_SA2_loop_0_cond:` 处 `__sa2_e_0 = slt i, 5`，`br __sa2_e_0` | 表达式指令**逐字节相同**；省去冗余寄存器搬运 |
| 体尾/回边 | `__sa2_e_4 = slt i, 5` + `more = __sa2_e_4`，`jmp cond` | `jmp L_SA2_loop_0_cond` 回到同一标号，再算一次 `slt i, 5` | 求值次数、求值点逐点对应 |

**逐字节口径说明**：行内条件版消去了手工 `more` 寄存器及其体尾重复赋值——
这正是本段要消除的重复——因此「与现 more 手工版」是**求值点逐点同形、
表达式指令逐字节相同**，不是整文件字节相同。本次逐字节对拍的对象是为本段
新增的同形手写 SA oracle（`*.seg34.hand.sa` / `examples/loop_cond/*.sa`），
与既有各段的配对口径一致；既有 `.sa2` 与其 oracle 一概不改，全量逐字节不变。
此口径已写入 DESIGN §106，供主会话验收时核定。

## 3. 负例（响亮拒绝，具名错误 + 源行号）

| 负例 | 形态 | 结果 |
|---|---|---|
| `examples/loop_cond/neg_if_rejected.sa2` | `while sle i, 5 {` | rc=1，`BadCondition`，**line 8** |
| 单元测 `segment34: a form the if header rejects…` | `if` / `while` / `for` 各一，同一形态 `sle i, 5` | 三者均 `BadCondition` |
| 单元测（表达式类） | `a > 5 and b < 3` | `if` / `while` / `for` 三者均拒绝 |

`while(` / `for(`、缺 `{` / `}` 仍按既有 `BadLoopLine` / `UnclosedBlock` 边界拒绝。

## 4. 全量回归

- `env -u SA_PLUGIN_DEV zig test src/sa2/expand.zig`：**194/194**（基线 190 + 4 新增
  `segment34`）。
- `env -u SA_PLUGIN_DEV zig build test`：**392/403 passed、4 skipped、7 failed**；
  同环境干净基线（把 seg-33 残留 patch 移出后、本段改动前）为 **390/403 passed、
  4 skipped、8 failed、1 crashed**，通过数 +2、失败数 -1、崩溃清零，满足
  「计数只增不减」。历史第 32 段记录为 394/403、4 skipped、5 failed，本机
  JS/wasm matrix 等既有失败随环境波动，与本段改动无因果关系（本段不改发射行为）。
- accept 脚本：17 个非 seg-33 脚本全 `RC=0`、`fail=0`；新
  `accept_loop_cond.sh` **145/0**（5 正例 + 3 旧版不变 + 1 负例 + 130 比对 + 6 拒绝）。
  seg-33 的 `accept_buffer_index.sh` 属失败段残留、未纳入本段，未运行。
- harden1 `check.sh`：8/8；harden2 `check.sh`：9/9 + runtime `(32, "")`；
  `final-check.txt` 的 vec 缓存命中波动已还原。
- 三利用率文件 `verify=true`、探针 `(32, "")`；`ladder.py` rc=0，本段不向探底
  语料添加可写性协议行，覆盖率数值不因本段变化。
- python 复跑产生的 `experiments/sa2/__pycache__`、`util/__pycache__` 已清除。

## 5. 工作区隔离（seg-33 失败段残留）

队列记录 `done/33-buffer-subscript.FAILED.prompt`：seg-33 未产出提交，其改动
（expand.zig 的 buffer/index 实现、8 份 accept 脚本的排除项、未跟踪的
`accept_buffer_index.sh` / `examples/buffer_index/` / 两份 `.seg33.sugar.sa2`）
留在工作区。本段开工时把这些改动保存为 `/tmp/seg33_expand.patch` 并把
`src/sa2/expand.zig` 复位到 HEAD，因此本段提交**不含 seg-33 的任何代码**；
提交后把该 patch 复原回工作区，供主会话分诊。既有残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md`、`experiments/sa2/bloat_survey.py`
全程未碰、不纳入提交。
