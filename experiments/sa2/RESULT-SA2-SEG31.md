# SA2 第 31 段：函数调用与定义去汇编化（用户 2026-12-03 定 SA2 定位：不求 Lua 式全面，但消灭汇编味道、做人类可读的小学习语言）

分支 `sa2`，起点 `1abac441`（第 30 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §92–96、
新验收脚本 / 语料，以及七份带全量扫描的旧 accept 脚本的**新形态排除项**；
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；Python 复跑产生的 `experiments/sa2/__pycache__` 与
`experiments/sa2/util/__pycache__` 已清除；`harden2/final-check.txt` 的
缓存命中波动已还原。

## 0. 结论摘要

1. **纯结构下降 / 纯插入、零新语义**：表达式位置 `r = take(sl)` 下降为
   `r = call @take(sl)`；裸语句 `take(sl)` 仅当被调函数源码签名返回
   `void` / `unit` 时下降为 `call @take(sl)`；裸定义 `main() -> i32:` 在展开时
   补回 `@`。三种下降的产物都与手写 SA 版**逐字节相同**，不引入新指令、
   新类型、新所有权规则。
2. **用户两块目标全过**：string 例块二改写版（裸 `main()` + `r = take(sl)`）
   与已提交的 `@/call` oracle **逐字节相同**，`sa check` ok，`sa build-exe`
   后运行 **退出码 5**；原显式 `@/call` 写法展开仍与 oracle 逐字节相同。
3. **硬约束守住**：既有 `call @` 写法与 `@` / `@export` 定义全部保持可用；
   130 份既有 `.sa2` 的 v10/v11 展开零差异，6 份同形拒绝件行为不变。
4. **验收全绿**：展开器单测 **178/178**（160 基线 + 18 新增 `segment31`）；
   16 个 accept 脚本全 0 fail（新 `accept_call.sh` **148/0**）；
   `env -u SA_PLUGIN_DEV zig build test` **394/403 passed、4 skipped、5 failed**
   （动手前基线 393/403、4 skipped、6 failed：通过数 +1、失败数 -1）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；三利用率文件 `verify=true`、
   探针 `(32, "")`；全量无新形态对照零差异。
5. **负例三类各一**：未声明函数名当调用、非 void 裸调用、与变量同名的调用名，
   全部 rc=1、具名错误 + 源行号，不自动造临时变量吞掉返回值。
6. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt，如实报告不凑数。

## 1. 用户例块二与既有写法的逐字节对照

改写版 `compare/c07_call.seg31.sugar.sa2`（`@take(sl: string)` 显式头 + 裸
`main() -> i32:` + `r = take(sl)`）展开产物与第 25 段已提交的
`compare/c07_string.sugar.expanded.sa` **逐字节相同**（含头注释与 `@import`）；
原显式写法 `compare/c07_string.seg29.sugar.sa2` 展开亦与该 oracle 逐字节相同。
两版 `sa check` 均 ok，改写版 `sa build-exe` 后运行 **退出码 5**。

关键展开行（与 oracle 一致）：

```
@take(sl: ptr) -> i64:
L_ENTRY:
    n = load sl+Slice_len as u64
...
@main() -> i32:
L_ENTRY:
    ...
    r = call @take(sl)
    return r
```

本段没有触碰 `: string` → `: ptr` 擦除、字面量 `store sl+Slice_len, 4 as u64`、
phase-3 的 `__sa2_e_0 = add r0, 1` 与 scope-exit `!sl`；唯一变化是作者把
`call @` 与 `@main` 写成人类可读形态，展开器补回同一字节。

## 2. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| 顶部注释 / `Ctx` | 新增 Phase 10 说明；`funcs` 函数签名表与 `var_names` 变量表 |
| `parseFuncHeader` / `isFunctionHeader` | 统一识别显式 `@` / `@export` / 裸函数头，给出名字、`returns_unit` 与参数体 |
| `parseCallShape` / `callSurface` / `lowerCall` | 认 `IDENT(args)` 整条右值与裸语句两种糖面；内置指令形态豁免；下降为 `call @IDENT(args)` 的 `.raw` 行 |
| `prescanFunctionsAndVars` | 文件级预扫描函数签名与变量 / 参数名，允许调用点在前、声明在后 |
| `parseBlock` 函数头分支 | 裸头补回 `@`，在 `: string` 擦除之后执行；入口标签判定沿用第 30 段 |
| `parseBlock` 语句分支 | `store` 识别前截获调用糖面；三类不可证调用响亮拒绝 |
| 错误族 | `CallTargetUndeclared` / `CallResultDiscarded` / `CallNameAmbiguous` |
| `expander_version` | `sa2-expand-v11`（缓存键失效） |
| 测试 | 新增 18 个 `segment31` 单测 |

下降行用 `.raw` 发出，所以 phase-2 的 `declName` / 自动 `!` / `transfer` /
`return` 所有权跟踪与手写 `call @` 版完全一致。参数列表原样拷贝，不解析、
不重排、不造临时。裸调用要求源码签名 `void` / `unit`，不查跨文件信息。

## 3. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **178/178**（160 基线 + 18 `segment31`） |
| `env -u SA_PLUGIN_DEV zig build test` | **394/403 passed、4 skipped、5 failed**（基线 393/403、4 skipped、6 failed；通过数 +1、失败数 -1） |
| `bash experiments/sa2/accept_call.sh` | **148/0**：用户块二 + 显式写法 + 2 正例 + 3 负例 + 内置透传 + 混用 + 130 份全量对照 + 6 份同形拒绝 |
| 其余 15 个 accept 脚本 | 6/6、7/7、8/8、8/8、11/11、12/12、14/14、118/0、125/0、129/0、130/0、131/0、135/0、136/0，全 0 fail |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**（`effective_equal=True`、runtime `(32, "")`） |
| 全量无新形态对照 | 以 `1abac441` 的 v10 展开器为基准：130 份可展开既有 `.sa2` + 6 份同形拒绝件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / `sa build-exe` / `sa run` | 用户块二 exit 5；两正例 exit 6 / 7 |

`zig build test` 的 5 项失败与第 30 段基线同源（wasm archive 缺失、js 后端形态、
`run test` 环境/后端失败、unit-framework 故意失败样本），输入均不经
`src/sa2/expand.zig` 的新路径；失败数较基线还少 1，通过数只增不减。

## 4. 负例清单（均 rc=1、具名错误 + 源行号）

| 负例 | 错误名 |
|---|---|
| 未声明函数名当调用 `r = nosuch(x)` | `CallTargetUndeclared` |
| 非 `void` 函数裸调用 `take(x)` | `CallResultDiscarded` |
| 调用名同时是变量 `f = 1; r = f(f)` | `CallNameAmbiguous` |

单元测试另覆盖：调用点在前声明在后、显式/裸头逐字节等价、`: string` 裸头参数擦除、
多参数原样拷贝、名为 `take` 的已声明函数照常下降、`panic(...)` / 显式 `call @`
透传、结构化块内调用、重复展开确定性。

## 5. 既有形态不变与新形态排除

七份带全量扫描的旧 accept 脚本（`accept_const.sh`、`accept_entry_label.sh`、
`accept_string.sh`、`accept_string_receiver.sh`、`accept_struct.sh`、
`accept_struct_field.sh`、`accept_vec.sh`）各追加两行新形态排除项：
`examples/call/*` 与 `compare/c07_call.seg31.sugar.sa2`。这是为了让旧脚本的
「v(N-1)/v(N) 逐字节对照」只覆盖**没有使用本段新形态**的语料，避免把新糖
误计入旧段覆盖率；与第 29 / 30 段做法一致。其余 9 个 accept 脚本未改。

新增的三份新形态 `.sa2`（用户块二改写版与两个正例）不进入旧脚本的对照集，
由新 `accept_call.sh` 单独验收。

## 6. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / 28 / 29 / 30 / **31** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**：调用糖与定义去 `@` 改变的是作者输入形态，不是
生成 SA 的协议行；探底 `.sa2` 语料里没有用新形态改写的行，按 §44 纪律不计入
分子。未为数字放宽任何既有边界。

## 7. 失败 / 缺口登记

1. **不做跨文件推断**：callee 必须在同一 `.sa2` 源码内声明；来自 `@import`
   的函数名不会被登记，跨模块调用仍须手写 `call @`。
2. **不解析调用参数**：括号内容原样拷贝到 `call @f(...)`；表达式内部嵌调用
   （如 `r = f(x) + 1`）、多语句参数、字符串字面量参数不是本段糖面，维持
   既有边界。
3. **内置形态豁免**：只豁免 SA 语料里实际以括号形态出现的 `panic(...)` /
   `panic_msg(...)`；已声明的函数（哪怕与 SA 指令同名，如 `take`）照常下降。
4. **变量表偏保守**：全文件任一处同名赋值（含参数）都会让调用名判为歧义并
   拒绝；不做作用域级的精确遮蔽分析，以保持「名字不可证即拒绝」的口径。
5. **SA 所有权边界不变**：`!` / `transfer` / `return` 与构造期 owned 值等
   既有规则一概不放宽；本段无已知新失败用例。

## 8. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）：盒上无
`#28844` 单重活独占公告，`HEAVY-RUN.lock` 不存在；此前小火车 splice89
fresh check 已广播结束。本段全程轻活：单文件 `zig build-exe` 探针、
`zig test src/sa2/expand.zig` 单模块、单文件 expand / `sa check` /
`sa build-exe` + run、Python 源码扫描（ladder / util/account / 全量对照）。
**未**启动 `sa sla check` fresh check 或逐 mod 二分，未触碰 `HEAVY-RUN.lock`；
盒上他人进程均非本段启动。`env -u SA_PLUGIN_DEV zig build test` 是全量测试步，
按用户指定口径跑了一次。

## 9. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG31.md`（本文件）、
  `experiments/sa2/accept_call.sh`、
  `experiments/sa2/compare/c07_call.seg31.sugar.sa2`、
  `experiments/sa2/examples/call/{expr,void_call}.sa2`；
  `SA2-DESIGN.md` 新增 §92–96。
- 修改：`src/sa2/expand.zig`；七份旧 accept 脚本各追加 2 行新形态排除项。
- 未碰：`experiments/asm_exp/RESULT_ALL_DEMOS.md` 既有改动、
  `experiments/sa2/bloat_survey.py`、第 23–30 段原始对照产物、
  `harden2/final-check.txt`（缓存波动已还原）。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；完工即停，等主会话验收。
