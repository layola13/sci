# SA2 第 1 期结果（RESULT-SA2-S1）

## 交付摘要

- 本地分支：`sa2`，起点 `21a73e57`（= `origin/main`，sci main）。
- SA2 定位落实：**纯文本语法糖**，输入 `.sa2` → 输出 `.sa`；全管线零改动。
- 本期实现 `if` / `else` 展开为 SA 标签 + `br` + `jmp`；**收尾追加** `while` / `for` /
  `break` / `continue`（同为标签 + 跳转的机械展开，见文末「第 1 期收尾」节）。
- 铁规遵守：无类型推导、无闭包、无字符串糖、无新语义；**未插入任何 `!`**；未跑全量扫描。

## 文件清单

| 文件 | 作用 |
|------|------|
| `SA2-DESIGN.md` | 展开规则、语法约束、边界清单 |
| `expand.zig` | Zig 展开器原型（0.17.1，单文件，9 个内联单测） |
| `accept.sh` | 本期验收脚本：展开 → `sa check` → 行为对拍（7 组） |
| `.gitignore` | 忽略 `out/` 构建产物 |
| `examples/if_else_return.{sa,sa2}` | 例 1：简单 if/else 双返回 |
| `examples/nested_max.{sa,sa2}` | 例 2：嵌套 if/else |
| `examples/no_else_slot.{sa,sa2}` | 例 3：单臂 if + 栈槽汇合 |
| `examples/while_count.{sa,sa2}` | 例 4：while 计数 1..5 → 5 |
| `examples/for_sum.{sa,sa2}` | 例 5：for 求和 1..5 → 15 |
| `examples/nested_break.{sa,sa2}` | 例 6：嵌套循环，break 只跳内层 → 6 |
| `examples/continue_skip.{sa,sa2}` | 例 7：continue 跳过偶数 → 9 |
| `out/` | 运行产物（不提交） |

复现命令：

```bash
cd <repo>
zig test experiments/sa2/expand.zig
experiments/sa2/accept.sh
```

## 展开器行为

- 非结构化行逐字透传（含注释与缩进）。
- 生成标签：`L_SA2_then_N` / `L_SA2_else_N` / `L_SA2_end_N`，写在列 0。
- 臂末若为 `return` / `jmp` / `br` / `br_null` / `panic`，不再补 `jmp`；
  两臂都终止时不生成汇合标签（否则 SA 报 `FallthroughForbidden`）。
- `if` / `while` / `for` 条件必须是单个 SA 标识符；表达式条件直接边界报错。
- 循环生成 `L_SA2_loop_N_cond` / `_body` / `_end`；`break` → 最近循环 `_end`，
  `continue` → 最近循环 `_cond`；嵌套循环编号互不相同。
- 花括号不配对、块内裸标签、循环外 `break`/`continue`、保留前缀 `L_SA2_` 均报错退出（码 1）。

## 边界记录（撞到并停下报告）

1. **SA 标签词法边界**：初版用 `__sa2_then_0` 作生成标签，`sa check` 报
   `ForbiddenSyntax: InvalidSyntax`（line 6）。探测确认只有 `L...:` 形式的标签被接受。
   已将生成标签统一改为 `L_SA2_*` 并写入设计说明。这是词法规则，不涉及新语义，
   已在本次范围内修正。
2. **SA 无 phi**：跨分支值合并需要栈槽，属于新语义；本期不支持。
   例 3 的 `.sa2` 直接透传 `stack_alloc` / `store` / `load` 来汇合，未引入 phi。
3. **自动补 `!`**：明确属于下一期，本期不实现；7 个展开产物中 `!` 数量均为 0。

## 验收结果（2026-12-02）

执行 `experiments/sa2/accept.sh`：

| 例子 | `sa check`（展开文本） | 原 `.sa` 退出码 | 展开 `.sa` 退出码 | stdout 对拍 | 结果 |
|------|------------------------|-----------------|-------------------|-------------|------|
| `if_else_return` | `check ok: instructions=9 compile_tokens=18` | 11 | 11 | 一致 | PASS |
| `nested_max` | `check ok: instructions=21 compile_tokens=43` | 9 | 9 | 一致 | PASS |
| `no_else_slot` | `check ok: instructions=12 compile_tokens=25` | 7 | 7 | 一致 | PASS |

`TOTAL: pass=3 fail=0`

补充证据：

- 三个原始 `.sa` 也分别通过 `sa check`（9 / 19 / 11 instructions）。
- 展开产物中 `!` 数量为 0；未做任何自动补叹号。
- 展开器单测 9/9 通过（含 5 个第 1 期原有用例 + 4 个循环用例，见文末「第 1 期收尾」节）。
- 边界用例实测：`if slt x, 6` → `error: line 2: condition must be a single identifier`；
  循环外 `break` → `error: line 2: break/continue outside loop`，均退出码 1。

## 本期未做（遵守范围）

- 自动补叹号（下一期，本轮仍未触碰）。
- C 风格 `for (init; cond; step)` 糖（`for` 本轮只是 `while` 的同义关键字）。
- 编译器 / 全管线集成（展开器为独立原型工具）。
- 全量扫描（未运行）。

## 仓库状态备注

开始前工作区已有他人未提交改动
`experiments/asm_exp/RESULT_ALL_DEMOS.md`（基准耗时数字变更）；本次未读取内容细节、
未修改、未加入提交。提交仅包含 `experiments/sa2/` 下的文件。

## 第 1 期收尾：for / while / break / continue（2026-12-02）

### 变更

- `expand.zig`：新增 `loop_node` / `break_node` / `continue_node` 三种 AST 节点；
  `while <cond> { }` 与 `for <cond> { }` 走同一条解析/发射路径，生成
  `L_SA2_loop_N_cond` / `_body` / `_end` 三个列 0 标签 + `br` + 末尾回边 `jmp`。
- 循环栈：进入循环体压入 N，退出弹出；`break` 发射 `jmp L_SA2_loop_<栈顶N>_end`，
  `continue` 发射 `jmp L_SA2_loop_<栈顶N>_cond`，因此嵌套循环各自独立、内层跳转只影响内层。
  嵌套 `if` 不改写栈顶，`if` 内的 break/continue 仍指向所在循环。
- 条件仍是**单个 SA 标识符**，初始化/步进/条件重算全部是逐字透传的普通 SA 行；
  展开器不生成任何比较或算术指令，不插入 `!`。
- `SA2-DESIGN.md`：补充 §1.2/§1.3 语法、§2.3/§2.4 展开与 break/continue 规则、
  §1.4.5 条件重算约定、§3 边界。
- `accept.sh`：names 从 3 组扩为 7 组；本轮删除旧 `out/sa2expand` 后重建。

### 新增 4 组对拍例

| 例子 | 源模式 | 期望退出码 | 关键点 |
|------|--------|-----------|--------|
| `while_count` | while 计数 1..5 | 5 | `more = sle i, 5` 在循环尾重算，回边跳测试点 |
| `for_sum` | for 求和 1..5 | 15 | `for` 与 `while` 展开逐字同构 |
| `nested_break` | 嵌套循环 + break | 6 | 内层 break 到 `L_SA2_loop_1_end`，外层编号 0 不受影响 |
| `continue_skip` | continue 跳过偶数 | 9 | continue 到 `L_SA2_loop_0_cond`；条件先于 continue 重算 |

### 验收结果（本轮实测）

执行 `zig test experiments/sa2/expand.zig` → `All 9 tests passed.`
执行 `experiments/sa2/accept.sh`（删除旧 `out/sa2expand` 后重建）：

| 例子 | `sa check`（展开文本） | 原 `.sa` 退出码 | 展开 `.sa` 退出码 | stdout 对拍 | 结果 |
|------|------------------------|-----------------|-------------------|-------------|------|
| `if_else_return` | `check ok: instructions=9` | 11 | 11 | 一致 | PASS |
| `nested_max` | `check ok: instructions=21` | 9 | 9 | 一致 | PASS |
| `no_else_slot` | `check ok: instructions=12` | 7 | 7 | 一致 | PASS |
| `while_count` | `check ok: instructions=22` | 5 | 5 | 一致 | PASS |
| `for_sum` | `check ok: instructions=22` | 15 | 15 | 一致 | PASS |
| `nested_break` | `check ok: instructions=40` | 6 | 6 | 一致 | PASS |
| `continue_skip` | `check ok: instructions=28` | 9 | 9 | 一致 | PASS |

（`compile_tokens` 数字随 verdict cache 命中状态在 56/57 间波动，故此处只记稳定的 `instructions`。）

`TOTAL: pass=7 fail=0`。第 1 期 3 组 if/else 例全部保持 PASS，未退。

补充证据：

- 第 1 期原有 5 个单测全部保留并通过；新增 4 个单测覆盖 while 展开、for 同构、
  嵌套 break/continue 指向、循环外 break 拒绝、循环表达式条件拒绝。
- 嵌套展开实例（生成标签摘取）：`br o_more -> L_SA2_loop_0_body, L_SA2_loop_0_end`；
  `br i_more -> L_SA2_loop_1_body, L_SA2_loop_1_end`；`jmp L_SA2_loop_1_end`（内层 break）；
  `jmp L_SA2_loop_0_cond`（外层回边）。
- 7 个展开产物中 `!` 数量均为 0；没有自动补叹号。
- 边界实测：循环外 `break` → `error: line 2: break/continue outside loop`；
  `while sle i, 5 {` → `error: line 2: condition must be a single identifier`；
  注释里写保留前缀 → `error: reserved prefix 'L_SA2_' found in input`；均退出码 1。

### 边界与踩坑

1. **保留前缀连注释也拦**：初稿示例注释里写了生成标签名，展开器按铁规直接拒绝。
   已改写注释，不放松保留前缀规则。
2. **`continue` 与条件重算**：`continue` 跳回测试点，若 `cond` 在 continue 之后才重算会读到旧值、
   死循环（`continue_skip` 初稿曾因此超时）。按设计约定把重算放在 continue 之前，
   展开器不为此添加任何语义。
3. **stdout 对拍**：沿用第 1 期风格，7 组例子均以退出码作为可观察结果，stdout 两边均为空且逐字节一致；
   `sa run` 的解释器不支持带 `sa_std` extern 的打印程序，故未在该管线内引入打印依赖。

### 仓库状态备注（收尾）

工作区预先存在的他人未提交改动 `experiments/asm_exp/RESULT_ALL_DEMOS.md` 仍未读取细节、
未修改、未加入提交。本轮提交仅包含 `experiments/sa2/` 下的文件。
