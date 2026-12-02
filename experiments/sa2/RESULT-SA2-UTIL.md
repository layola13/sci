# SA2 利用率攻坚（RESULT-SA2-UTIL · 第 11 段）

## 0. 范围与结论摘要

- 分支：`sa2`（起点 `759244bd`，第 4 期三元收尾提交）；目录 `experiments/sa2/`。
- 对象：第二批三个大文件 `vec_deque`、`binary_heap`、`hashmap`。原件在 `sa_std/collections/...`，`.sa2` 底稿在 `experiments/sa2/harden2/`，本段结果在 `experiments/sa2/util/<name>.util.sa2`。
- **验收口径本段正式变更**：由第 2 批的“展开后有效指令序列逐行全等”改为**语义等价 = 展开成功 + `sa check` 通过 + 行为探针（退出码与 stdout）一致**。**明确废除展开逐行全等要求**；不再把“折叠后展开多一条 `__sa2_e_N` 搬运”或“结构化重排标签/`jmp`”判为失败。
- 四条强制利用全部施加：①临时链合并 ②结构化 ③省叹号 ④槽位汇合改三元。撞到规则边界即停下并登记，不自创语义、不新增指令名、不跑全量扫描。
- 结果：三个文件全部产出 `.sa2`，展开 + `sa check` 通过，行为探针与原文件一致。合计 **10665 → 10320 行，净减 345 行（3.23%）**；其中本段在硬底稿上再减 **305 行**。
- **改写后失败名集：∅**。边界注册见 §5，逐站点台账见 `experiments/sa2/util/leftovers_<name>.txt`。

---

## 1. 验收口径：从逐行全等到语义等价

| 项 | 第 2 批（旧） | 本段（新） |
|----|--------------|-----------|
| 底线 | 展开后 `sa check` 通过 | 展开后 `sa check` 通过 |
| 强等价 | 有效指令序列（去标签/`br`/`jmp`、折叠 `__sa2_e_N`）逐行全等 | **废除** |
| 运行时 | 仅 hashmap 有探针 | 三文件各有可运行 `@main` 入口，比退出码 + stdout |
| 重排/多搬运 | 只要序列不同即判失败 | 只要 check + 探针一致即接受 |

新口径下接受的代表性变化：结构化把 `L_ENTRY → br → L_A/L_B` 变成 `if` 块（标签与 `jmp` 由展开器重生成）；条件中缀内联使展开多出 `__sa2_e_N`；三元汇合改走 `__sa2_s_N` 栈槽。这些都改变了展开文本，但控制流与可观察行为不变。

证据：`experiments/sa2/util/account.py` 对三个最终 `.sa2` 逐个展开、`sa check`、跑探针；结果见 §4 与 `accounting.json`。

---

## 2. 四条规则的落地方式与池子定义

| 规则 | 本段落地 | 池子（分母）定义 | 已利用（分子）定义 |
|------|----------|------------------|--------------------|
| ①临时链合并 | 定义一次、仅一次作操作数的寄存器折进赋值右值/条件的中缀表达式；含调用的仅在相邻且中间只有 `!` 时折 | 原件中“单定义 + 单操作数使用”的寄存器数（脚本静态判定） | 最终 `.sa2` 相对原件净消除的单次寄存器数（含折进嵌套表达式、折进结构化条件、折进三元条件） |
| ②结构化 | 相邻双终止臂→`if/else`；单臂→`if`；反向单臂→`if … == 0`；菱形→`if/else`；回边→`while`；非相邻大块用**缩进保留内部标签**包进 `if/while`（SA 接受缩进标签，实测） | 原件中 if/if-else/循环形态的标签块数（`if_single + if_diamond + loop_heads`，沿用第 7 段普查器） | 最终 `.sa2` 中的 `if`/`while`/`for` 结构化块数 |
| ③省叹号 | 第 2 期 eligible（`x = alloc/call …`）的 `!x`，凡删除后展开能由展开器在原出口补回且 check + 探针通过者一律省略 | 原件中 eligible 的 `!x` 行数 | 最终 `.sa2` 中已消失的 eligible `!x` 行数 |
| ④三元 | 两臂各 `store` 同一栈槽不同值、汇合后取槽的菱形改 `v = c ? a : b` + 一次 `store` | 原件中的槽位汇合菱形数 | 最终 `.sa2` 中三元赋值数 |

> 脚本：`util/analyze.py`（静态池子与站点）、`util/rewrite.py`（逐候选改写 + 单个候选 verify 后才接受）、`util/account.py`（验收 + 计数 + 台账）。每次候选都实际展开并跑 `sa check` + 探针，失败候选自动拒绝并进台账。

---

## 3. 逐文件体积对照

| 文件 | 原行数 | harden2 底稿 | 最终 `.sa2` 行数 | 本段净减 | 相对原件净减率 |
|------|--------|-------------|------------------|----------|----------------|
| hashmap | 2736 | 2718 | 2482 | 236 | **9.28%**（254 行） |
| binary_heap | 3004 | 3000 | 2968 | 32 | **1.20%**（36 行） |
| vec_deque | 4925 | 4907 | 4870 | 37 | **1.12%**（55 行） |
| **合计** | **10665** | **10625** | **10320** | **305** | **3.23%**（345 行） |

说明：本段净减主要来自省叹号（hashmap 50、binary_heap 5、vec_deque 14 行）与结构化（去掉标签 + `br`/`jmp`）；三元每处省约 6 行；`while` 改造需在体尾补一条纯条件重算行，故部分循环净省为 0 或负。

---

## 4. 逐文件四类糖利用率

### 4.1 hashmap

| 糖 | 已利用 | 可利用总数 | 利用率 | 说明 |
|----|--------|-----------|--------|------|
| ①临时链合并 | 23 | 293 | 7.85% | 绝大多数单用临时量的消费者是 `xor/shr/and/ptr_add/load/store`，SA2 表达式层无对应运算符；含 `call` 的临时量中间夹有释放/存储，求值顺序不可保证 |
| ②结构化 | 40 | 50 | **80.00%** | 18 个相邻块直接结构化 + 4 个大块缩进包裹；余下为共享汇合标签、宏 `%name`、循环进位条件 |
| ③省叹号 | 50 | 51 | **98.04%** | 唯一残留 `sa_map_try_with_capacity:377` 不在可验证出口 |
| ④三元 | 2 | 2 | **100%** | `map_table_probe:95`、`map_table_probe_str:2202` 的 wrap/cont 双槽存储改三元 |

行为探针：`@main → call @map_next_capacity(17)`，原文件与展开产物均 **exit=32、stdout 空**（沿用第二批探针）。展开后 `sa check ok, instructions=...`。

### 4.2 binary_heap

| 糖 | 已利用 | 可利用总数 | 利用率 | 说明 |
|----|--------|-----------|--------|------|
| ①临时链合并 | 7 | 87 | 8.05% | `uge/urem/xor/shr/load/ptr_add` 消费者无法折进表达式；2 处相邻链已折 |
| ②结构化 | 18 | 28 | 64.29% | 12 个相邻块 + 2 个循环；余下为共享汇合、`L_SORT_*`/`L_APPEND_*` 多前驱 |
| ③省叹号 | 5 | 7 | 71.43% | 残留 `sa_binary_heap_try_with_capacity:120`、`sa_binary_heap_into_sorted_vec:745` |
| ④三元 | 0 | 0 | — | 无槽位汇合菱形；槽均为循环进位累加器 |

行为探针：`@main → call @binary_heap_next_capacity(17)`，两侧 **exit=32、stdout 空**。

### 4.3 vec_deque

| 糖 | 已利用 | 可利用总数 | 利用率 | 说明 |
|----|--------|-----------|--------|------|
| ①临时链合并 | 8 | 230 | 3.48% | 宏体密集（516 个 EXPAND），`urem/xor/and/shr/load/store` 消费者占绝大多数；3 处相邻链已折 |
| ②结构化 | 33 | 39 | 84.62% | 10 个相邻块 + 5 个循环；余下为 `L_DEQUE_REALLOC_*` 共享汇合与进位条件 |
| ③省叹号 | 14 | 14 | **100%** | 全部 eligible 叹号已省 |
| ④三元 | 0 | 0 | — | 无槽位汇合菱形 |

行为探针：`@main → call @vec_deque_next_capacity(17)`，两侧 **exit=32、stdout 空**。

---

## 5. 用不掉的池子：逐类卡点

逐站点台账（规则 / 函数 / 行号 / 卡点）在 `experiments/sa2/util/leftovers_<name>.txt`。台账的 R1/R4 条目覆盖原件**全部**候选站点（含已消除者，逐条给出卡点或“形状可折”），R2 条目覆盖最终文件中**全部**剩余 `br` 站点；下表“残留”按 §4 的净口径（池子 − 已利用）计：

| 文件 | ①临时链残留 | ②结构化残留 | ③叹号残留 | ④槽位残留 |
|------|-------------|-------------|-----------|-----------|
| hashmap | 270（台账 182 消费者运算不在表达式集 / 12 含调用求值顺序 / 99 形状可折但验证失败） | 10（台账 30 个剩余 `br`：共享汇合、非相邻臂、进位条件） | 1 | 0（台账 13 个循环进位槽） |
| binary_heap | 80（台账 56 运算不在表达式集 / 31 形状可折但验证失败） | 10（台账 19 个剩余 `br`） | 2 | 0（台账 1 个循环进位槽） |
| vec_deque | 222（台账 161 / 8 含调用求值顺序 / 61 形状可折但验证失败） | 6（台账 16 个剩余 `br`） | 0 | 0（台账 7 个循环进位槽） |

**卡点按规则逐条说明：**

- **卡①（临时链合并）**
  - 消费者是 `and/xor/shr/ptr_add/bitcast/zext/load/store/call 实参`：SA2 表达式层只映射 `+ - * / %` 与六种比较（第 3 期 §12），不为这些指令造名字——铁规“选错指令只能响亮报错不许静默”。例：`hashmap map_hash_ptr_seed:17-27` 的 `xor/shr` 链，`vec_deque sa_vec_deque_get:509-512`。
  - 含 `call` 的定义与消费者之间夹有 `!`/`store`/`br`：求值顺序不可保证，按任务规则 1“仅在求值顺序不变时折”停下。例：`hashmap map_hash_ptr:11`（`hash = call …` 后 `!key` 再 `return hash`）、`vec_deque sa_vec_deque_try_front_mut_ptr:620`。
  - 形状可折但折叠后展开 `sa check` 失败或探针不一致：按铁规保留原 SA。例：`hashmap map_table_probe:50`（条件为 `cap == 0`，但其所在标签块结构化后汇合状态冲突）。
- **卡②（结构化）**
  - 共享汇合标签 / 多前驱：展开器前置条件（各臂单一前驱）不满足，需复制代码块——第 2 批已登记的边界。例：`vec_deque vec_deque_realloc:145,160`、`hashmap map_rehash:214,232`。
  - 宏局部 `%name` 标签：`[MACRO]` 体原样透传，不结构化。例：hashmap 的 `__map_retain_%out_len` 系列 `br`。
  - 循环进位条件：条件寄存器在循环头重算、体尾写回栈槽，`while` 需在循环外多算一次，折叠后会改变可观察行为或触发 `PhiStateConflict`，拒绝。例：`hashmap map_next_capacity:179`。
- **卡③（省叹号）**
  - eligible 叹号所在路径不是展开器可补回的出口（不在 `return`/结构化臂末/break/continue 位置），或删除后 `sa check` 失败。例：`hashmap sa_map_try_with_capacity:377`、`binary_heap sa_binary_heap_try_with_capacity:120`。
- **卡④（三元）**
  - 三文件的栈槽绝大多数是**循环进位累加器**（循环头 `load`、体尾 `store`、下一次迭代再 `load`），没有“两臂各存一次、单一汇合后取一次”的菱形；三元只要求命中臂求值且槽在分支前分配、汇合后取一次，循环进位槽不满足，按第 4 期 §21 边界停下。例：`hashmap map_table_probe:46,47`、`vec_deque vec_deque_realloc:153`、`binary_heap sa_binary_heap_into_sorted_vec:722`。
  - 宏内 `%name` 槽同属透传边界。

---

## 6. 行为探针与验收复现

```bash
cd <repo>
# 静态池子 / 台账
python3 experiments/sa2/util/analyze.py sa_std/collections/hashmap/hashmap.sa ...
# 改写（逐候选 verify 后才接受）
python3 experiments/sa2/util/rewrite.py all hashmap experiments/sa2/util/hashmap.util.sa2
python3 experiments/sa2/util/rewrite.py all binary_heap experiments/sa2/util/binary_heap.util.sa2
python3 experiments/sa2/util/rewrite.py all vec_deque experiments/sa2/util/vec_deque.util.sa2
# 语义等价验收 + 计数 + 台账
python3 experiments/sa2/util/account.py
cat experiments/sa2/util/accounting.json
```

`account.py` 对三个最终 `.sa2`：在原文件所在目录临时展开 → `sa check` → 把同一 `@main` 探针分别追加到原文件与展开产物 → `sa run` 比 `(exit, stdout)`；三文件均 **exit=32、stdout 空、两侧一致**。`rewrite.py` 与 `account.py` 只写 `experiments/sa2/util/` 与源目录临时文件（校验后删除），不污染 `sa_std`。

未跑 `zig test`、全量 acceptance 或全量 demo 扫描——本段按任务要求只做三文件的展开 + check + 探针。

---

## 7. 仓库状态备注

- 工作区预先存在他人未提交改动：`experiments/asm_exp/RESULT_ALL_DEMOS.md`、`experiments/sa2/bloat_survey.py`——本次未读取细节、未修改、未加入提交。
- 本段提交仅含：`experiments/sa2/util/`（工具、最终 `.sa2`、台账、计数）、本文档。
- 新增文件清单：`util/analyze.py`、`util/rewrite.py`、`util/account.py`、`util/hashmap.util.sa2`、`util/binary_heap.util.sa2`、`util/vec_deque.util.sa2`、`util/leftovers_*.txt`、`util/accounting.json`、`RESULT-SA2-UTIL.md`。
