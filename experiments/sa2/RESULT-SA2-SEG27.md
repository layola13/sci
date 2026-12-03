# SA2 第 27 段：Vec 方法糖（收窄形态，R2220 全票 10-0 放行）

分支 `sa2`，起点 `071cad1d`（第 26 段提交），**只本地提交、不 push**。
由 cb-supervisor 在第 26 段结束后自动拉起。本段只改展开器
`src/sa2/expand.zig` 中与 Vec 声明 / 方法下降相关的路径、EXPAND 版本、
DESIGN 新增 §72–76、新验收脚本 / 语料，以及三个旧 accept 脚本的**新形态排除项**。
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；Python 复跑产生的 `__pycache__` 已清除。

## 0. 结论摘要

1. **语法**：`vec NAME i64` / `vec NAME DeclaredStruct` 一条声明零字节输出；
   `NAME.new()` 构造显式绑定的 Vec 值；`push / len / ptr / get / set`
   只作用于该显式绑定。元素类型 token 集合与 struct 段 §62 相同（i64 / 已声明
   struct），未声明接收者带行号响亮拒绝，不推断类型 / 所有权 / 临时量。
2. **下降与 c06 逐字节相同**：配对例 `compare/c06_vec.sugar.sa2` 展开产物与
   手写 `compare/c06_vec.expanded.sa` **逐字节完全相同**（含头注释与 `@import`），
   `sa check` 通过，native 退出码 **9 / 9** 与第 23 段基线一致。
3. **c06 作者行 24 → 19**（SLA 8）：收窄 5 行（-20.8%），未达到 8；如实登记
   原因（§4）。展开 SA 行 **27 → 27**（字节相同，必然同行数）。
4. **验收全绿**：`zig test` **120/120**（108 基线 + 12 新增 `segment27`）；
   12 个 accept 脚本全 0 fail（含新 `accept_vec.sh` **136/0**）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；三利用率文件 `verify=true`；
   119 份既有 `.sa2` v6/v7 展开逐字节一致、6 份同形响亮拒绝。
5. **梯子零变化**：13,406 / 41,998 = **31.92%**。探底语料 6 份生成 `.sa`、
   **0 份 `.sa2`**、**0 行** Vec 声明，故 Vec 声明面实际解锁 **0 行 / 0 pt**。
   第 22 段量得的 1,244 行 / 2.962 pt 是严格口径**上限**，未冒充兑现值（§5）。

## 1. 语法与下降规则

完整设计见 `SA2-DESIGN.md` §72–76。要点：

- 声明（单行、声明位、零字节输出，按块建表 / 块尾弹出）：

  ```
  vec V i64
  vec V P            # P 必须此前已声明为 struct
  ```

  允许 token 仅 `i64` 与已声明 struct 名（与 struct 段 §62 同一口径）。
  `i32/ptr/u64/u8` → `VecElemTypeUnsupported`，未知类型 → `VecElemTypeUndeclared`，
  同作用域重复 → `VecRedefinition`，非声明位 → `VecNotDecl`，残缺 →
  `VecMissingName` / `VecMalformed`。`.sa2` 中已有的普通寄存器名 `vec`
  （`vec = alloc Vec_SIZE`，见 `harden2/vec.sa2`）按完整 `vec NAME ELEM` 形状
  判定，不被误认为声明，逐字节透传。

- 方法表（整条赋值右值；`set` 为裸语句）：

  | 糖 | 下降 |
  |---|---|
  | `v = V.new()` | `v = call @sa_vec_new()` |
  | `v = v.push(x)` | `v = call @sa_vec_push(^v, x, W)` |
  | `n = v.len()` | `n = load v+Vec_len as u64` |
  | `p = v.ptr()` | `p = load v+Vec_ptr as ptr` |
  | `x = v.get(base, i)` | `pN = ptr_add base, i*W` + `x = load pN+0 as T` + `!pN` |
  | `v.set(base, i, x)` | `pN = ptr_add base, i*W` + `store pN+0, x as T` + `!pN` |

- 接收者 `v` 必须由前面某条 `NAME.new()` 显式构造并绑定；`new` 的接收者
  必须是已声明的 `NAME`。查不到即 `VecUndeclaredReceiver`，带行号 rc=1。
  未声明站点继续写裸 `sa_vec_*` 协议，本段不碰。
- 宽度 / 存取类型由已声明元素类型固定，**不推断**：`i64` 用 c06 手写侧的
  4 字节 `i32` 槽（W=4、T=`i32`，与 `@sa_vec_push(..., 4)` / `load ... as i32`
  完全一致），已声明 struct 用 §24 的 8 字节指针槽（W=8、T=`ptr`）。
  `i` 限非负十进制整字面量，`base` 限标识符，实参限标识符 / 整字面量；
  `pN` 为确定性 `p0/p1/...`（c06 三个读回恰为 `p0/p1/p2`），不追踪临时量。
- `new` 行以被跟踪赋值发出，阶段 2 在作用域出口补 `!v`，复现 c06 的 `!v`；
  `get` / `set` 的 `!pN` 由下降行显式发出。生成行不重复触发 auto-!。
- format 全链、Vec 字面量、迭代器糖不在范围；展开器不生成 `FORMAT_*` 指令。
  方法出现在条件 / call 实参 / 混合表达式 / 三元臂 / 嵌套调用等上下文
  一律 `VecMethodBadContext` / `VecMethodMalformed`，未知方法
  `VecMethodUnsupported`。
- `expander_version` 由 `sa2-expand-v6` 升到 **`sa2-expand-v7`**（缓存键失效）。

## 2. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| `Ctx` 字段 | `vec_scopes`（逐块声明/值表）、`vec_temp_counter`（确定性 `pN`） |
| Vec 段 | `VecDecl` / `VecValue` / `VecScope`、声明解析、作用域查找、具名错误族、`vec NAME ELEM` 形状判定、方法解析与下降、坏上下文扫描 |
| `parseBlock` | 逐块 push/pop `vec_scopes`；声明消费（struct 之后）；方法消费（string 扫描之前） |
| `expander_version` | `sa2-expand-v7` |
| 测试 | 新增 12 个 `segment27` 用例（字节形状、len/ptr、get/set、struct 元素、let 同形、c06 字节对照、拒绝类、块作用域、确定性） |

未碰 `let` / `const` / struct / string / 表达式层既有规则；
`accept_const.sh` / `accept_struct.sh` / `accept_string.sh` 只追加
`examples/vec/*` 与 `compare/c06_vec.sugar.sa2` 两条新形态排除项
（与第 24/25 段做法一致）。

## 3. c06 改写前后三列数字

计数口径：作者行 = 去空行 / 去纯注释行；SLA 作者行取 `compare/c06_vec.sla`。

| 形态 | SA2 作者行 | 展开 SA 行 | 与手写版字节对照 |
|---|---:|---:|---|
| SLA 原版 | 8 | — | — |
| SA2 手写协议版 `c06_vec.sa2` | 24 | 27 | oracle（基准） |
| SA2 新糖版 `c06_vec.sugar.sa2` | **19** | **27** | **逐字节相同**（`cmp` 通过，含头注释 / `@import`） |

- 作者行：24 → 19，收窄 **5 行 / -20.8%**；SLA 为 8，仍差 11 行。
- 展开行：27 → 27；字节对照：`cmp -s c06_vec.expanded.sa
  c06_vec.sugar.expanded.sa` 返回 0（零差异）。
- `sa check`：两边均 ok；native build+run：两边退出码均 **9**（第 23 段基线）。
- 改写触发的净减 5 行来自：`base = load v+Vec_ptr as ptr` → `base = v.ptr()`
  （0），三组 `ptr_add`/`load`/`!p` 共 9 行 → 3 行 `v.get(base, i)`（-6），
  外加 1 行新声明（+1）。`new` / 3 次 push / 求和 / 返回保持原形态，
  这是换取逐字节相同所必需。

## 4. 缺口如实登记

1. **作者行未达到 8**（24 → 19）：逐字节相同要求保留 `a/b/c` 标量临时与
   `s = t` 展示行；用 Vec 字面量把三次 push 压成一条可再减 2 行，但 Vec
   字面量明确不在本段放行范围，不为凑行数偷偷加糖。
2. **元素类型只有 i64 / 已声明 struct**：`i32` 声明响亮拒绝；c06 的 4 字节
   `i32` 槽是「手写协议同形」的固定形状，不把 `i32` 开放成可声明元素类型。
3. **只支持整条赋值右值与裸 set**：条件 / call 实参 / 混合表达式 / 三元臂
   一律拒绝；未声明站点只能写裸协议（本段零改写）。
4. **`v.get(base, i)` 需显式 base**：不做 base 的声明追踪（否则等于类型 / 临时量
   追踪），因此要一行 `base = v.ptr()` 和末尾 `!base`。
5. format 全链、Vec 字面量、迭代器糖零实现；本段无已知失败用例。

## 5. 梯子复跑与 Vec 声明面实际解锁

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / **27** | **13,406** | **31.92%** |

**本段 0 行 / 0 pt 变化**，实据如下：

| 实据项 | 实测 | 来源 |
|---|---:|---|
| 探底语料文件 | 6 份生成 `.sa`，**0 份 `.sa2`** | `/home/ctyun/sa2-probe` 目录扫描 |
| 探底 `.sa` 中 `vec NAME ELEM` 声明行 | **0 行** | 逐行正则扫描 6 份文件 |
| 仓库 `.sa2` 中 Vec 声明行（糖例与 examples 除外） | **0 行** | 逐行正则扫描 |
| 第 22 段 Vec 严格口径命中（**上限，非兑现**） | 1,244 行 / 2.962 pt | `survey_str_vec.py` 本段复跑 |
| 接收者可判 / 不可判（上限口径） | 620/1,107 = 56.01% / 487/1,107 = 43.99% | 同上 |

**裁定**：梯子只统计生成 SA 中「作者侧有对应糖形态」的行。Vec 糖改变作者输入
形态，不改变生成 SA 的协议行；探底语料里没有用新糖改写的 `.sa2`（0 份），
声明行实据为 0，故实际解锁 **0 行**。1,244 行是覆盖天花板，不得当承诺值，
本段未为数字放宽任何边界。

## 6. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **120/120**（108 基线 + 12 `segment27`） |
| `bash experiments/sa2/accept_vec.sh` | **136/0**：2 正例 + 1 c06 配对 + 8 负例 + 119 份全量对照 + 6 份同形拒绝 |
| 八期验收 | `accept.sh` 7/7、`accept_s2.sh` 11/11、`accept_ternary.sh` 8/8、`accept_expr.sh` 8/8、`accept_bitwise.sh` 6/6、`accept_unsigned.sh` 7/7 |
| harden | `harden1/check.sh` 8/8、`harden2/check.sh` 9/9（`effective_equal=True`、runtime `(32, "")`） |
| memaddr / let / const / struct / string | 14/14、12/12、118/0、131/0、135/0，均不退化 |
| 全量无新形态对照 | 以 `071cad1d` 的 v6 展开器为基准：119 份可展开既有 `.sa2` + 6 份边界件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / native run | `basic`=11、`struct_elem`=1、c06 糖版与手写版 check ok 且退出码同为 9 |

新正例（`examples/vec/`）：`basic`（push/len/get/set 全用，exit 11）、
`struct_elem`（struct 元素 8 字节槽，exit 1）。配对例：
`compare/c06_vec.sugar.sa2` → `c06_vec.sugar.expanded.sa`，与手写
`c06_vec.expanded.sa` 逐字节一致。

## 7. 负例清单（均 rc=1、具名错误 + 带源行号）

| 负例 | 错误名 | 源行号断言 |
|---|---|---:|
| `x = call @f()` 后 `n = x.len()`（未声明接收者） | `VecUndeclaredReceiver` | line 4 |
| `vec V i64` 同作用域重复声明 | `VecRedefinition` | line 4 |
| `vec V Nope`（元素类型未声明） | `VecElemTypeUndeclared` | line 3 |
| `vec V i32`（元素类型不支持） | `VecElemTypeUnsupported` | line 3 |
| `call @f(v.push(a))`（坏上下文） | `VecMethodBadContext` | line 3 |
| `n = v.foo()`（未知方法） | `VecMethodUnsupported` | line 5 |
| `v.get(p, 1 + 2)`（表达式实参） | `VecMethodMalformed` | line 5 |
| `z = v.set(p, 0, 1)`（set 赋值形态） | `VecMethodBadContext` | line 5 |

单元测试另覆盖：`vec` 非声明位、残缺声明、条件里的 `v.len()` 坏上下文、
内层块声明不外泄 / 外层声明在嵌套块可见、重复展开确定性。

## 8. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`：未见 `#28844`
单重活独占公告；Sunny 的 prim_set dr4 基线于 11:55 报进行中。本段全部为
轻活：单文件 `zig build-exe` 探针、`zig test` 单模块、单文件 expand /
`sa check` / native `sa build`+run、Python 源码扫描（ladder / survey /
account / 对照脚本）。**未**启动全量 `zig build`、`sa sla check` fresh check
或逐 mod 二分，未触碰 `HEAVY-RUN.lock`。

## 9. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG27.md`（本文件）、
  `experiments/sa2/accept_vec.sh`、`experiments/sa2/compare/c06_vec.sugar.sa2`、
  `experiments/sa2/compare/c06_vec.sugar.expanded.sa`、
  `experiments/sa2/examples/vec/basic.sa2`、
  `experiments/sa2/examples/vec/struct_elem.sa2`；
  `SA2-DESIGN.md` 新增 §72–76。
- 修改：`src/sa2/expand.zig`；`accept_const.sh` / `accept_struct.sh` /
  `accept_string.sh` 各追加 2 行新形态排除项。
- 未碰：`experiments/asm_exp/RESULT_ALL_DEMOS.md` 既有改动、
  `experiments/sa2/bloat_survey.py`、`experiments/sa2/compare/c06_vec.sa2`
  （未声明的手写站点保持裸协议）、第 23/26 段原始对照产物。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；停手等主会话验收推送。
