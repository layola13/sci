# SA2 第 4 期结果（RESULT-SA2-TERNARY）— 三元表达式

## 交付摘要

- 本地分支：`sa2`；本期起点为 hardening batch 2 收尾提交 `62191805`。
- SA2 仍是**纯文本语法糖**：`.sa2` → `.sa`，交给现有 `sa check` / `sa run`，编译器零改动。
- 新增能力：表达式位置可写 `cond ? a : b`；两臂只许表达式、只求值命中臂；
  展开用第 1 期已验证的栈槽汇合（分配槽 → 分支 → 各臂求值存槽 → 汇合取槽）；
  条件复用第 3 期比较展开；支持嵌套、臂含算术/比较/call、作循环条件的一部分。
- 铁规遵守：无类型推导、无闭包、无字符串糖、无新语义、不跑全量扫描。
- 验收：`zig test` **41/41**；`accept_ternary.sh` **8/8**（5 对拍 + 3 边界）；
  第 1 期 `accept.sh` **7/7 未退**、第 2 期 `accept_s2.sh` **11/11 未退**、
  第 3 期 `accept_expr.sh` **8/8 未退**。

## 展开形态

```
<cond_prelude>                       ; 复用第 3 期比较/真值展开
__sa2_s_M = stack_alloc 8
br <cond_reg> -> L_SA2_tern_then_N, L_SA2_tern_else_N
L_SA2_tern_then_N:
    <求值 a> ; store __sa2_s_M+0, <a> as i64 ; jmp L_SA2_tern_end_N
L_SA2_tern_else_N:
    <求值 b> ; store __sa2_s_M+0, <b> as i64
L_SA2_tern_end_N:
    __sa2_t_K = load __sa2_s_M+0 as i64
```

- 条件：比较根直接出 cmp 寄存器；裸标识符直接作布尔寄存器；其他根补 `ne v, 0`（与第 3 期
  `expandCondition` 共用同一底层函数）。
- 两臂只生成到各自标签下，未命中臂的求值指令不在该路径，故“只求值命中臂”由控制流保证。
- 槽 `__sa2_s_` / 结果 `__sa2_t_` / 中间量 `__sa2_e_` 共用确定性计数器；全部为 generated 行，
  不参与第 2 期作用域追踪（标量 `!` 会在汇合点触发 `PhiStateConflict`）。
- 三元作循环条件时整段落到循环头之后，每次迭代重新分配/求值/汇合，再执行循环自身 `br`。

## 文件清单

| 文件 | 作用 |
|------|------|
| `expand.zig` | 表达式文法加右结合 `?:`；词法加 `?` / `:`；`evalExpr` 加栈槽汇合分支；`evalCondExpr` 抽出复用；3 条护栏硬错误；单测 31→41 |
| `SA2-DESIGN.md` | 追加 §17–§22：语法/结合性、栈槽模板、编号、边界、本期不做 |
| `accept_ternary.sh` | 第 4 期验收：5 组对拍（含原版/展开版双重 `sa check`）+ 3 条边界探针；无全量扫描 |
| `examples/ternary/{basic,nested,call_arm,compound_cond,loop_cond}.{sa,sa2}` | 5 组手写原版 / SA2 源 |
| `examples/ternary/neg_{stmt,cond,interference}.sa2` | 3 条护栏负例 |
| `out/` | 运行产物（gitignore 不提交） |

复现：

```bash
cd <repo>
zig test experiments/sa2/expand.zig
experiments/sa2/accept_ternary.sh
experiments/sa2/accept.sh      # 第 1 期回归
experiments/sa2/accept_s2.sh   # 第 2 期回归
experiments/sa2/accept_expr.sh # 第 3 期回归
```

## 验收结果（2026-12-02）

### 5 组对拍（每组：展开 → 双重 `sa check` → `sa run` 比退出码与 stdout）

| 例子 | 覆盖点 | 展开 `sa check` | 退出码 orig/exp | stdout | 结果 |
|------|--------|-----------------|-----------------|--------|------|
| `basic` | `a < b ? a : b`：比较条件 + 基本栈槽汇合 | ok, instructions=16 | 3 / 3 | 一致 | PASS |
| `nested` | `a ? b : c ? d : e`：右结合嵌套，两个独立槽 | ok, instructions=27 | 2 / 2 | 一致 | PASS |
| `call_arm` | `flag ? call @f() + 1 : 2`：臂含 call | ok, instructions=19 | 6 / 6 | 一致 | PASS |
| `compound_cond` | `a + 1 < b ? a : b`：条件为复合比较 | ok, instructions=17 | 3 / 3 | 一致 | PASS |
| `loop_cond` | `while (flag ? i < n : i < 1)`：三元作循环条件的一部分 | ok, instructions=29 | 3 / 3 | 一致 | PASS |

手写原版也都先过 `sa check`（5/5 ok）。`compile_tokens` 随 verdict cache 波动，只记稳定值 `instructions`。

### 3 条边界探针（必须响亮拒绝）

| 负例 | 形状 | 结果 |
|------|------|------|
| `neg_stmt` | `c ? return 1 : 2`：臂里出现语句形 | PASS（`BadTernary`, rc=1） |
| `neg_cond` | `slt a, b ? 1 : 2`：条件不是表达式 | PASS（`BadTernary`, rc=1） |
| `neg_interference` | 三元结果赋给 `call @mk()` 声明的活跃 owned 寄存器 | PASS（`TernarySlotAutoBangConflict`, rc=1） |

### 单测与回归

- `zig test experiments/sa2/expand.zig`：**41/41**（原 31 + 10 项第 4 期）。
  新增：栈槽模板结构、比较条件复用 cmp、嵌套独立槽/标签、arm 含 call/算术/比较、
  循环头重算、临时量确定性、3 条护栏硬错误。
- `accept.sh`（第 1 期）：**7/7 PASS**。
- `accept_s2.sh`（第 2 期）：**11/11 PASS**。
- `accept_expr.sh`（第 3 期）：**8/8 PASS**。

## 开发过程中发现并修掉的问题

1. `evalExpr` 与 `evalCondExpr` 互相调用（三元条件复用比较展开）触发 Zig 推导错误集循环；
   给两者显式标注 `EvalError = error{OutOfMemory}` 打破循环。
2. 词法器最初只在 `next()` 消费到 `?` 时置标记，`slt a, b ? 1 : 2` 这类“条件非表达式”
   因解析提前停止而原文透传。改为 `parseExpression` 入口先整体扫描 `?` 作为三元语法承诺，
   解析不成立即 `BadTernary` 硬错误。
3. 裸标识符条件（如 `c ? a : b`）直接作布尔寄存器，与第 1 期“条件为标识符”约定一致，
   不额外生成 `ne c, 0`（第 3 期 `expandCondition` 同样特殊处理）。

## 边界清单（详见 SA2-DESIGN.md §21）

1. 臂里出现语句形 → `BadTernary` 硬错误。
2. 条件不是表达式 → `BadTernary` 硬错误（任何 `?` 都承诺为三元语法）。
3. 三元结果赋给 release-eligible（owned）活跃寄存器 → `TernarySlotAutoBangConflict`。
4. owned 值（`alloc` / 返回 `^ptr` 的 `call`）直接进槽无所有权合并机制（SA 无 phi）；
   generated 临时不自动补 `!`，由 `sa check` 以 `MemoryLeak` 拒绝——登记边界，不硬造。
5. 第 1–3 期全部边界继续有效。

## 本期不做

语句臂、多臂 `?:`、逗号表达式、短路布尔、所有权值跨臂合并、phi、last-use / 类型推导、
全量扫描、编译器 / 全管线集成。
