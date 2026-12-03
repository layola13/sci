# SA2 第 41 段：struct 方法（C 风格，结构体块内声明，用户 2026-12-03 裁定）

分支 `sa2`，起点 `68d1d77a`（第 40 段提交），**只本地提交、不 push**。
用户裁定：不是 OOP class；无继承、无覆写、无动态分派、无引用同一性语义；
struct 始终是值。本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增
§132–136、新验收脚本 / 语料，以及既有 accept 脚本的新形态排除项。
未动编译器与 SA 管线其他部分。既有未提交残留不碰、不纳入提交。

## 0. 结论摘要

1. **语法**：方法写在 struct 声明块内，与字段并列，以行首 `fn` 区分；
   方法头 `fn NAME(self: STRUCT[, params]) -> RET:`，方法体为更深缩进的
   普通 SA2 语句。字段声明继续零字节输出；每个方法下降为一个**普通顶层函数**。
2. **命名约定**：`sa_<Struct>_<method>`，与 Vec 方法糖的 `sa_vec_new` /
   `sa_vec_push` 同属 `sa_*` 协议名家族；刻意不用 `__sa2_`（输入保留前缀），
   使手写 oracle 能逐字写出同一个函数名。
3. **逐字节相同**：配对例 `compare/c10_method.sugar.sa2` 的展开产物与手写
   `@sa_P_sum` 顶层函数 + 手写 `call @sa_P_sum(p)` 的
   `compare/c10_method.hand.sa2` **逐字节完全相同**；两边 `sa check` ok、
   `sa run` 退出码同为 **7**。
4. **调用糖**：`x.m(args)` 只对可证为「此前由 struct 字面量绑定」的接收者成立，
   与第 27 段 Vec 的收窄口径一致；接收者作为第一个实参（C 风格），
   不可证 / 未知方法 / 参数不符一律具名响亮拒绝。
5. **验收全绿**：`zig test` **265/265**（256 基线 + 9 新增 `segment41`）；
   23 个 accept 脚本全部 `fail=0`（新 `accept_struct_method.sh` **177/0**）；
   harden1 / harden2 全绿、runtime `(32, "")`；全量无新形态语料 v17/v18
   逐字节一致（158 份对照、9 份同形拒绝）。
6. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt。本段只改作者
   输入形态，不改生成 SA 的协议行，按 §44 纪律不计入分子。

## 1. 语法与命名约定（用户要求覆盖项）

完整设计见 `SA2-DESIGN.md` §132–136。要点：

```
struct P {
    x: i64,
    y: i64,
    fn sum(self: P) -> i64:
        a = self.x
        b = self.y
        t = a + b
        !self
        return t
}
```

- 方法头单行；第一参数必须拼作 `self: <STRUCT>`，类型逐字等于外层 struct 名，
  否则 `StructMethodReceiverMismatch`。其余参数 / 返回类型原样抄入生成的
  顶层函数头，不做类型推断。
- 方法体比方法头更深缩进，直到缩进回退（struct 的 `}` 或下一个字段 / 方法）；
  空行跳过。方法体不写自己的入口标签，展开器统一补 `L_ENTRY:`。
- **命名约定**：`sa_<Struct>_<method>`。避免 `__sa2_` 是因为该前缀在**输入**
  中被保留（第 38 段起），手写 oracle 必须能写出同名的顶层函数。
- 同 struct 内方法名重复 → `StructMethodDuplicate`；下降名与已有顶层函数
  同名 → `StructMethodNameCollision`。

## 2. 与 Vec 方法糖的关系

- **同一收窄纪律**：Vec 要求接收者由 `V.new()` 显式构造并绑定；struct 方法
  要求接收者由 struct 字面量绑定（第 24/28 段）。两者都只认可证的绑定，
  不推断类型 / 所有权 / 临时量，未声明接收者带行号响亮拒绝。
- **同一协议名家族**：Vec 下降为 `sa_vec_new` / `sa_vec_push` / `sa_vec_get`
  等；struct 方法下降为 `sa_<Struct>_<method>`。二者都是普通 `call @...`。
- **同一下降路径**：方法体交普通 `parseBlock`，`self.field` / `self.field = v`
  直接复用第 28 段点访问；调用侧复用第 31 段调用下降的字节形状。
- **互相不干扰**：已知 Vec / string 接收者继续走各自旧路径；本段在 Vec 路径
  之前处理 struct 方法，并在 `isEnumCtorSurface` 中让已知 struct 方法名不再
  被误判为枚举变体构造。Vec 既有负例 / 正例逐字节不变（段 41 回归例）。

## 3. 下降与接收者绑定（实现落点）

| 位置 | 内容 |
|---|---|
| `Ctx` | `method_defs`（文件级方法表，先注册全部方法再下降任何一个，以支持块内互相调用） |
| struct 段 | `StructMethodHeader` / `StructMethodDef`、`parseStructMethodHeader`、`structMethodLoweredName`、`parseStructDecl` 扩展、`emitStructMethod` |
| 调用段 | `lookupStructMethod` / `structMethodNameExists` / `lowerStructMethodCall` / `hasBadStructMethodSurface`；置于 Vec 路径之前 |
| 消歧 | `isEnumCtorSurface` 排除已知 struct 方法名；已知 struct 接收者的未知方法不再按枚举构造解释 |
| `expander_version` | `sa2-expand-v18` |
| 测试 | 9 个新增 `segment41` 用例 |

`self` 在方法体解析期间作为**声明类型的值绑定**注册进当前 struct 作用域，
解析结束即撤销，不外泄；递归 `parseBlock` 的内层作用域通过向外查找看见它。
生成函数头为 `@sa_P_sum(self: ptr) -> i64:`，`L_ENTRY:` 与手写版逐字相同。
指针形参需在返回前显式 `!self`（与手写版一致，满足 SA 无活寄存器检查）。

## 4. 配对举例：逐字节相同与运行一致

| 形态 | 展开 SA | 与手写版字节对照 | `sa check` | `sa run` |
|---|---|---|---|---|
| 手写 oracle `c10_method.hand.sa2` | 15 行 | 基准 | ok | 7 |
| 方法糖 `c10_method.sugar.sa2` | 15 行 | **零差异**（`cmp -s` = 0） | ok | 7 |

手写版写的是 `@sa_P_sum(self: ptr) -> i64:` + `load self+0/8 as i64` +
`call @sa_P_sum(p)`；糖版写的是 struct 块内 `fn sum(self: P)` + `self.x` /
`self.y` + `p.sum()`。两版展开产物完全相同（含头注释）。

`sa build-exe` 对两版展开产物各产出一个可执行文件，运行退出码同为 **7**；
`sa run`（编译并立即执行）两版也同为 7。盒上 `build-exe` 子命令在产出二进制
后仍报 `AccessDenied`（环境副作用，两版一致），二进制本身正常。

新正例：`examples/struct_method/basic.sa2`（字段读，exit 7）、
`examples/struct_method/write.sa2`（字段写，exit 9）。

## 5. 负例清单（均 rc=1、具名错误 + 源行号）

| 负例 | 错误名 |
|---|---|
| 接收者 struct 未声明 / 不可证（`q.sum()`，`q` 非绑定） | `StructMethodReceiverNotDeclared` |
| 方法下降名与已有顶层函数冲突（`@sa_P_sum` + `fn sum`） | `StructMethodNameCollision` |
| 块内方法 `self: Q` 与外层 `struct P` 不符 | `StructMethodReceiverMismatch` |
| 该 struct 未声明的方法（`p.nope()`） | `StructMethodUnknown` |
| 实参数目不符（`p.sum(1)`） | `StructMethodArity` |
| 坏上下文（`p.sum() + 1`） | `StructMethodBadContext` |
| 同块重复方法名（两个 `fn sum`） | `StructMethodDuplicate` |

单元测试另覆盖：字段读 / 写经点访问下降、Vec 糖并存不受影响、重复展开确定性。

## 6. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **265/265**（256 基线 + 9 `segment41`） |
| `bash experiments/sa2/accept_struct_method.sh` | **177/0**：2 正例 + 1 c10 配对 + 7 负例 + 158 全量对照 + 9 同形拒绝 |
| 其余 22 个 accept 脚本 | `accept.sh` 7/0、`accept_s2.sh` 11/0、`accept_ternary.sh` 8/0、`accept_expr.sh` 8/0、`accept_bitwise.sh` 6/0、`accept_unsigned.sh` 7/0、`accept_let.sh` 12/0、`accept_const.sh` 125/0、`accept_struct.sh` 138/0、`accept_string.sh` 142/0、`accept_vec.sh` 143/0、`accept_struct_field.sh` 137/0、`accept_call.sh` 155/0、`accept_sa_block.sh` 155/0、`accept_buffer_index.sh` 163/0、`accept_enum.sh` 171/0、`accept_match.sh` 178/0、`accept_result.sh` 171/0、`accept_string_receiver.sh` 136/0、`accept_entry_label.sh` 132/0、`accept_loop_cond.sh` 146/0、`accept_import_fnptr_call.sh` 157/0，全 0 fail |
| harden | `harden1/check.sh`、`harden2/check.sh` 全绿；runtime `(32, "")` |
| 全量无新形态对照 | 以 `68d1d77a` 的 v17 展开器为基准：158 份可展开既有 `.sa2` + 9 份同形拒绝件逐字节一致，零差异 |
| `sa check` / native run | 两正例与 c10 两版 check ok；c10 两版 `sa run` 均 7 |

重复展开确定性：`segment41` 用例以同一源连展两次，输出逐字节相同。

## 7. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / 28 / 40 / **41** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**。方法与第 24/25/27/28/38/39/40 段一样改变作者输入
形态，不改变生成 SA 的协议行；探底语料没有用方法糖改写的 `.sa2`，按 §44
纪律不计入分子。未为数字放宽任何既有边界。

## 8. 缺口如实登记

1. **方法体上下文受第 28 段约束**：`self.x` 只能作整条赋值右值或裸写语句；
   `return self.x` 一类表达式内直接读字段仍属既有边界，须先 `r = self.x`。
   不为凑写法放宽点访问口径。
2. **只支持阶化参数**：`self` 必须是值绑定；`&self` / `^self` 引用形参、可变
   借用、方法重载均不实现，符合「无引用同一性」裁定。
3. **单文件可证性**：方法表来自同一 `.sa2` 源文件；不跨导入推断方法归属。
4. **动态分派零实现**：无 trait / vtable 方法调用；已有 provable fnptr 调用
   （第 36 段）保持不变。
5. 既有边界（浮点、构造期 owned 值、`EXPAND` 等）一概不放宽；本段无已知新失败用例。

## 9. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）：未见
`#28844` 单重活独占公告，未见 `HEAVY-RUN.lock`。本段全程轻活：单文件
`zig build-exe` 探针、`zig test src/sa2/expand.zig` 单模块、单文件 expand /
`sa check` / `sa run`、Python 源码扫描（ladder / 对照脚本）。**未**启动全量
`zig build`、`sa sla check` fresh check 或逐 mod 二分，未触碰 `HEAVY-RUN.lock`。

## 10. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG41.md`（本文件）、
  `experiments/sa2/accept_struct_method.sh`、
  `experiments/sa2/examples/struct_method/basic.sa2`、
  `experiments/sa2/examples/struct_method/write.sa2`、
  `experiments/sa2/compare/c10_method.sugar.sa2`、
  `experiments/sa2/compare/c10_method.sugar.expanded.sa`、
  `experiments/sa2/compare/c10_method.hand.sa2`、
  `experiments/sa2/compare/c10_method.hand.expanded.sa`；
  `SA2-DESIGN.md` 新增 §132–136。
- 修改：`src/sa2/expand.zig`；23 个含全量语料对照的 accept 脚本各追加两条
  新形态排除项（`examples/struct_method/*`、`compare/c10_method.sugar.sa2`）；
  第 38/39/40 段三条版本断言随 `expander_version` 更新为 v18（测试名不变）。
- 未碰：其他段原始对照产物与他人残留文件。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；完工即停，等主会话验收。
