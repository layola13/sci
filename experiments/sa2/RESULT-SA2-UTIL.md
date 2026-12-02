# SA2 利用率攻坚（RESULT-SA2-UTIL · 第 11 段 + 第 12 段位运算扩展）

## 0. 范围与结论摘要

- 分支：`sa2`（起点 `759244bd`，第 4 期三元收尾提交）；目录 `experiments/sa2/`。
- **第 12 段更新**：表达式层新增位运算/移位（`& | ^ << >>`，§8），并用扩展后的
  表达式层重跑三文件临时链合并。净结果：三文件合计 **10665 → 10298 行，净减 367 行
  （3.44%）**（第 11 段为 345 行 / 3.23%）；R1 利用率合计 **6.23% → 7.05%**
  （38/610 → 43/610）。增量全部来自 hashmap（R1 23→28，7.85%→9.56%），
  binary_heap 与 vec_deque 无位运算消费者、数值与第 11 段持平。详见 §8。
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

## 3. 逐文件体积对照（第 11 段基线）

> 本节与 §4–§5 保留第 11 段原始数字作为对照基线；第 12 段扩展后的最终数字见 §8。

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

---

## 8. 第 12 段：表达式层位运算扩展 + 利用率重跑

### 8.1 表达式层扩展（任务一）

第 11 段 R1 卡点的首位是"消费者多为 `xor/shr/and` 等位运算、不在表达式层指令集内"。
本段在 `expand.zig` 表达式层加入五个运算符，并只映射到 sa_std 语料中**实证存在**
的 SA 指令名：

| 运算符 | SA 指令 | 语料 `= <op> ` 出现次数 |
|--------|---------|------------------------|
| `<<` | `shl` | 147 |
| `>>` | `shr` | 29 |
| `&` | `and` | 759 |
| `^` | `xor` | 48 |
| `|` | `or` | 202 |

- 优先级按任务要求插在**加减与比较之间**，五级自紧到松 `<< >>` > `&` > `^` > `|`
  （内部相对次序遵循 C 惯例）；`a + b << 1` = `(a+b)<<1`，`a & b == c` = `(a&b)==c`。
  已写入 `SA2-DESIGN.md` §24–26。
- 无对应指令的形态（浮点操作数、`~` 等）响亮报错或原文透传后由 `sa check` 拒绝，
  **绝不臆造指令名**。
- 单测 41→49/49（新增 8 个 phase-5 用例）；`accept_bitwise.sh` 6/6（5 对语义等价 +
  1 个浮点负探针）；第 1–4 期验收 7/11/8/8 全部不退化。

### 8.2 重跑方法（任务二）

`experiments/sa2/util/rewrite.py` 增加 `opcode_to_infix`，把 `xor a, b` / `shr a, k`
等五种 SA 操作数形态译成 SA2 中缀，`fold_candidates` 对定义与消费者双向翻译后折叠；
`candidate_edits` / `generalized_candidates` 的条件内联同样接受位运算定义。
`use_indices` 改为**按出现次数**计数，避免把一行出现两次的临时量折成重复子表达式
（展开后产生冗余指令，虽仍语义等价但不采用）。其余规则与验证流程不变：每个候选
实际展开 + `sa check` + 行为探针通过后才接受。

### 8.3 新旧利用率与净减率对照

**R1 临时链合并利用率：**

| 文件 | 旧已利用/池子 | 旧利用率 | 新已利用/池子 | 新利用率 | 净增 |
|------|--------------|----------|--------------|----------|------|
| hashmap | 23/293 | 7.85% | **28/293** | **9.56%** | +5（+1.71pt） |
| binary_heap | 7/87 | 8.05% | 7/87 | 8.05% | 0 |
| vec_deque | 8/230 | 3.48% | 8/230 | 3.48% | 0 |
| **合计** | **38/610** | **6.23%** | **43/610** | **7.05%** | **+5（+0.82pt）** |

**净减率对照（以原件为基准）：**

| 文件 | 原行数 | 第 11 段 `.sa2` | 第 12 段 `.sa2` | 第 11 段净减 | 第 12 段净减 |
|------|--------|----------------|----------------|-------------|-------------|
| hashmap | 2736 | 2482 | **2460** | 254（9.28%） | **276（10.09%）** |
| binary_heap | 3004 | 2968 | 2968 | 36（1.20%） | 36（1.20%） |
| vec_deque | 4925 | 4870 | 4870 | 55（1.12%） | 55（1.12%） |
| **合计** | **10665** | **10320** | **10298** | **345（3.23%）** | **367（3.44%）** |

### 8.4 为什么只有 hashmap 提升

- 三个文件中**只有 hashmap 含位运算消费者**：`grep` 计数 `and/or/xor/shl/shr` 为
  8/2/9/2/6（共 27 处）；binary_heap 仅注释中出现 `and`，vec_deque 仅 1 处宏内
  `and`（`%out` 宏局部名，属透传边界）。第 11 段台账里 binary_heap/vec_deque 的
  "xor/shr" 描述是归类误差，其真实消费者是无符号比较/取模（`uge/urem/ult`）、
  `ptr_add/load/store` 与含调用求值顺序，均不在本段新指令集内，故数字持平。
- hashmap 的 5 个新增折叠全部落在 `map_hash_ptr_seed` 的 `xor`/`shr` 链：
  折叠后 `hash1 = bits0 ^ (bits0 >> shift1)`、`hash2 = hash1 ^ (hash1 >> shift2)`、
  `hash3 = hash2 ^ (hash2 >> shift3)`，比原来 6 行省 3 行且展开后指令数不增（无重复
  子表达式）。其余增量来自相邻 `and`/`or` 消费者与 `start_index = hash & (cap - 1)`。
- 余下 R1 卡点（hashmap 265、binary_heap 80、vec_deque 222）仍是：无符号运算
  （`uge/urem/ult`，无类型推导不映射）、求值顺序不可保证的含调用临时量、
  共享汇合标签 / 循环进位条件 / 宏 `%name` 透传。均未臆造语义、未跑全量扫描。

### 8.5 验收证据

三文件最终 `.sa2` 经 `account.py` 逐个展开 + `sa check` + 行为探针：
`verify=true`、`probe=(32, "")`，与原件一致（沿用第 11 段同一 `@main` 探针）。
逐站点台账见 `util/leftovers_<name>.txt`；计数见 `util/accounting.json`，
第 11 段基线另存 `util/accounting.s11.json`。

- 本地提交：`sa2` 分支，本段实现与数据提交号 **`e4b84508`**；本节回填该提交号后
  另有一个结果文件提交（哈希见 `git log` 最新一条）。起点为第 11 段 `42163954`。
- 本段改动仅 `experiments/sa2/`：`expand.zig`、`SA2-DESIGN.md`、`accept_bitwise.sh`、
  `examples/bitwise/`、`util/{rewrite.py,analyze.py,account.py}`、
  `util/<name>.util.sa2`、`util/leftovers_*.txt`、`util/accounting*.json`、本文档。

---

## 9. 第 13 段：表达式层无符号运算 + 利用率重跑

第 12 段终报已把 binary_heap / vec_deque 利用率没涨的真因改为三项：
**无符号比较/取模**、求值顺序、共享合并标签。本段只打第一项，不做另外两项。

### 9.1 表达式层扩展（任务一）

`expand.zig` 表达式层新增 `u< u<= u> u>= u/ u%`，映射目标只用
`grep -rEh '= <op> ' sa_std --include='*.sa'` 语料实证存在的六个指令：

| 运算符 | SA 指令 | 语料次数 | 运算符 | SA 指令 | 语料次数 |
|--------|---------|----------|--------|---------|----------|
| `u<` | `ult` | 184 | `u/` | `udiv` | 48 |
| `u<=` | `ule` | 264 | `u%` | `urem` | 79 |
| `u>` | `ugt` | 65 | | | |
| `u>=` | `uge` | 181 | | | |

表面形式取"给有符号符号加 `u` 前缀"一条规则：语料自身用 `s`/`u` 首字母区分
有符号/无符号（`slt/sle/sgt/sge/sdiv/srem` ↔ `ult/ule/ugt/uge/udiv/urem`），
本段把同一对照投到符号运算符上；优先级与有符号版同层、结合性相同，故无特例
堆叠、无类型推导、LLM 只需插入一个 `u`。规则与理由写入 `SA2-DESIGN.md` §27–30，
§12 / §16 交叉引用（有符号语义不变）。无映射形态响亮报错，不臆造指令。

验收：`zig test experiments/sa2/expand.zig` **58/58**（第 5 期 49 项不退，新增 9 项
phase-6）；新增 `accept_unsigned.sh` **7/7**（5 对语义等价 + 浮动数负探针 +
未映射 `u<<` 不许发明指令的负探针）；第 1–5 期验收 7/11/8/8/6 全不退化。

### 9.2 重跑方法（任务二）

`util/rewrite.py` 增加 `UNSIGNED_OPCODE` / `UNSIGNED_INFIX`，把 `ult a, b`、
`urem head, cap` 等六种 SA 操作数形态译成 SA2 中缀；`is_sa2_expr` 把 `u<`
等按单 token 词法识别（`u<=`/`u>=` 优先），`UOP` 掩码避免与旧 `op a, b`
形态判定冲突。`analyze.py` 的 `OPS` 同步识别无符号中缀（台账措辞准确）。
每个候选仍经过同一闸门：实际展开 + `sa check` + 行为探针通过才接受。

R2/R3 的"满载"来自第 11/12 段多次 greedy 重排的局部最优；若从 `harden2`
原样全量重跑，新增的折叠候选会改写 greedy 选择，反而让 R2 少 7 处、R3 少 1 处
（这是与无符号能力无关的局部最优漂移）。为隔离本段贡献，采用 `rewrite.py foldfrom`
**从第 12 段终态 `.sa2` 出发，只追加本段新增的 R1 无符号折叠通道**，其余三条规则
的原结果原样继承。`sa check` + `probe=(32, "")` 对每个终态重新判定，全部通过。

### 9.3 新旧利用率与净减率对照（第 12 段 = 旧，第 13 段 = 新）

**四类利用率（已利用/池子；池子由原始 `.sa` 固定）：**

| 文件 | R1 临时链旧→新 | R2 结构化旧→新 | R3 叹号旧→新 | R4 三元旧→新 |
|------|----------------|----------------|--------------|--------------|
| hashmap | 28/293 → **30/293**（9.56%→10.24%） | 40/50 → 40/50 | 50/51 → 50/51 | 2/2 → 2/2 |
| binary_heap | 7/87 → **8/87**（8.05%→9.20%） | 18/28 → 18/28 | 5/7 → 5/7 | 0/0 → 0/0 |
| vec_deque | 8/230 → **36/230**（3.48%→15.65%） | 33/39 → 33/39 | 14/14 → 14/14 | 0/0 → 0/0 |
| **合计** | **43/610 → 74/610**（7.05%→12.13%） | 91/117 → 91/117 | 69/72 → 69/72 | 2/2 → 2/2 |

**行数对照（以手写原件为基准）：**

| 文件 | SA 原行数 | 第 12 段 `.sa2` | 第 13 段 `.sa2` | 第 12 段净减 | 第 13 段净减 |
|------|-----------|-----------------|-----------------|-------------|-------------|
| hashmap | 2736 | 2460 | **2456** | 276（10.09%） | **280（10.23%）** |
| binary_heap | 3004 | 2968 | **2965** | 36（1.20%） | **39（1.30%）** |
| vec_deque | 4925 | 4870 | **4807** | 55（1.12%） | **118（2.40%）** |
| **合计** | **10665** | **10298** | **10228** | **367（3.44%）** | **437（4.10%）** |

### 9.4 本段为何让 binary_heap / vec_deque 上涨

- 三文件原始 `.sa` 中的无符号消费者计数：hashmap 6、binary_heap **16**、
  vec_deque **61**（第 12 段误归为 "xor/shr" 的二进制堆/双端队列，真实消费者
  就是 `uge/ult/ugt/urem/udiv`）。本段把这些消费者变成可折叠表达式，故两者首次上涨。
- 新增折叠样例（见 `diff -u util/<name>.util.s12.sa2 util/<name>.util.sa2`）：
  - hashmap ×2：`grow = cap_is_zero | (used_twice u>= cap)`（原 `pressure = uge ...` 临时量）。
  - binary_heap ×1：`parent = (index - 1) u/ 2`（原 `idx_minus_one` + `udiv` 两行）。
  - vec_deque ×29：主要是 `off = ((head + idx) u% old_cap) * VecDeque_SLOT_SIZE`
    一类的 `urem`→乘法链折叠，以及 `wrapped = len u> (cap - head)` 一类的 `ugt` 折叠。
- 余下 R1 卡点（hashmap 263、binary_heap 79、vec_deque 194）仍是：求值顺序不可保证的
  含调用临时量、共享汇合标签 / 循环进位条件、宏 `%name` 透传、以及非表达式消费者
  （`ptr_add/load/store` 等）。**本段按范围约定不做求值顺序与共享合并标签两项。**

### 9.5 验收证据

三文件终态 `.sa2` 经 `account.py` 逐个展开 + `sa check` + 行为探针：
`verify=true`、`probe=(32, "")`，与手写原件一致（沿用第 11 段同一 `@main` 探针）。
逐站点台账见 `util/leftovers_<name>.txt`；计数见 `util/accounting.json`，
第 12 段基线另存 `util/accounting.s12.json`、终态 `.sa2` 另存
`util/<name>.util.s12.sa2`。本段改动仅 `experiments/sa2/` 内；本地提交到 `sa2`
分支，不 push。

---

## 10. 第 14 段：求值顺序安全的临时链合并 + 利用率重跑

第 12/13 段共同点名的剩余阻塞有两项：**求值顺序**、共享合并标签。本段只打
第一项，共享合并标签不做。

### 10.1 本段做了什么

`util/rewrite.py` 的 R1 折叠此前只允许生产者与消费者相邻（中间仅容许 `!`
释放行）。本段把范围放宽到"中间每一行都可证明透明"，安全条件的**明确定义**
写在 `SA2-DESIGN.md` §31–34：非相邻折叠要求 `E`/`F` 均无 `call`，且中间没有
控制流边界、没有 `store/load/alloc/stack_alloc/transfer/take/phi`、没有对
`E` 操作数的重新定义或释放、没有无法识别的有效行；`p` 仍须按出现次数恰好
使用一次。不满足者**保持不合并**，不做猜测。静态谓词之外，每个候选照旧通过
展开 + `sa check` + 行为探针的验证闸门。

`util/analyze.py` 的台账判定与 `util/account.py` 的措辞同步改用同一谓词，
使"因求值顺序不可证明而未折"与"形状不可折/验证失败"分开计数。

`expand.zig` 无任何展开语义变化；新增 4 项 phase-7 单测固定本段依赖的性质：
折叠形态的操作数严格从左到右降低、两个 `call` 主元的先后顺序、纯 `as`
搬运行透传。第 1–6 期共 58 项原样通过。

### 10.2 重跑方法（任务二）

与第 13 段一致，从**上段终态**出发追加新通道，避免 greedy 漂移污染归因：

```bash
cd experiments/sa2/util
cp <name>.util.sa2 <name>.util.s13.sa2          # 段 13 终态留档
cp accounting.json accounting.s13.json
cd ../../..
python3 experiments/sa2/util/rewrite.py foldfrom <name> \
    experiments/sa2/util/<name>.util.s13.sa2 \
    experiments/sa2/util/<name>.util.sa2
python3 experiments/sa2/util/account.py
```

`foldfrom` 只追加 R1 折叠通道，R2/R3/R4 原结果原样继承。实测新增折叠只落在
hashmap 两处（`sa_map_put:625`、`sa_map_put_str:2236`）：

```
- used_twice = (len + tombs) << 1
  cap_is_zero = cap == 0
- grow = cap_is_zero | (used_twice u>= cap)
+ grow = cap_is_zero | (((len + tombs) << 1) u>= cap)
```

中间只有 `cap_is_zero = cap == 0` 这一条纯赋值：它不改写 `E` 的操作数
`len`/`tombs`，也不含状态指令或控制流，故折叠安全。`!used_twice` 随之删除
（两处共省 4 行）。binary_heap / vec_deque 无满足条件的跨行候选，终态逐字不变。

### 10.3 四类利用率逐项对照（第 13 段 = 旧，第 14 段 = 新）

池子由手写原件固定，不随改写变化。

| 文件 | R1 临时链旧→新 | R2 结构化旧→新 | R3 叹号旧→新 | R4 三元旧→新 |
|------|----------------|----------------|--------------|--------------|
| hashmap | 30/293 → **32/293**（10.24%→10.92%） | 40/50 → 40/50 | 50/51 → 50/51 | 2/2 → 2/2 |
| binary_heap | 8/87 → 8/87（9.20%） | 18/28 → 18/28 | 5/7 → 5/7 | 0/0 → 0/0 |
| vec_deque | 36/230 → 36/230（15.65%） | 33/39 → 33/39 | 14/14 → 14/14 | 0/0 → 0/0 |
| **合计** | **74/610 → 76/610**（12.13%→12.46%） | **91/117 → 91/117** | **69/72 → 69/72** | **2/2 → 2/2** |

R1 净增 2（+0.33pt），全部来自 hashmap；R2/R3/R4 逐项零变化。

### 10.4 行数对照（以手写原件为基准）

| 文件 | SA 原行数 | 第 13 段 `.sa2` | 第 14 段 `.sa2` | 第 13 段净减 | 第 14 段净减 |
|------|-----------|-----------------|-----------------|-------------|-------------|
| hashmap | 2736 | 2456 | **2452** | 280（10.23%） | **284（10.38%）** |
| binary_heap | 3004 | 2965 | 2965 | 39（1.30%） | 39（1.30%） |
| vec_deque | 4925 | 4807 | 4807 | 118（2.40%） | 118（2.40%） |
| **合计** | **10665** | **10228** | **10224** | **437（4.10%）** | **441（4.14%）** |

### 10.5 为什么只有 hashmap 上涨，以及剩余卡点

段 13 终态的全部剩余 R1 候选中，按 §32 谓词逐一判定：

- 跨行但中间含 `store` / `br` / 标签 / `load` 的（如
  `map_table_probe:75→87`、`vec_deque_try_remove:822→829`、
  `vec_deque_rotate_right:1237→1243`）：跨基本块或改变内存，拒绝。
- 生产者或消费者是 `call` 的跨行链（hashmap 12 处、vec_deque 8 处）：
  调用时机不可证明，拒绝。
- 生产者/消费者为 `load`/`store`/`ptr_add` 等非表达式层形态，或同一行内
  出现两次操作数：不在 R1 折叠面内，保持原 SA。
- 恰好两处满足全部安全条件，即 §10.2 的 `used_twice` 折叠，已全部采纳。

台账按新口径重列（`util/leftovers_<name>.txt`）："eval order: gap is not
provably transparent" 成为独立的未折原因，与"形状不可折"、"验证失败"分开
计数。共享合并标签仍是独立阻塞项，本段按范围约定未做。

### 10.6 验收证据

- `zig test experiments/sa2/expand.zig`：**62/62**（原 58 项 + 4 项 phase-7）。
- 第 1–6 期验收脚本（7/11/8/8/6/7）全部不退化。
- 三文件终态 `.sa2` 经 `account.py` 逐个展开 + `sa check` + 行为探针：
  `verify=true`、`probe=(32, "")`，与手写原件一致（沿用第 11 段同一 `@main`
  探针）。
- 留档：`util/<name>.util.s13.sa2`、`util/accounting.s13.json`；当前计数
  `util/accounting.json`；逐站点台账 `util/leftovers_*.txt`。
- 本段改动仅 `experiments/sa2/` 内：`expand.zig`、`SA2-DESIGN.md`、
  `util/{rewrite.py,analyze.py,account.py}`、`util/<name>.util.sa2`、
  `util/<name>.util.s13.sa2`、`util/accounting*.json`、`util/leftovers_*.txt`、
  本文档。本地提交到 `sa2` 分支，不 push。

---

## 11. 第 15 段：共享合并标签的结构化 + 利用率重跑

第 12/13 段共同点名的最后一个阻塞项。段 14 已打掉求值顺序，本段打掉**共享
合并标签**。R2 从 91/117 升到 **93/117**。其余三类与行数只受连带影响。

### 11.1 本段做了什么

`util/rewrite.py` 新增 `shared_join_candidates`（R5 通道）与 `sharedfrom`
命令。安全条件的**明确定义**写在 `SA2-DESIGN.md` §35–38：在一个函数/宏区域
内统计所有 `br`/`jmp` 的目标边，入边 ≥ 2 的标签才算共享汇合标签；只接受
"`br cond -> T, S`，其中 `S` 为共享汇合标签且恰为 `B` 的下一块，`T` 为单入口
（入边恰好 1）、以 `return`/`panic`/`ret` 终止、体内无其它标签与控制流"这一种
形态。改写为 `if cond { <T 体> }`，假分支自然落入 `S`；`S` 的文本定义与其它
前驱的跳转一字不改，**同一汇合点只复用、不复制、不与别的汇合点合并**。

入边在每个候选上按当前区域重新统计（`_incoming_edges`），不缓存、不跨函数，
同名前缀的标签互不干扰。静态条件只是必要条件，每个候选仍通过实际展开 →
`sa check` → 行为探针的验证闸门。

`expand.zig` 无展开语义变化；新增 3 项 phase-8 单测固定本段依赖的性质：

1. 终止臂保留合成汇合标签且前置复用标签（`L_SA2_end_N` 恰好落在复用标签前）；
2. 共享汇合的两条边展开后仍解析到同一标签定义；
3. 结构化循环体内的缩进标签逐字保留。

### 11.2 重跑方法（任务三）

与第 13/14 段一致，从**上段终态**出发追加新通道，避免 greedy 漂移污染归因：

```bash
cd experiments/sa2/util
cp <name>.util.sa2 <name>.util.s14.sa2          # 段 14 终态留档
cp accounting.json accounting.s14.json
cd ../../..
python3 experiments/sa2/util/rewrite.py sharedfrom <name> \
    experiments/sa2/util/<name>.util.s14.sa2 \
    experiments/sa2/util/<name>.util.sa2
python3 experiments/sa2/util/account.py
```

`sharedfrom` 只追加 R5 共享合并标签通道，R1/R3/R4 与已结构化的 R2 原样继承。
实测新增结构化只落在两处：

```
hashmap    map_next_capacity:171        br requested_is_zero -> L_NEXT_CAP_ZERO, L_NEXT_CAP_LOOP
binary_heap binary_heap_next_capacity:51 br requested_is_zero -> L_NEXT_CAP_ZERO, L_NEXT_CAP_LOOP
```

两处形态相同：`L_NEXT_CAP_LOOP` 同时被 `br` 的假分支和循环回边 `jmp` 指向
（入边 2），且恰为 `br` 的下一块；真分支臂 `L_NEXT_CAP_ZERO` 单入口、以
`return 0` 终止。改写后：

```
- br requested_is_zero -> L_NEXT_CAP_ZERO, L_NEXT_CAP_LOOP
+ if requested_is_zero {
+     !requested_is_zero
+     !requested
+     return 0
+ }
  L_NEXT_CAP_LOOP:                # 同一个标签，循环回边仍指向这里
```

每个 `!` 释放行都留在搬入的臂内——它们不是 phase-2 可省叹号（参数与比较
结果都不 eligible），故原样保留；省掉的是 `br` 与真分支臂的标签行，各 2 行。
vec_deque 无满足条件的候选，终态逐字不变。

### 11.3 四类利用率逐项对照（第 14 段 = 旧，第 15 段 = 新）

池子由手写原件固定，不随改写变化。

| 文件 | R1 临时链旧→新 | R2 结构化旧→新 | R3 叹号旧→新 | R4 三元旧→新 |
|------|----------------|----------------|--------------|--------------|
| hashmap | 32/293 → 32/293 | 40/50 → **41/50**（80.00%→82.00%） | 50/51 → 50/51 | 2/2 → 2/2 |
| binary_heap | 8/87 → 8/87 | 18/28 → **19/28**（64.29%→67.86%） | 5/7 → 5/7 | 0/0 → 0/0 |
| vec_deque | 36/230 → 36/230 | 33/39 → 33/39 | 14/14 → 14/14 | 0/0 → 0/0 |
| **合计** | **76/610 → 76/610** | **91/117 → 93/117**（77.78%→79.49%） | **69/72 → 69/72** | **2/2 → 2/2** |

R2 净增 2（+1.71pt），全部来自两个 `next_capacity` 的共享循环头；R1/R3/R4
逐项零变化。

### 11.4 行数对照（以手写原件为基准）

| 文件 | SA 原行数 | 第 14 段 `.sa2` | 第 15 段 `.sa2` | 第 14 段净减 | 第 15 段净减 |
|------|-----------|-----------------|-----------------|-------------|-------------|
| hashmap | 2736 | 2452 | **2451** | 284（10.38%） | **285（10.42%）** |
| binary_heap | 3004 | 2965 | **2964** | 39（1.30%） | **40（1.33%）** |
| vec_deque | 4925 | 4807 | 4807 | 118（2.40%） | 118（2.40%） |
| **合计** | **10665** | **10224** | **10222** | **441（4.14%）** | **443（4.15%）** |

### 11.5 剩余卡点：为何只有两处能结构化

段 14 终态的全部 R2 剩余 `br` 中，入边 ≥ 2 的共享汇合标签逐一核对后：

- `binary_heap_sift_down` 的 `L_DONE_RIGHT_BRANCH` 被两条 `br` 共用，但不是
  `br` 的紧邻下一块——中间隔着另一个条件块。结构化要么复制汇合臂，要么让
  假分支落入非相邻的多前驱块，实测触发 `FallthroughForbidden`，**拒绝**。
- `sa_map_keys_vec` 的 `L_MAP_KEYS_NEXT` 同时被 `br` 假分支与 `PUSH` 臂的
  `jmp` 指向，而 `PUSH` 臂的 `!` 释放状态与假分支不同，结构化触发
  `PhiStateConflict`，**拒绝**。
- 其余剩余 `br` 是循环进位条件、非相邻臂、宏 `%name` 透传等既有边界，
  不属于本段通道，保持原样。

台账按新口径重列（`util/leftovers_<name>.txt`）：共享汇合但被拒绝的站点单独
标注 "shared join (multi-predecessor ...)",与非相邻臂、循环进位条件分开计数。
`util/analyze.py` 不因本段改变 R1/R2/R3/R4 的池子定义；R2 已结构化数仍以
终态文件中 `if`/`while`/`for` 块数为准。

### 11.6 验收证据

- `zig test experiments/sa2/expand.zig`：**65/65**（原 62 项 + 3 项 phase-8）。
- 第 1–6 期验收脚本（7/11/8/8/6/7）全部不退化。
- 三文件终态 `.sa2` 经 `account.py` 逐个展开 + `sa check` + 行为探针：
  `verify=true`、`probe=(32, "")`，与手写原件一致（沿用第 11 段同一 `@main`
  探针）。
- 留档：`util/<name>.util.s14.sa2`、`util/accounting.s14.json`；当前计数
  `util/accounting.json`；逐站点台账 `util/leftovers_*.txt`。
- 本段改动仅 `experiments/sa2/` 内：`SA2-DESIGN.md`、`expand.zig`、
  `util/{rewrite.py,account.py}`、`util/<name>.util.sa2`、
  `util/<name>.util.s14.sa2`、`util/accounting.json`、
  `util/accounting.s14.json`、`util/leftovers_*.txt`、本文档。
  `analyze.py` 本段未改（池子定义不变）。本地提交到 `sa2` 分支，不 push。

---

## 12. 第 17 段：加压梯子第一批 —— R1 临时链扩面 + 共享合入扩面

起点 `f75eab4b`（第 16 段基线重算）。本段只改 `experiments/sa2/`；本地提交到
`sa2`，不 push。`experiments/asm_exp/RESULT_ALL_DEMOS.md` 与
`experiments/sa2/bloat_survey.py` 保持原状。按第 16 段排序只做前两项：
**R1 扩面 > 共享合入扩面**；`EXPAND` 与 `memory_addr` 触铁规，未碰。

### 12.1 本段做了什么

**(a) R1 临时链扩面**（`util/rewrite.py`）

1. `sa2_expr_text` 新增**有符号算术/比较 opcode → 中缀**的机械拼写映射
   （`add/sub/mul/sdiv/srem` → `+ - * / %`，`eq/ne/slt/sle/sgt/sge` →
   `== != < <= > >=`）。SLA 生成 SA 把消费者写成 `mul a, 8` 而非 `a * 8`，
   旧翻译器只识别位运算与无符号族，导致这类消费者整批被拒。映射只回落到
   phase-3/6 已验算的同一批指令名，不新增运算符、不新增语义。
2. `fold_candidates` 扩到**多使用临时定义**：
   - 字面量 producer（`^-?\d+( as T)?$`）折叠进**全部**消费者赋值。字面量无
     操作数、无调用、无状态指令，值在任何程序点相同，复制零求值顺序风险；
     §31–34 的四类危害对其**空集成立**。
   - 非字面量 producer 只有在**每一个** (def, use) 对都过完整 §31–34 透明谓词
     且 producer 无 call/state 时才折；不确定的保持不合并、响亮拒绝。
   - 死掉的 `!var` 随定义一并删除；所有候选仍逐个过 expand → `sa check` →
     行为探针。
   - **明确拒绝**折进裸 `br` 条件）：展开器只对结构化 `if`/`while` 条件做
     `evalCondExpr`，裸 `br <expr>` 会被原样透传成非法 SA。该形状被静态拒绝，
     不靠 verify 兜底。

**(b) R5 共享合入扩面**（`util/rewrite.py`）

新增**镜像共享汇合**通道：`br cond -> T, F`，其中 `T` 是共享汇合标签
（`_incoming_edges_with_fall` 计入真实 fall-through 前驱，≥2 边），`F` 是
**紧邻下一块且单入口**，且 `cond` 是裸标识符。改写为
`if cond == 0 { <F 原样体> }`，假路径自然落入**原文复用的那一个** `T` 标签。
`T` 永不复制、不与别的汇合点合并；`F` 整体留在原地只被包进 if 臂
（内嵌标签/结构块仍可解析）。仍沿用 §35–38 的拒绝清单：非单入口臂、
异释放状态臂、宏 `%name` 均不碰。fall-through 计数**只加非 br/jmp 块**，
避免把 br 的假分支边重复计成第二条前驱（那正是基线 §3 把 2,660 抬高的
计数口径问题）。

**(c) 展开器单测**：新增 phase-9 三项（`expand.zig`，65 → **68/68**）：
中缀与 opcode 拼写落到同一 sa_std 指令、重复字面量保持从左到右降低、
镜像 if 臂保留唯一的共享汇合标签定义。展开器语义无变化。

### 12.2 三文件 R1–R5 计数与行数（第 15 段终态 → 本段）

从 `util/<name>.util.s15.sa2`（= 第 15 段终态留档）先跑 `sharedfrom`，再跑
`foldfrom`，只追加本段两条新通道，不重跑会漂移的 greedy 全通道。

| 文件 | R1 临时链 | R2 结构化 | R3 叹号 | R4 三元 | `.sa2` 行数 |
|------|-----------|-----------|---------|---------|-------------|
| hashmap | 32/293 → **37/293** | 41/50 → **50/50** | 50/51 → 50/51 | 2/2 → 2/2 | 2451 → **2441** |
| binary_heap | 8/87 → 8/87 | 19/28 → **26/28** | 5/7 → 5/7 | 0/0 → 0/0 | 2964 → 2964 |
| vec_deque | 36/230 → 36/230 | 33/39 → **36/39** | 14/14 → 14/14 | 0/0 → 0/0 | 4807 → **4804** |
| **合计** | **76/610 → 81/610**（12.46%→13.28%） | **93/117 → 112/117**（79.49%→95.73%） | **69/72 → 69/72** | **2/2 → 2/2** | **10222 → 10219** |

- 三文件相对手写原件净省 443 → **446 行**（10,665 行的 4.15% → **4.18%**）。
- R2 +19 全部来自镜像共享汇合：hashmap +9、binary_heap +7、vec_deque +3；
  镜像改写是行中性的（`br`→`if` 头、汇合标签保留、`}` 补尾），故行数几乎不动。
- R1 计数列只统计**原件单次使用**池；本段字面量多使用折叠不在该池内，
  所以 vec_deque  folds=1 但 R1 计数持平，hashmap 的 +5 中一部分来自新翻译
  解锁的单次折叠。`account.py` 的池子定义本段未变。

### 12.3 梯子度量：41,998 自有行为总集

口径：`experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs
/home/ctyun/sa_all/sla`。逐行标记「命中 SA2 实际处理的构造」，每行只计一次
（行级并集）：表达式层 opcode（有符号算术/比较、无符号比较除模、位运算、
alloc、call 右值）、eligible `!x`、过静态闸门的 R1 定义（两段都含单次折叠，
第 17 段另加字面量多使用）、命中的 br 形态（单臂/菱形/循环头/现行 R5；第 17
段另加镜像 R5）。不计：`memory_addr`、`EXPAND`、非 eligible 叹号、
不可折临时定义、残余 br。

| 文件 | 自有行 | 第 15 段覆盖 | 第 17 段覆盖 | 增量 |
|------|---:|---:|---:|---:|
| `test_smoke2_http_server.sa` | 14,493 | 3,390 | 3,627 | +237 |
| `test_unit_reg1_dns_codec_a.sa` | 9,524 | 1,279 | 1,325 | +46 |
| `test_smoke1_process.sa` | 5,483 | 1,159 | 1,294 | +135 |
| `bytes.sa` | 4,926 | 877 | 912 | +35 |
| `bigint.sa` | 3,873 | 725 | 750 | +25 |
| `net.sa` | 3,379 | 714 | 715 | +1 |
| **合计** | **41,678**※ | **8,144** | **8,623** | **+479** |

※ 脚本按函数/`@test` 区域统计得 41,678；任务指定的总集 41,998 还含 320 行
自有 vtable 常量（非糖化构造）。按总集口径：

- **第 15 段覆盖率 8,144 / 41,998 = 19.39%**
- **第 17 段覆盖率 8,623 / 41,998 = 20.53%**
- **本段覆盖率增量 = +479 / 41,998 = +1.14 个百分点**

**台阶判定（不粉饰）**：若「第一个 +10% 台阶」指**绝对覆盖率跨过 10%**，
则第 15 段终态（19.39%）已跨过，本段继续推到 20.53%；若指**单段 +10pt 的
覆盖率跃升**，本段只拿到 +1.14pt，**未达标**。按更严的「净删行 / 自有行」
读法，三文件合计 446/10,665 = 4.18%，距 10% 更远。

未达标的原因不是实现缺口，而是第 16 段已点名的铁规池：按总集计，仍未覆盖
的最大三块是 **temp def ≈10,500 行**（多使用、非字面量 producer 跨控制流边界
或落在 `ptr_add`/`load`/`store` 消费者，§31–34 与铁规双重拒绝）、
**`memory_addr` 4,979 行**、**`EXPAND` 1,526 行**；后两类需用户裁决后才能
开工。本段把两条安全通道推到各自在语料中的可达上限，并逐候选验证，
不以放宽安全条件换取数字。

### 12.4 验收证据

- `zig test experiments/sa2/expand.zig`：**68/68**（原 65 + 3 项 phase-9）。
- 第 1–8 期验收脚本（7/11/8/8/6/7）全部不退化。
- `account.py` 对三文件终态逐个展开 + `sa check` + 探针：`verify=true`、
  `probe=(32, "")`，与手写原件一致。
- 留档：`util/<name>.util.s15.sa2`、`util/accounting.s15.json`；当前计数
  `util/accounting.json`；逐站点台账 `util/leftovers_*.txt`；梯子脚本
  `ladder.py`。

### 12.5 本段边界（响亮拒绝，不下猜）

- 裸 `br` 条件折叠：展开器不做条件降低 → 静态拒绝，零候选进入验证。
- `binary_heap_sift_down` 的 `L_DONE_RIGHT_BRANCH`（两条 br 共用的非相邻汇合）
  与 `sa_map_keys_vec` 的 `L_MAP_KEYS_NEXT`（异释放状态臂）：沿用第 15 段
  拒绝结论，镜像通道也不收。
- fall-through 只计真实前驱；`br` 假分支不再重复计一条，避免虚增共享池。
