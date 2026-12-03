# SA2 第 29 段：string 点访问推广到已声明/可证接收者（用户 2026-12-03 亲令「字符串也要支持点号获取属性」）

分支 `sa2`，起点 `2e6e6060`（第 28 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §82–86、
新验收脚本 / 语料，以及五个带全量扫描的旧 accept 脚本的**新形态排除项**；
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；Python 复跑产生的 `experiments/sa2/__pycache__` 与
`experiments/sa2/util/__pycache__` 已清除。

## 0. 结论摘要

1. **纯结构下降、零新语义**：string 接收者从「字面量直绑」推广到
   「本函数内可证」——`: string` 参数标注展开时擦除为 `: ptr` 并绑定参数；
   整条赋值右值来自另一可证绑定时 LHS 继续可证。`.len` / `.ptr` 下降仍是
   `load <recv>+Slice_len as u64` / `load <recv>+Slice_ptr as ptr`，与手写版逐字节相同。
2. **用户两块验收例全过**：块一改写版与手写版展开**逐字节相同**；块二改写版
   展开与第 25 段已提交的 c07 oracle **逐字节相同**，`sa build-exe` 后运行
   **退出码 5**。
3. **验收全绿**：展开器单测 **146/146**（133 基线 + 13 新增 `segment29`）；
   14 个 accept 脚本全 0 fail（新 `accept_string_receiver.sh` **129/0**）；
   `env -u SA_PLUGIN_DEV zig build test` **393/403 passed、4 skipped、6 failed**，
   失败数与动手前基线（329/336、1 skipped、6 failed）持平且均为既有环境 /
   其他子系统失败（§4）；harden1 8/8、harden2 9/9 + runtime `(32, "")`；
   三利用率文件 `verify=true`、探针 `(32, "")`；109 份无新形态 `.sa2` 的
   v8/v9 对照零差异。
4. **负例 7 类**：未标注 ptr 参数、不可证绑定、不可证复制、未知点成员
   （`.bytes`）、成员写入、坏上下文、跨函数泄漏，全部 rc=1、具名错误 + 源行号。
   其中用户亲点的三类各有独立负例。
5. **第 25 段行为全不变**：字面量直绑、传函数、`utf8:` / `@import` 透传、
   format 不进糖层、旧负例名 `StringNotLiteralBound` 均保持；仅该错误的诊断
   文案更新为「not provably a string in this function」。
6. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt，如实报告不凑数。

## 1. 用户两块例子的逐字节对照

块一（参数面），手写版 `compare/c07_take.seg29.hand.sa2` 与改写版
`compare/c07_take.seg29.sugar.sa2`（`@take(sl: string)` + `sl.len` / `sl.ptr`）：

```
@take(sl: ptr) -> i64:
L_ENTRY:
    n = load sl+Slice_len as u64
    p = load sl+Slice_ptr as ptr
    r0 = n as i64
    __sa2_e_0 = add r0, 1
    r = __sa2_e_0
    !sl
    return r
```

`cmp -s compare/c07_take.seg29.hand.expanded.sa compare/c07_take.seg29.sugar.expanded.sa`
返回 **0**（零差异，含头注释与 `@import`）；两版 `sa check` 均 ok。

块二（调用面），`compare/c07_string.seg29.sugar.sa2` 的展开产物与第 25 段
已提交的 `compare/c07_string.sugar.expanded.sa` **逐字节相同**；`sa check` ok，
`sa build-exe ... --no-incremental` 编译后运行 **退出码 5**（abcd 长度 4 + 1）。
正例 `examples/string_receiver/param.sa2` 同形、exit=5；
`examples/string_receiver/copy.sa2` 演示参数→局部的 bare/let 复制、exit=6。

作者行：块一改写版与手写版均 **9 行**（去空行 / 纯注释），净减 0 行；
本段收益是书写形态与逐字节等价，不为凑行数偷偷加糖。

## 2. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| 顶部注释 / `Ctx.string_scopes` | 新增 Phase 8 说明；索引 0 在每次函数头重置为当前函数接收者表 |
| `registerStringBinding` / `isFunctionHeader` / `rewriteStringParams` | 可证绑定登记；顶层函数头识别；`: string` → `: ptr` 逐 token 擦除并绑定参数（含 `&` 前缀） |
| `parseBlock` | 函数头分支（清 scope 0 + 改写签名）；string 段追加「整条右值复制」消费；struct 字段读/写路径前截获可证 string 的未知成员 |
| 错误族 | `StringFieldUnknown` 新错误；`StringNotLiteralBound` 文案更新（错误名不变） |
| `expander_version` | `sa2-expand-v9`（缓存键失效） |
| 测试 | 新增 13 个 `segment29` 单测 |

未碰 `let` / `const` / struct / Vec / 表达式层既有规则；五个旧 accept 脚本
（`accept_const.sh` / `accept_struct.sh` / `accept_string.sh` / `accept_vec.sh` /
`accept_struct_field.sh`）各追加三行新形态排除项，其余 accept 脚本未改。
`SA2-DESIGN.md` 新增 §82–86。

## 3. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **146/146**（133 基线 + 13 `segment29`） |
| `env -u SA_PLUGIN_DEV zig build test` | **393/403 passed、4 skipped、6 failed**（动手前基线 329/336、1 skipped、6 failed；通过数只增不减，失败数持平） |
| `bash experiments/sa2/accept_string_receiver.sh` | **129/0**：2 正例 + 2 用户配对 + 7 负例 + 109 份全量对照 + 6 份同形拒绝 |
| 其余 13 个 accept 脚本 | 7/7、11/11、8/8、8/8、6/6、7/7、12/12、14/14、118/0、131/0、135/0、136/0、130/0，全 0 fail |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**（`effective_equal=True`、runtime `(32, "")`） |
| 全量无新形态对照 | 以 `2e6e6060` 的 v8 展开器为基准：109 份可展开既有 `.sa2` + 6 份同形拒绝件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / `sa run` / `sa build-exe` | 两个正例 check ok、exit 5/6；块二 build-exe 后 exit=5 |

## 4. `zig build test` 的 6 项失败（与本段无关，如实登记）

与动手前基线相同的 6 项，均为环境 / 其他子系统既有失败：

| 失败测试 | 原因 |
|---|---|
| `wasm-matrix` | 缺 `wasm32-wasi` 的 sa_std archive（环境未构建该目标） |
| `js-matrix` | `UnsupportedNpmBinding` / `UnsupportedDtsType`（JS 后端既有形态） |
| `run test`（3 项） | 环境服务 / 后端既有失败（与 `.sa2` 展开器无关） |
| unit-framework macro surface | `queued_fail.sa` 框架自检用的故意失败样本 |

以上失败的输入均不经 `src/sa2/expand.zig` 的新路径；展开器单测 146/146 全绿，
accept 计数只增不减（新增 `accept_string_receiver.sh` 129/0）。

## 5. 负例清单（均 rc=1、具名错误 + 源行号）

| 负例 | 错误名 |
|---|---|
| 未标注 `ptr` 参数用 `.len`（用户亲点） | `StringNotLiteralBound` |
| 不可证绑定 `x = call @f()` 后用 `.ptr`（用户亲点） | `StringNotLiteralBound` |
| 可证 string 接收者的未知成员 `sl.bytes`（用户亲点） | `StringFieldUnknown` |
| `sl.bytes = 3`（成员写入） | `StringFieldUnknown` |
| 函数 A 的 `sl: string` 泄漏到函数 B 的同名 `ptr` 参数 | `StringNotLiteralBound` |
| `call @f(t.len)`（坏上下文） | `StringLiteralBadContext` |
| `t = sl`（sl 为 ptr）后 `t.len` | `StringNotLiteralBound` |

单元测试另覆盖：签名逐字节擦除、多参数与 `&` 前缀、bare/let 复制同形、链式
复制、嵌套块复制、块二 oracle、第 25 段字面量行为不变、重复展开确定性。

## 6. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / 28 / **29** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**：参数标注与赋值复制改变的是作者输入形态，不是
生成 SA 的协议行；探底 `.sa2` 语料里没有用新形态改写的行，按 §44 纪律不计入
分子。未为数字放宽任何既有边界，也未把第 22 段量得的上限当承诺值。

## 7. 失败 / 缺口登记

1. **不撤销已有绑定**：只增加可证绑定，不因后续非 string 赋值撤销；
   「先可证、后被不可证值覆盖」的路径不在本段收紧，以保持第 25 段既有行为。
2. **不做跨函数推断**：一个函数的 `: string` 参数不会传播到另一个函数；
   调用点的实参可证性不参与被调函数体的判定。
3. **SA 所有权边界**：把栈分配的 string 绑定再赋值会被 SA 判 `StackEscape`；
   本段不改 SA 所有权规则，只保证 `.sa2` 展开层的可证性与逐字节等价。
4. **不支持字符串点链 / 未知成员 / 成员写入**：一律 `StringFieldUnknown`；
   `.len` / `.ptr` 仍只允许整条赋值右值，条件 / call 实参 / 混合表达式拒绝。
5. 既有边界（浮点、`EXPAND`、构造期 owned 值等）一概不放宽；本段无已知新失败用例。

## 8. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`：末尾报备为小火车
splice89 fresh check（与展开器无关的 gosla 检查），盒上无 `#28844` 独占公告，
`HEAVY-RUN.lock` 不存在。本段全程轻活：单文件 `zig build-exe` 探针、
`zig test src/sa2/expand.zig` 单模块、单文件 expand / `sa check` / `sa run` /
`sa build-exe` + run、Python 源码扫描（ladder / util/account / accept 对照）。
**未**启动 `sa sla check` fresh check 或逐 mod 二分，未触碰 `HEAVY-RUN.lock`；
`env -u SA_PLUGIN_DEV zig build test` 是全量测试步，按用户指定口径跑了一次。
盒上他人进程均非本段启动。

## 9. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG29.md`（本文件）、
  `experiments/sa2/accept_string_receiver.sh`、
  `experiments/sa2/compare/c07_take.seg29.{hand,sugar}.sa2` 及两份 `.expanded.sa`、
  `experiments/sa2/compare/c07_string.seg29.sugar.sa2` 及 `.expanded.sa`、
  `experiments/sa2/examples/string_receiver/{param,copy}.sa2`；
  `SA2-DESIGN.md` 新增 §82–86。
- 修改：`src/sa2/expand.zig`；`accept_const.sh` / `accept_struct.sh` /
  `accept_string.sh` / `accept_vec.sh` / `accept_struct_field.sh` 各追加 3 行
  新形态排除项。
- 未碰：`experiments/asm_exp/RESULT_ALL_DEMOS.md` 既有改动、
  `experiments/sa2/bloat_survey.py`、第 23–28 段原始对照产物。
- `__pycache__` 已清除，不入仓。
- 本地提交到分支 `sa2`，**不 push**；完工即停，等主会话验收。
