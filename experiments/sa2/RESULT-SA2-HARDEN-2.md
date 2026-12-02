# SA2 硬化扫 · 第 2 批（RESULT-SA2-HARDEN-2）

## 0. 范围与结论摘要

- 分支：`sa2`（起点 `515bfcc2`，第 3 期整数表达式收尾提交）；目录 `experiments/sa2/`，本批工作区 `experiments/sa2/harden2/`。
- SA2 仍是**纯文本语法糖**：`.sa2` → 现有 `sa check` / `sa run` 管线，编译器零改动。本批把第 1、2、3 期能力（控制流 / scope-exit auto-`!` / 整数表达式层）全部用上；撞到规则边界即登记，不硬改。
- 只跑本批对拍，**未跑全量测试套件**；未改 `sa_std` 任何源文件（展开产物写到源目录临时文件，校验后删除）。
- **重要口径修正**：任务书要求“第 21 到 50 个含函数体的 `.sa`”，但按第 1 批完全相同的口径盘点，`sa_std/` 285 个手写 `.sa` 中**只有 30 个含函数体**（函数头 `@[export ]name(...) -> T:`；仅 `@import` 的 prelude/shim 不计）。因此第 21–50 与全集相交为 **第 21–30 共 10 个文件**，已于 2026-12-02 全部处理完毕。
- 结果：10 个文件中 **9 个产出 `.sa2` 并通过对拍**（`sa check` 通过 + 有效指令序列逐行一致 + 运行时探针一致）；**1 个登记为边界**（`ts_array`，原文件自身 `sa check` 失败）。**改写后失败名集为空**。
- 体积：10 个文件合计 **19820 → 19753 行，减少 67 行，全批减少率 0.34%**；仅算 9 个成功改写的文件为 **18471 → 18404 行，0.36%**。

---

## 1. 本批清单（按字节从小到大，含函数体的第 21–30 个 `.sa`）

判定与第 1 批一致：文件内出现形如 `@[export ]name(...) -> T:` 的函数头；按字节数升序排列，跳过第 1 批的 20 个。

| # | 本地名 | 字节 | 源文件 | 原 `sa check` | `@main` |
|---|--------|------|--------|---------------|---------|
| 21 | mpsc | 28418 | `sa_std/sync/mpsc.sa` | ok, 420 instr | 无 |
| 22 | linked_list | 30699 | `sa_std/collections/linked_list.sa` | ok, 2668 instr | 无 |
| 23 | ts_array | 31468 | `sa_std/tree_sitter/ts_array.sa` | **UnknownRegister**（见 §3.1） | 无 |
| 24 | hashset | 32135 | `sa_std/collections/hashset/hashset.sa` | ok, 4492 instr | 无 |
| 25 | vec | 37346 | `sa_std/alloc/vec.sa` | ok, 1911 instr | 无 |
| 26 | btree_set | 39266 | `sa_std/collections/btree/btree_set.sa` | ok, 4196 instr | 无 |
| 27 | hashmap | 75070 | `sa_std/collections/hashmap/hashmap.sa` | ok, 3970 instr | 无 |
| 28 | btree_map | 75291 | `sa_std/collections/btree/btree_map.sa` | ok, 3636 instr | 无 |
| 29 | binary_heap | 115007 | `sa_std/collections/heap/binary_heap.sa` | ok, 2957 instr | 无 |
| 30 | vec_deque | 190104 | `sa_std/collections/deque/vec_deque.sa` | ok, 3403 instr | 无 |

注：全部 10 个文件均无 `@main`，无法直接 `sa run`；运行时对拍采用与第 1 批相同的“追加同一 `@main` 探针”办法（见 §5.3）。

---

## 2. 逐文件结论与行数对照

“过” = 产出 `.sa2`、展开成功、展开后 `sa check` 通过，且展开后的有效指令序列与“原文件经同一展开器展开”的基线逐行一致。

| 文件 | 结论 | 原行数 | `.sa2` 行数 | 减少 | 减少率 | 表达式改写 | 结构化块 | 展开后 `sa check` |
|------|------|--------|-------------|------|--------|-----------|----------|-------------------|
| mpsc | 过 | 776 | 772 | 4 | 0.52% | 10 | 4 | ok, 430 instr |
| linked_list | 过 | 1146 | 1142 | 4 | 0.35% | 37 | 4 | ok, 2705 instr |
| ts_array | **边界登记** | 1349 | — | — | — | — | — | 原文件自身失败 |
| hashset | 过 | 1059 | 1058 | 1 | 0.09% | 33 | 1 | ok, 4525 instr |
| vec | 过 | 1433 | 1426 | 7 | 0.49% | 92 | 7 | ok, 2004 instr |
| btree_set | 过 | 1072 | 1071 | 1 | 0.09% | 27 | 1 | ok, 4223 instr |
| hashmap | 过 | 2736 | 2718 | 18 | 0.66% | 119 | 18 | ok, 4090 instr |
| btree_map | 过 | 2320 | 2310 | 10 | 0.43% | 108 | 10 | ok, 3744 instr |
| binary_heap | 过 | 3004 | 3000 | 4 | 0.13% | 36 | 4 | ok, 2993 instr |
| vec_deque | 过 | 4925 | 4907 | 18 | 0.37% | 83 | 18 | ok, 3486 instr |
| **合计（10）** | — | **19820** | **19753** | **67** | **0.34%** | **545** | **67** | — |
| 合计（仅 9 个改写） | — | 18471 | 18404 | 67 | 0.36% | 545 | 67 | — |

说明：

- “表达式改写”是把形如 `x = add a, b` / `x = eq a, b` 的赋值改成 `x = a + b` / `x = a == b`（第 3 期），覆盖 `+ - * / % == != < <= > >=`。这些改写**源行数不变**，但展开器会生成 `__sa2_e_N = <op> a, b` 加 `x = __sa2_e_N` 两条指令，所以展开后的指令数比原文件略增（例如 hashmap 3970 → 4090）。本批减少率按任务书要求只算**源文件行数**。
- “结构化块”是单臂 `if cond { … }`（第 1 期）：把 `br cond -> L_GUARD, L_BODY` 加一个守卫标签块改写为结构化条件，守卫块或位于 body 之前、或位于 body 之后（后一种把守卫块上移，因该标签只有这一个前驱）。每个块净省 1–2 行（去掉 2 个标签 + 1 条 `br`，增加 `if` / `}` 两行）。
- 展开后指令数与行数变化方向相反，是表达式层“源码简洁、展开多一条搬运指令”的固有特征，不是语义变化。

---

## 3. 边界登记

### 3.1 整文件边界（1 个）

| 文件 | 原 `sa check` | 边界原因 |
|------|---------------|----------|
| `ts_array` | `error[UnknownRegister]: register is not declared in the current scope`（另一入口下为 `MemoryLeak`） | 与第 1 批 10 个 `tree_sitter` 文件同类：原文件在验收命令下自身就不通过 `sa check`。本批底线是“展开后 `sa check` 通过”，原文件不过则无法达成；且本批对拍基线（原文件经同一展开器展开）也不通过。未对它做任何“让 check 过”的手工编辑，**未产出 `.sa2`**。另实测该文件有 17 处 T2 菱形，其中多处为共享汇合标签，结构化需复制代码块，亦属边界。 |

### 3.2 本批遇到的结构性边界（未硬改）

以下形态在改写时逐个撞到并停下，未自创语义、未复制代码块、未引入结果槽：

1. **值合并菱形**：`mpsc` 的 `br tail_ok -> L_USED_OK, L_CORRUPT` 两臂分别算出 `used`（`sub tail, head` / `add cap, 0`）再在 `L_CHECK_FULL` 汇合。SA2 无 phi，跨臂传值需手写栈槽；不硬改。
2. **共享汇合标签 / 多前驱**：`ts_array` 多处菱形被其他分支共用同一汇合标签，展开器前置条件（T/F/J 各只有预期前驱）不满足；结构化需复制块。
3. **宏内部与 `%name` 局部名**：9 个改写文件共含大量 `[MACRO]` / `EXPAND`（`binary_heap` 386/404、`vec_deque` 527/516 等）。第 2 期明确不处理宏内 auto-`!`，第 3 期把 `%` 固定为取模运算符、宏局部 `%name` 属边界，宏体原样透传。
4. **反向守卫方向**：`br C -> L_BODY, L_GUARD`（真分支落到 body、假分支返回）需先算 `nC = C == 0` 再 `if nC`；该额外指令不在原文件中，会破坏“有效指令序列逐行一致”的对拍基线，故未改写。
5. **带循环进位值的循环**：`br done -> L_DONE, L_BODY` 中 `done` 在循环头重算、循环体写回栈槽，改成 `while` 需在循环外多算一次条件；同样会改变有效指令序列，未改写。
6. **auto-`!` 可省略点为 0**：逐文件实测，9 个改写文件中没有一条 `!` 行能在删除后由展开器于**同一位置**原样补回。原因是这些 emitter 生成的代码里 eligible 声明（RHS 为 `alloc` / `call`）很少，且其手写 `!` 与参数、标量、`load` 结果的 `!` 混在同一条释放链中；auto-`!` 在 `return` 处按“全作用域声明逆序”补回，无法复现原链的顺序与位置。因此本批 auto-`!` 能力**没有产生删行**，这是一条实测边界结论，而非未尝试。

---

## 4. 失败名集

- **不过（改写后 `sa check` 失败）名集：∅**（空集）。
- **边界登记名集（1）**：`ts_array`。
- **产出 `.sa2` 并通过的名集（9）**：`mpsc`, `linked_list`, `hashset`, `vec`, `btree_set`, `hashmap`, `btree_map`, `binary_heap`, `vec_deque`。

---

## 5. 对拍方法与证据

1. `.sa2` 由原 `.sa` 复制后仅施加 §2 所列改写；文件存于 `experiments/sa2/harden2/*.sa2`。
2. 展开产物写到**源文件所在目录**的临时文件（如 `sa_std/collections/hashmap/hashmap.harden2.sa`），保证相对 `@import` 与原文件解析一致；校验后删除，未污染 `sa_std`。
3. 底线：展开后 `sa check` 通过。9/9 通过；`ts_array` 原文件即失败，登记边界。
4. 强等价证据：把 `.sa2` 展开结果与原 `.sa` 经**同一展开器**的展开结果做“有效指令序列”逐行比对（去掉标签、`br`、`jmp`，并把生成的 `__sa2_e_N` 临时量折叠回源表达式）。9/9 完全一致（`final-check.txt` 中 `effective_equal True`），说明全部算术/比较/释放指令的顺序未被改写改变。
5. 退出码/stdout：本批 10 个文件均无 `@main`。对 `hashmap` 追加同一探针（原文件与 `.sa2` 末尾各追加一份，内容完全相同）：

   ```
   @main() -> i32:
   L_HARDEN2_PROBE:
       cap = call @map_next_capacity(17)
       return cap
   ```

   实测原文件 `exit=32`、stdout 空；展开产物 `exit=32`、stdout 空。**退出码一致、stdout 一致**。

6. 未跑 `zig test` / 全量 acceptance / 全量 demo 扫描；仅本批 9 个改写 + 1 组运行时探针。

---

## 6. 复现

```bash
cd <repo>
experiments/sa2/harden2/check.sh     # 展开 + sa check + 序列比对 + 运行时探针
cat experiments/sa2/harden2/final-check.txt
```

`check.sh` 只处理 `harden2/*.sa2`（本批 9 个），逐个在源目录临时展开、校验、清理，不触碰其他文件。

---

## 7. 仓库状态备注

工作区预先存在他人未提交改动（`experiments/asm_exp/RESULT_ALL_DEMOS.md`、`experiments/sa2/bloat_survey.py`），本次未读取细节、未修改、未加入提交。提交仅含 `experiments/sa2/harden2/` 与本文档。
