# SA2 第 2 期结果（RESULT-SA2-S2）— 作用域出口自动补叹号

## 交付摘要

- 本地分支：`sa2`；本期起点为第 1 期收尾提交 `d0b0542e`。
- SA2 仍是**纯文本语法糖**：`.sa2` → `.sa`，全管线零改动。
- 新增能力：作用域出口自动补 `!`——块结束 / `break` / `continue` / `return`
  都是出口；按**最内层作用域优先 + 各层声明逆序**补；已手写 `!` 或已被 move
  的名字不重复补；**不做 last-use 分析**。
- 铁规遵守：无类型推导、无闭包、无字符串糖、无新语义；未跑全量扫描。
- 验收：`zig test` **15/15**；`accept_s2.sh` **11/11 PASS**；第 1 期 `accept.sh`
  **7/7 未退**。

## 文件清单

| 文件 | 作用 |
|------|------|
| `expand.zig` | 新增 `Scope` / `EmitState`、路径局部 `consumed`、出口补 `!`；单测 9→15 |
| `SA2-DESIGN.md` | 追加 §5–§9：判定规则、move 实测语义、边界清单 |
| `accept_s2.sh` | 第 2 期验收：3 组共 11 项；无全量扫描 |
| `examples/{alloc_basic,reverse_order,manual_coexist,moved_return,branch_release}.{sa,sa2}` | 正例 5 组 |
| `examples/neg_{no_double_bang,moved_return,nested_return,if_two_paths}.sa2` | 负例 4 个 |
| `corpus/{set_try_with_capacity,heap_try_with_capacity}.{sa,sa2}` | 真语料小样 2 组 |
| `out/` | 运行产物（不提交） |

复现：

```bash
cd <repo>
zig test experiments/sa2/expand.zig
experiments/sa2/accept_s2.sh
experiments/sa2/accept.sh        # 第 1 期回归
```

## 规则实现要点

- 作用域栈：`scopes[0]` = 函数体；`if` 的 `then`/`else` 与循环体各压一层；
  循环体带 `is_loop_body` 标记，`break`/`continue` 解栈到最近循环体为止。
- 出口顺序：内层 → 外层；每层内按 `decls` 逆序。
- 路径去重：`consumed` 在 `if` 两臂各持副本，合流取交集；无 `else` 时与
  false 路径取交集；循环出口取进入循环前的状态（可能零次迭代）。
- 插入位置：所有 `!` 放在对应 `jmp` / `return` 之前，`endsWithTerminator`
  仍能正确识别臂末终止指令。
- 可释放声明按 RHS 首 token 判定：`alloc` / `call` 入 `eligible`。

## 验收结果（2026-12-02）

### 组 1：正例对拍（5 组）

| 例子 | `.sa` 手写 `!` | `.sa2` 省略 | 展开 `sa check` | 退出码 orig/exp | stdout | 结果 |
|------|---------------|------------|-----------------|-----------------|--------|------|
| `alloc_basic` | `!p` | `!p` | ok, instructions=7 | 7 / 7 | 一致 | PASS |
| `reverse_order` | `!b`,`!a` | 两者 | ok, instructions=12 | 42 / 42 | 一致 | PASS |
| `manual_coexist` | `!b`(手写),`!a` | 仅 `!a` | ok, instructions=7 | 0 / 0 | 一致 | PASS |
| `moved_return` | `!q`（@mk 的 `p` 被 return） | `!q` | ok, instructions=11 | 13 / 13 | 一致 | PASS |
| `branch_release` | `!p`,`!q` 各臂一个 | 两者 | ok, instructions=16 | 21 / 21 | 一致 | PASS |

`compile_tokens` 随 verdict cache 命中在 14/24/22/32 间波动，只记稳定值 `instructions`。

### 组 2：负例（4 个，逐个写明预期与实测）

| 负例 | 预期 | 实测 | 结果 |
|------|------|------|------|
| `neg_no_double_bang` | `!a` 恰好 1 行（手写已存在，不双补） | `!a` = 1 | PASS |
| `neg_moved_return` | `@mk` 中 `!p` = 0（p 被 return move 走）；`!q` = 1 | `!p` = 0, `!q` = 1 | PASS |
| `neg_nested_return` | `return 7` 前依次为 `!d`, `!i`, `!o`（嵌套循环 return 的多层出口） | `!d,!i,!o,` | PASS |
| `neg_if_two_paths` | `!a` 共 3 行：内层 then/else 各 1 + 函数出口 1（if 分支两条路径都释放） | `!a` = 3 | PASS |

### 组 3：真语料小样（2 组）

从 `sa_std` 各取一个手写 `@export` 小函数，逐字复制到 `corpus/*.sa`；
`.sa2` 省略其中可释放的局部 `call` 结果的 `!`。为使样本能独立 `sa check`
与 `sa run`，被调用方替换为本地同名函数桩、`@main` 为新增调用者（两者在
`.sa` / `.sa2` 中完全一致，不参与差异）。

| 样本 | 来源 | 省略的 `!` | 原 `sa check` | 展开 `sa check` | 退出码 orig/exp | stdout | 结果 |
|------|------|-----------|---------------|-----------------|-----------------|--------|------|
| `set_try_with_capacity` | `sa_std/collections/hashset/hashset.sa:193` | `!set` | ok, 17 instr | ok, 17 instr | 1 / 1 | 一致 | PASS |
| `heap_try_with_capacity` | `sa_std/collections/heap/binary_heap.sa:118` | `!heap` | ok, 17 instr | ok, 17 instr | 1 / 1 | 一致 | PASS |

## 撞到规则边界并处理的记录

以下均经 `sa check` 实测确认，按“停下报告、不自创语义”的原则收敛为词法规则：

1. **`stack_alloc` 不可显式释放**：对 `slot = stack_alloc 8` 自动补 `!slot`
   触发 `StackEscape: stack allocation cannot be released explicitly`。
   收敛：非 `alloc`/`call` RHS 不入 `eligible`。
2. **标量 `!` 在汇合点冲突**：第 1 期 `while_count` 中 `more` 在循环体被
   `!more` 后回边到循环头，触发 `PhiStateConflict`（entry=Untracked,
   back-edge=Consumed）。收敛：标量不入 `eligible`；第 1 期 7 组全部保持 PASS。
3. **`store` / `call` 传参不是 SA 的 move**：实测 `call @f(p)` 与
   `store slot+0, p as ptr` 后 p 仍为 Active，缺 `!p` 报 `MemoryLeak`；只有
   `return p` / `transfer c, p` / 裸 `^p` 真正转移所有权。任务书中“按值传出、
   存进别处”在 SA 没有对应所有权转移机制，故按 SA 实测语义判定，并在
   `SA2-DESIGN.md` §6.4 / §8.3 记录差异。
4. **函数参数**：签名形参不进入作用域声明集合，必须手写 `!`（如真语料样本中
   保留的 `!out_set_slot` / `!cap`）。记为边界，不解析签名。
5. **秘钥/保留前缀等原有边界**：继续沿用第 1 期规则，未改动。

## 单测

`zig test experiments/sa2/expand.zig` → `All 15 tests passed.`
- 原有 9 个（if/else、循环、break/continue、边界拒绝）全部保留并通过；
- 新增 6 个：逆序释放、手写 `!` 不双补、return move 不释放、嵌套 return 多层
  释放、break/continue 各补一次、`stack_alloc` 豁免。

## 本期未做（遵守范围）

- last-use / 活跃变量分析、类型推导、所有权推断。
- 函数签名参数、宏内部自动补 `!`。
- 编译器 / 全管线集成；全量扫描（未运行）。

## 仓库状态备注

工作区预先存在他人未提交改动 `experiments/asm_exp/RESULT_ALL_DEMOS.md`（基准
耗时数字变更）；本次未读取细节、未修改、未加入提交。提交仅含 `experiments/sa2/`。
