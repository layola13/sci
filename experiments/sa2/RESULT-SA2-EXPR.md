# SA2 第 3 期结果（RESULT-SA2-EXPR）— 整数表达式层

## 交付摘要

- 本地分支：`sa2`；本期起点为 hardening batch 1 收尾提交 `6f53ea6c`。
- SA2 仍是**纯文本语法糖**：`.sa2` → `.sa`，交给现有 `sa check` / `sa run`，编译器零改动。
- 新增能力：赋值右值与 `if` / `while` / `for` 条件里可写中缀整数表达式
  （`+ - * / % == != < <= > >=`，C 式优先级与括号），以及复合赋值 `+= -= *=`。
- 铁规遵守：无类型推导、无闭包、无字符串糖、无新语义、不跑全量扫描。
- 铁证：所有映射指令名均取自 `sa_std` 语料实际用到的名字；没有映射就响亮报错，
  绝不拼造指令名。
- 验收：`zig test` **31/31**；`accept_expr.sh` **8/8 PASS**；
  第 1 期 `accept.sh` **7/7 未退**；第 2 期 `accept_s2.sh` **11/11 未退**。

## 运算符映射（语料实测）

`sa_std/**/*.sa` 中 `= <op> ` 形态的出现次数：

| 运算符 | SA 指令 | 次数 | 运算符 | SA 指令 | 次数 |
|--------|---------|------|--------|---------|------|
| `+` | `add` | 3141 | `==` | `eq` | 1454 |
| `-` | `sub` | 583 | `!=` | `ne` | 342 |
| `*` | `mul` | 623 | `<` | `slt` | 187 |
| `/` | `sdiv` | 20 | `<=` | `sle` | 51 |
| `%` | `srem` | 24 | `>` | `sgt` | 80 |
| | | | `>=` | `sge` | 85 |

- 有符号形式是一次性固定选择（无类型推导，无法分辨 signed/unsigned）；
  需要 `udiv`/`urem`/`ult` 等无符号形式请手写 SA，原文透传。
- **比较作右值**：语料里 `eq`/`ne`/`slt`/`sle`/`sgt`/`sge` 都有 `reg = <cmp> a, b`
  的产值形态，所以 `x = a < b` 直接展开为比较指令 + 赋值，不登记边界、不硬造。
- **比较作条件**：根为比较时生成 `t = <cmp> a, b` + `br t -> ...`；
  循环里这段位于条件标签之后，每次迭代重新求值。
- **纯算术条件**：生成算术结果后再补 `t = ne <v>, 0`（语料已有 `has_rem = ne rem, 0`），
  然后 `br t`，实现 C 的非零即真。
- 临时量固定为 `__sa2_e_<N>`（全局确定性计数）；输入含 `__sa2_` / `L_SA2_` 前缀即拒绝；
  生成的临时行不参与第 2 期作用域追踪（标量 `!` 会在汇合点触发 `PhiStateConflict`），
  用户手写的 `x = call @f()` 仍照常补 `!`，第 2 期行为不变。

## 文件清单

| 文件 | 作用 |
|------|------|
| `expand.zig` | 新增表达式词法/递归下降解析、`opInstr` 映射表、临时量生成、赋值与条件展开；单测 15→31 |
| `SA2-DESIGN.md` | 追加 §10–§16：语法/优先级、映射表、条件展开、临时量与边界 |
| `accept_expr.sh` | 第 3 期验收：8 组对拍（含原版/展开版双重 `sa check`），无全量扫描 |
| `examples/expr/{precedence,parens,loop_cond,if_chain,compound,call_nested,compare_rvalue,truthiness}.{sa,sa2}` | 8 组手写原版 / SA2 源 |
| `out/` | 运行产物（不提交） |

复现：

```bash
cd <repo>
zig test experiments/sa2/expand.zig
experiments/sa2/accept_expr.sh
experiments/sa2/accept.sh      # 第 1 期回归
experiments/sa2/accept_s2.sh   # 第 2 期回归
```

## 验收结果（2026-12-02）

### 8 组对拍（每组：展开 → `sa check` → `sa run` 比退出码与 stdout）

| 例子 | 覆盖点 | 展开 `sa check` | 退出码 orig/exp | stdout | 结果 |
|------|--------|-----------------|-----------------|--------|------|
| `precedence` | `2 + 3*4 - 6/3`：乘除优先于加减 | ok, instructions=8 | 12 / 12 | 一致 | PASS |
| `parens` | `(2+3)*(4+1)`：括号覆盖优先级 | ok, instructions=7 | 25 / 25 | 一致 | PASS |
| `loop_cond` | `while i < n - 1`：循环条件混合算术 | ok, instructions=27 | 5 / 5 | 一致 | PASS |
| `if_chain` | `if a < b` / 嵌套 `else if b < c`：比较链 | ok, instructions=25 | 7 / 7 | 一致 | PASS |
| `compound` | `x += 3*4` / `x -= 2` / `x *= 2` | ok, instructions=11 | 24 / 24 | 一致 | PASS |
| `call_nested` | `x = (call @f() + 1) * 2`：含 call 的嵌套表达式 | ok, instructions=10 | 12 / 12 | 一致 | PASS |
| `compare_rvalue` | `x = a < b` / `y = a >= b`：比较作右值 | ok, instructions=12 | 8 / 8 | 一致 | PASS |
| `truthiness` | `if x - 1`：纯算术条件 → `ne t, 0` | ok, instructions=10 | 9 / 9 | 一致 | PASS |

`compile_tokens` 随 verdict cache 命中波动，只记稳定值 `instructions`。
手写原版也都先过 `sa check`（8/8 ok）。

### 单测与回归

- `zig test experiments/sa2/expand.zig`：**31/31**（原 15 项 + 16 项第 3 期）。
  新增含：乘除优先、括号、关系/相等优先级、`sdiv`/`srem` 映射、一元负号、
  复合赋值、call 作操作数、if 条件比较、循环头重算条件、算术真值、
  临时量确定性、纯 SA 行透传、临时量不被自动释放、浮点硬错误、坏复合赋值硬错误。
- `accept.sh`（第 1 期）：**7/7 PASS**。
- `accept_s2.sh`（第 2 期）：**11/11 PASS**。

## 开发过程中发现并修掉的问题

- 词法器最初把 `%` 同时当作 SA 宏局部名的前缀，导致 `7 % 2` 被误切为
  `7 / 2 %2`（`%2` 成标识符），表达式被当成普通 SA 行透传。
  已把 `%` 从标识符字符中移除，固定为取模运算符；含 `%name` 的普通 SA 行仍透传，
  表达式里的 `%name` 登记为边界。修正后实测 `x = 7 % 2` → `srem 7, 2`，
  `sa check` 通过、退出码 4（1+3）符合预期。

## 边界清单（撞到即停下报告，详见 SA2-DESIGN.md §15）

1. 浮点字面量 / 浮点指令 → `FloatOutOfScope` 硬错误。
2. `&&` / `||` / `? :` / 位运算等不在运算符表 → 原文透传，`sa check` 响亮拒绝。
3. `for (init; cond; step)`、带逗号的伪条件 → `BadCondition`。
4. `return a + b`：不在本期范围（仅赋值右值与条件）→ 原文透传，`sa check` 拒绝；
   需先写 `r = a + b` 再 `return r`。
5. 带 `as <type>` 后缀或内联 `load slot+0` 的复合表达式：解析失败即透传，由 `sa check` 裁判。
6. 表达式中的 `%name`：`%` 固定为取模，作为边界；普通 SA 行不受影响。
7. `x +=` 等缺右值 → `BadCompoundAssign` 硬错误。
8. 第 1、2 期全部边界继续有效。

## 本期不做

无符号 / 浮点运算、类型推导、布尔代数、跨基本块值合并（phi）、`return` 表达式、
宏内表达式、全量扫描、编译器 / 全管线集成。
