# SA2 第 28 段：struct 字段点访问（用户 2026-12-03 亲令「struct 要增强，通过点号获取属性」）

分支 `sa2`，起点 `1a2c80bc`（第 27 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §77–81、
新验收脚本 / 语料，以及四个旧 accept 脚本的**新形态排除项**；
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；Python 复跑产生的 `__pycache__` 已清除，`harden2/final-check.txt`
的缓存命中波动已还原。

## 0. 结论摘要

1. **纯结构下降、零新语义**：`p.x` → `load p+OFF as i64`，
   `p.x = expr` → `store p+OFF, expr as i64`；接收者必须由源码内 struct
   字面量绑定，字段名 / 8 字节槽偏移 / 类型只取第 24 段声明，段 25 的
   `.len` / `.ptr` 先例原样保留。
2. **逐字节相同**：用户原例改写版 `compare/c05_field.sugar.sa2` 的展开产物
   与手写偏移版 `compare/c05_struct_field.expanded.sa` **逐字节完全相同**
   （15 行、含头注释），`sa check` 通过；两边 `sa build` 出的可执行文件
   运行退出码均为 **7**。
3. **验收全绿（本段口径）**：展开器单测 **133/133**（120 基线 + 13 新增
   `segment28`）；13 个 accept 脚本全部 0 fail（新 `accept_struct_field.sh`
   **130/0**）；harden1 8/8、harden2 9/9 + runtime `(32, "")`；三利用率文件
   `verify=true`、探针 `(32, "")`；109 份无新形态 `.sa2` 的 v7/v8 对照零差异。
4. **负例 12 条**：未声明接收者、未知字段、点链、struct 类型字段（读 / 写）、
   非 struct 绑定写入、坏上下文等全部 rc=1、具名错误 + 源行号。
5. **行数如实登记**：手写偏移版 11 → 第 24 段字面量版 10 → 本段点访问版
   **10**。字段读写原本就是一行，收窄为 0 行；本段收益是书写形态与逐字节
   等价，不为凑行数偷偷加糖。
6. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt。
   点访问属可写性，探底语料没有用新糖改写的 `.sa2`，不计分子。

## 1. 用户原例：改写前后对照

改写版（`compare/c05_field.sugar.sa2`，作者行 10）：

```
struct P { x: i64, y: i64 }
@main() -> i32:
L_ENTRY:
    let p = P { x: 3, y: 4 }
    x = p.x
    y = p.y
    x2 = x + y
    p.x = x2
    r = p.x
    return r
```

手写偏移版（`compare/c05_struct_field.sugar.sa2`，作者行 10）对应四处：
`x = load p+0 as i64`、`y = load p+8 as i64`、`store p+0, x2 as i64`、
`r = load p+0 as i64`。本段把四点各替换为一行点访问，偏移与类型由
`struct P { x: i64, y: i64 }` 固定，`OFF(x)=0`、`OFF(y)=8`。

| 形态 | 作者行（去空行 / 纯注释） | 展开 SA 行 | 与手写版字节对照 |
|---|---:|---:|---|
| SLA 原版（`c05_struct_field.sla`） | 6 | — | — |
| SA2 手写偏移原版（`c05_struct_field.sa2`） | 11 | 15 | oracle |
| 第 24 段字面量版（`c05_struct_field.sugar.sa2`） | 10 | 15 | 逐字节相同 |
| **第 28 段点访问版（`c05_field.sugar.sa2`）** | **10** | **15** | **逐字节相同** |

展开产物逐行：

```
p = stack_alloc 16
store p+0, 3 as i64
store p+8, 4 as i64
x = load p+0 as i64
y = load p+8 as i64
__sa2_e_0 = add x, y
x2 = __sa2_e_0
store p+0, x2 as i64
r = load p+0 as i64
return r
```

- `cmp -s compare/c05_field.sugar.expanded.sa compare/c05_struct_field.expanded.sa` → 0（零差异）。
- `sa check`：两边均 ok；`sa build` 两份展开产物 → 两个可执行文件 → 退出码均 7。
- 行数：字段访问本身 4 行对 4 行，**净减 0 行**；整文件相对手写偏移版
  11→10 的 1 行收益全部来自第 24 段字面量构造，不重复记到本段。

## 2. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| `Ctx` / `StructScope` | `values: StructValue{ name, type_name }` 逐块绑定表；与 struct 声明同规则 push/pop |
| struct 字段段 | `structFieldAccessParts` / `plainAssignEq` / `structFieldDecl` / `lowerStructFieldRead` / `lowerStructFieldWrite` / `hasBadStructFieldSurface`、具名错误族 |
| struct 字面量消费点 | 下降成功后把 LHS 绑定当前声明类型；嵌套 `__sa2_sr_N` 临时量不注册 |
| `parseBlock` | Vec 消费之后、string 扫描之前消费字段读 / 写；string 路径之后加坏上下文扫描；注释里的 `=` 和 `..` 不当作代码 |
| `expander_version` | `sa2-expand-v8` |
| 测试 | 新增 13 个 `segment28` 单测 |

`accept_const.sh` / `accept_struct.sh` / `accept_string.sh` / `accept_vec.sh`
各追加 2 行排除项（`examples/struct_field/*`、`compare/c05_field.sugar.sa2`）。
未碰 `let` / `const` / struct 声明 / string / Vec / 表达式层既有规则。

## 3. 负例清单（均 rc=1、具名错误 + 源行号）

| 负例 | 错误名 |
|---|---|
| `q = call @f()` 后 `y = q.x`（未声明接收者，读） | `StructFieldReceiverNotDeclared` |
| 同上，`q.x = 3`（未声明接收者，写） | `StructFieldReceiverNotDeclared` |
| `struct P { x: i64 }` 后 `y = p.z`（未知字段，读） | `StructFieldUnknown` |
| 同上，`p.z = 3`（未知字段，写） | `StructFieldUnknown` |
| `o.h.a`（点链，读） | `StructFieldChainUnsupported` |
| `o.h.a = 3`（点链，写） | `StructFieldChainUnsupported` |
| `y = o.h`（struct 类型字段，读整个字段） | `StructFieldTypeNotReleased` |
| `o.h = o.h`（struct 类型字段，写整个字段） | `StructFieldTypeNotReleased` |
| `y = call @f(p.x)`（call 实参坏上下文） | `StructFieldBadContext` |
| `y = p.x + 1`（混合表达式坏上下文） | `StructFieldBadContext` |
| `p.x += 1`（复合赋值坏上下文） | `StructFieldBadContext` |
| `if p.x { ... }`（条件坏上下文） | `StructFieldBadContext` |

单元测试另覆盖：`let` / 裸赋值同形、声明顺序偏移、表达式 RHS 与 `as i64`
擦除、多次读写、块作用域（内层绑定不外泄 / 外层绑定在嵌套块可见）、
确定性、string `.len` 的既有诊断不被本段吞掉。

## 4. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **133/133**（120 基线 + 13 `segment28`） |
| `env -u SA_PLUGIN_DEV zig build test` | 350/357 passed、2 skipped、**5 failed**；5 项均为与本段无关的环境 / 其他子系统既有失败，见 §6 |
| `bash experiments/sa2/accept_struct_field.sh` | **130/0**：2 正例 + 1 c05 配对 + 12 负例 + 109 份全量对照 + 6 份同形拒绝件 |
| 其余 12 个 accept 脚本 | 7/7、11/11、8/8、8/8、6/6、7/7、14/14、12/12、118/0、131/0、135/0、136/0，全 0 fail |
| harden | `harden1/check.sh` 8/8；`harden2/check.sh` 9/9（`effective_equal=True`、runtime `(32, "")`） |
| 全量无新形态对照 | 以 `1a2c80bc` 的 v7 展开器为基准：109 份可展开既有 `.sa2` + 6 份同形拒绝件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / native run | 两个正例 check ok、exit=7；c05 改写版与手写版 check ok、build-exe 后 exit 同为 7 |

新正例：`examples/struct_field/basic.sa2`（用户原例，exit 7）、
`examples/struct_field/offsets.sa2`（三字段声明顺序偏移 + 表达式写，exit 7）。

## 5. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / **28** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**。点访问与第 24/25/27 段一样改变的是作者输入
形态，不是生成 SA 的协议行；探底 `.sa2` 语料里没有用点访问改写的行，
按 §44 纪律不计入分子。未为数字放宽任何既有边界。

## 6. `zig build test` 的 5 项失败（与本段无关，如实登记）

| 失败测试 | 原因 |
|---|---|
| `cli_smoke.demos` wasm32 ptr slot 约定 | 缺 `wasm32-wasi` 的 sa_std archive（环境未构建该目标） |
| `wasm_matrix_smoke` | 同一缺失 archive，`build-wasm failed: demos/rosetta/01_hello_world/main.sa` |
| `std_smoke_core.primitives` | `owned.function_sigs.len` 期望 4、实测 6（sa_std 侧计数，与展开器无关） |
| `js_matrix_smoke` | `UnsupportedNpmBinding` / `UnsupportedDtsType`（JS 后端既有形态） |
| `sa_ssh_test` | 系统 sshd key auth / sftp 往返退出码 255（环境服务不可用） |

另有一个 unit-framework 的 `queued_fail.sa` 为框架自检用的**故意失败**样本。
以上失败的文件均未使用 `.sa2` 输入，不经 `src/sa2/expand.zig`；
展开器模块自身 133/133 全绿，accept 计数只增不减（新增 `accept_struct_field.sh` 130/0）。

## 7. 失败 / 缺口登记

1. **作者行数未再下降**（10 → 10）：字段访问原本一行，无法再收窄；已如实登记，
   不偷偷把第 24 段的 1 行收益重复算入本段。
2. **只放行 `i64` 字段**：struct 类型字段的点读 / 点写、多级点链一律响亮拒绝，
   留待后续段；未猜宽度、未推断类型。
3. **只许整条右值与裸写语句**：混合表达式 / call 实参 / 条件 / `+=` 一律拒绝；
   写右值本身可复用既有表达式层（标识符、中缀、call、整字面量）。
4. `.len` / `.ptr` 的非 struct 接收者仍归段 25 诊断，保持既有负例标记不变。
5. 既有边界（浮点、`EXPAND`、构造期 owned 值等）一概不放宽；本段无已知新失败用例。

## 8. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）：未见
`#28844` 单重活独占公告，`HEAVY-RUN.lock` 不存在；Sunny 的 prim_set / mapset
全量 oracle 正在跑（`run-list.sh` + `oracle/run-item.sh`），盒上另有
`sa sla test` 进程。本段全程轻活：单文件 `zig build-exe` 探针、
`zig test src/sa2/expand.zig` 单模块、单文件 expand / `sa check` /
`sa build`+run、Python 源码扫描（ladder / util/account / accept 对照）。
**未**触碰 `HEAVY-RUN.lock`；上述他人进程均非本段启动。`env -u SA_PLUGIN_DEV
zig build test` 是全量测试步，按用户指定口径跑了一次，期间未启动逐 mod 二分。

## 9. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG28.md`（本文件）、
  `experiments/sa2/accept_struct_field.sh`、
  `experiments/sa2/compare/c05_field.sugar.sa2`、
  `experiments/sa2/compare/c05_field.sugar.expanded.sa`、
  `experiments/sa2/examples/struct_field/basic.sa2`、
  `experiments/sa2/examples/struct_field/offsets.sa2`；
  `SA2-DESIGN.md` 新增 §77–81。
- 修改：`src/sa2/expand.zig`；`accept_const.sh` / `accept_struct.sh` /
  `accept_string.sh` / `accept_vec.sh` 各追加 2 行新形态排除项。
- 未碰：`experiments/asm_exp/RESULT_ALL_DEMOS.md` 既有改动、
  `experiments/sa2/bloat_survey.py`、`harden2/final-check.txt`（已还原）、
  第 23/24/25/26/27 段原始对照产物。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；完工即停，等主会话验收。
