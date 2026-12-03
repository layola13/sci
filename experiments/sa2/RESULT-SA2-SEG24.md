# SA2 第 24 段：struct 字面量初始化糖（用户 2026-12-03 亲口放行）

分支 `sa2`，起点 `b7c8af2d`（第 23 段），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig` 与其验收脚本 / 语料 / DESIGN，
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；Python 复跑产生的 `__pycache__` 已清除。

## 0. 结论摘要

1. 选定语法：文件/块作用域 `struct NAME { field: TYPE, ... }` 声明 +
   赋值右值 `let p = P { x: 3, y: 4 }`（裸赋值同形），TYPE 仅 `i64`
   与已声明 struct 名。理由与设计细节见 `SA2-DESIGN.md` §61–65。
2. 下降回 c05 手写形态：`p = stack_alloc 16` + `store p+0, 3 as i64`
   + `store p+8, 4 as i64`；**c05 新糖版展开产物与手写版逐字节相同**，
   `sa check` 通过、`sa run` 退出码同为 7。
3. 求值顺序钉死为**声明顺序**（不是书写顺序）；缺字段裁定为**显式确定性
   全零填充**（逐字段发 `store base+8*i, 0 as i64` / `0 as ptr`）。
4. 验收全绿：`zig test` **95/95**（82 基线 + 13 新增）；八期脚本
   7/11/8/8/6/7 + harden1 8/8 + harden2 9/9 + memaddr 14/14 + let 12/12
   + const 118/0 + 新 struct 脚本 **131/0** 均不退化。
5. 梯子复跑：仍为 **13,406 / 41,998 = 31.92%**，增量 **0 行 / 0 pt**。
   struct 声明/字面量在探底语料里为 0 行实据，是可写性而非解锁，未计分子。

## 1. 缺口如实登记：现行 SA2 没有 struct 声明面

第 20/21 段普查的 `.sa2` 语料（111 份，含 `/home/ctyun/sa2-probe`）中
`struct` 声明为 **0 条**；唯一的 `struct P { x: i32, y: i32 }` 出现在
`compare/c05_struct_field.sla`，是 SLA 侧语法，不是 SA2 输入。
故本段引入**最小声明形态**（§2）作为先决条件，不把新形态倒算成既有语料解锁。
字段名→偏移**只**从本 `.sa2` 文件可见声明解析，查不到即带行号响亮拒绝，
不静默猜偏移。

## 2. 选定语法、下降规则与理由

- 声明（单行或 `struct NAME {` / 每字段一行 / `}`；声明位；零字节输出）：

  ```
  struct P { x: i64, y: i64 }
  struct O { h: Inner, n: i64 }
  ```

  TYPE 只收 `i64` 或**此前已声明**的 struct 名。其他类型一律
  `StructFieldTypeUnsupported` / `StructFieldTypeUndeclared`：c05 手写侧只证明
  了「每字段 8 字节槽 + `as i64`」这一种形状，SA 寄存器为 64 位标量，无类型
  推导时给 `i32`/`ptr` 猜 4 字节槽就是静默改语义。
- 字面量（单行，仅赋值右值）：

  ```
  let p = P { x: 3, y: 4 }
  o = O { n: call @f() + 1, h: I { a: 2 + 3 } }
  ```

  字段值走既有表达式层（整字面量/标识符/中缀/三元/call/memory_addr），
  可写可选 `as i64`（擦除）；struct 类型字段只收同类型的嵌套字面量。
- 下降：发 `base = stack_alloc 8*n`，再按**声明顺序**逐字段发
  `store base+8*i, operand as i64`（struct 字段为 `as ptr`，存内层记录地址）。
  嵌套字面量在其外层字段轮到时递归下降，分配与内层 store 先于外层该字段
  的 store。生成行是 `.generated`，不参与 phase-2 auto-`!`；
  `expander_version` 由 `sa2-expand-v4` 升到 `sa2-expand-v5`（缓存键失效）。
- **求值顺序**：按声明顺序，与字面量书写顺序无关。例：
  `P { y: call @f(), x: 1 + 2 }` 先算 `add 1, 2` 存 `+0`，再算 `call` 存 `+8`。
- **缺字段裁定**：许缺省，但只能确定性全零填充——未写字段显式发
  `store base+8*i, 0 as i64`（struct 字段 `0 as ptr`），绝不依赖
  `stack_alloc` 的未定义初值；未知字段/重复字段仍响亮拒绝，不把拼写错误
  伪装成缺省。

SLA 编译器实际把 c05 的 `i32` 字段按 4 字节布局发射（`c05.gen.sa` 的
`store tmp_0+0/4 ... as i32`），本糖对齐的是 **SA2 手写侧 c05 的形状**；
两边同语义、退出码一致。这一布局差异登记为已知边界，不混为一种糖。

## 3. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| `:94–104` | `Ctx.struct_scopes`：每 `parseBlock` 一张表，块尾/错误路径弹出 |
| `:1460–1478` | `StructField` / `StructDecl` / `StructScope`，8 字节槽常量 |
| `:1480–1632` | `struct` 词法、作用域查找、具名错误、`{`/`,`/`:` 的分层扫描 |
| `:1635–1725` | 声明解析：单行/多行、字段类型/重复/重定义检查，零字节输出 |
| `:1727–1866` | 字面量解析、标量值降低、递归下降、未知/重复/类型不符检查 |
| `:1868–1885` | 坏上下文扫描（条件/call 实参/混合表达式等） |
| `:2199–2227` | `parseBlock` 集成：声明消费 + 字面量赋值下降，先于 if/循环识别 |
| `:2577` | `expander_version = "sa2-expand-v5"` |

 DESIGN 新增 §61–65（`SA2-DESIGN.md:1329` 起）。未碰 `let`/`const`/表达式层
 既有规则（除 `accept_const.sh` 的全量对照基准更新，见 §5）。

## 4. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **95/95**（82 基线 + 13 `segment24` 用例，含字节形状、声明顺序、嵌套/表达式/call、缺字段零填充、全部拒绝类、块作用域、确定性） |
| `bash experiments/sa2/accept_struct.sh` | **131/0**：4 正例 + 1 配对例 + 11 负例 + 109 份全量对照 + 6 份旧拒绝件状态一致 |
| 八期验收 | `accept.sh` 7/7、`accept_s2.sh` 11/11、`accept_ternary.sh` 8/8、`accept_expr.sh` 8/8、`accept_bitwise.sh` 6/6、`accept_unsigned.sh` 7/7 |
| harden | `harden1/check.sh` 8/8、`harden2/check.sh` 9/9（`effective_equal=True`、runtime `(32, "")`） |
| memaddr / let / const | `accept_memaddr.sh` 14/14、`accept_let.sh` 12/12、`accept_const.sh` **118/0**（6 正例 + 9 负例 + 97 对照 + 6 状态一致；见 §5） |
| 全量无新形态对照 | 以 `b7c8af2d` 的 v4 展开器为基准，109 份可展开既有 `.sa2` + 6 份边界件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / `sa run` | 4 个新正例与 c05 糖化例全部 check ok；退出码 7 / 11 / 16 / 7 / 7 与设计值一致 |

新正例（均在 `examples/struct/`）：`basic`(7)、`nested`(11)、`expr_field`(16)、
`missing`(7)。配对例：`compare/c05_struct_field.sugar.sa2` →
`.sugar.expanded.sa`，与手写 `c05_struct_field.expanded.sa` **逐字节相同**。
11 个负例覆盖：未知字段、字面量重复字段、声明重复字段、`as i32` 类型不符、
字符串值、嵌套类型不符、不支持字段类型、`if P {` 坏上下文、call 实参坏上下文、
混合表达式、未声明类型；全部 rc=1 且带错误名与源行号。

### c05 作者行数（题目指定的对照口径）

| 形态 | 作者行（去空行/纯注释） |
|---|---:|
| SLA 原版 | **6** |
| SA2 手写原版 | **11** |
| SA2 新糖版 | **10** |

构造段本身由 3 行（`stack_alloc` + 2 `store`）降到 1 行 `let`（若把声明计入为 2 行），
但整文件仅 11→10，**未达到「明显向 6 靠拢」**。如实登记原因：c05 余下的
`load p+0/p+8`、写回和取结果都是字段访问/赋值，本段只放行 struct 字面量
初始化，`p.x` 一类的字段访问糖未放行（一段一事）；不为凑行数偷偷加糖。
这是本段唯一未完全达标的用户期望项，留待后续单独裁决。

## 5. 对既有 `accept_const.sh` 的必要修正

第 23 段的 `compare/c01_arith.sa2` 等文件开始使用 `const`，而
`accept_const.sh` 的全量对照仍钉在 const 之前的 v3（`bb4e0baa`）作 oracle，
这些文件在 v3/v4 间本就不同 —— 这是第 23 段遗留的脚本陈旧，非本段引入。
本段把 oracle 前移到**紧邻前驱** `b7c8af2d`（v4）并把标签改为 v4/v5，
同时在扫描域排除新形态文件（`examples/struct/*` 与 c05 糖化配对例）。
修正后该脚本 118/0；语义仍是「无新形态语料 v4/v5 逐字节一致」。

## 6. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19（当前） | **13,406** | **31.92%** |

第 23 段终态为 13,406 / 41,998 = 31.92%，本段 **0 行 / 0 pt 变化**。
struct 声明与字面量在探底语料里 0 行实据，按既有纪律不计入 §44 分子；
未为数字放宽任何既有边界。

## 7. 失败 / 缺口登记

1. **作者行数未明显向 6 靠拢**（整文件 11→10）：字段访问糖不在本段范围，
   见 §4。构造段 3→1 是本糖的实际收益。
2. **声明面缺口**：SA2 原本无 struct 声明，本段新引入最小形态；不是既有
   语料解锁，覆盖率 0 增量。
3. **仅 `i64` 槽**：`i32`/`ptr` 等声明类型响亮拒绝；SLA 的 4 字节字段布局
   与 SA2 手写侧 8 字节槽不同，未混用、未猜宽度。
4. **字面量单行**：多行字面量、混合表达式、call 实参、条件、三元臂等
   下降不了的上下文一律拒绝；嵌套字面量只在 struct 类型字段位放行。
5. 既有边界（浮点、`EXPAND`、构造期 owned 值等）一概不放宽；本段没有
   已知失败用例。
