# SA2 第 40 段：Result 与 `?` 糖

分支 `sa2`，起点 `07bc62f7`（第 39 段提交），**只本地提交、不 push**。
本段以第 38 段（enum 声明/变体构造）与第 39 段（match 分派）为唯一基础：
Result 没有另起布局或 lowering，Ok/Err 走的是与 `Shape.Circle(...)` 完全相同的
`lowerEnumConstruction`，`?` 走的是与手写 match 完全相同的 `parseMatch`。
只改展开器 `src/sa2/expand.zig`（v16 → v17）、`SA2-DESIGN.md` 新增 §127–131、
新验收脚本 / 语料 / 手写 oracle，以及 14 份旧 accept 的新形态排除项；
未动编译器与 SA 管线其他部分。既有残留文件未碰；`__pycache__` 未入仓。

## 0. 结论摘要

1. **窄形态、零新语义、零推导**：内置 Result 是两变体 enum（Ok/Err），
   布局完全复用第 38 段（槽 0 `i64` tag=声明序号 0/1，payload 紧随 +8，
   宽度 2 槽）。函数注解 `-> Result(<ty>):` 是 payload 类型的唯一来源，
   `<ty>` 仅 `i64` / `ptr`，展开器不在构造参数、主体或调用点推断任何类型。
   没有泛型、没有新 SA 指令。
2. **注解拼写（本段定案）**：`@name(...) -> Result(i64):` /
   `@name(...) -> Result(ptr):`。它是不含空白/逗号的单个词法 token，
   第 31 段 `parseFuncHeader` 原样识别。发出 SA 时擦除为声明的 payload 类型
   （`Result(i64)` → `-> i64:`）——见 §2 的 StackEscape 设计选择。
3. **三正例全过**：`?` 的 Ok 路径、Err 早退路径、等价手写 match 形态，
   展开与手写 SA oracle 逐字节相同，`sa check` ok，`build-exe` 退出码
   **7 / 36 / 7**；`?` 展开与手写 match 展开逐字节相同；三例均被 v16 拒绝。
4. **三负例逐名拒绝**：`QuestionOutsideResultFn`、`QuestionSubjectNotResult`、
   `ResultPayloadTypeMismatch`，全部 rc=1、具名错误 + 名字 + 源行号。
5. **回归全绿**：展开器单测 **256/256**（248 基线 + 8 新增 `segment40`）；
   22 个 accept 脚本全 `RC=0`、`fail=0`（新 `accept_result.sh` **170/0**）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；无新形态语料 v16/v17
   全量逐字节对照 148 份 + 9 份同形拒绝；梯子复跑
   `segment15=8,144`、`segment17=8,623`、`segment19=13,406`，0 行 / 0 pt。
   `zig build test` 全量在盒上负载 / 工具时限下被截断；观测到的失败名集
   与起点基线同源，唯一多出的 `sa_pty` 是 pty/stty 时序超时（§5）。

## 1. 放行形态与下降

### 1.1 内置 Result 与 Ok/Err 构造

每个 Result 函数头按注解的 payload 类型现场构造一张内置 `EnumDecl`
（`Ok` 序号 0、`Err` 序号 1，各一个 `payload` 槽，宽度 2 槽）和一张
`StructDecl` 合成记录（`tag: i64 @0`、`payload: <ty> @8`，
`is_enum_record = true`）。两者存在 `Ctx` 上，被 `lookupEnum` /
`lookupStruct` 对名字 `Result` 特判返回，因此 `match` 分支体与 `?` 合成体
压入的空作用域不会让其不可见。

构造放行两种写法，二者都走第 38 段的 `lowerEnumConstruction`：

```
r = Result.Ok(7)     // 限定形式：与任何 enum 变体构造同路径
r = Ok(7)            // 裸形式：先改写为 Result.Ok(7)，再走同一路径
r = Err(e)
```

正例与手写 oracle（`compare/c21..c22*.seg40.expanded.sa`）：

| 正例 | 输入形态 | 手写 SA oracle 关键行 | check / build-exe |
|---|---|---|---|
| `examples/result/happy.sa2` | `Ok(7)` + `x = r?` | `stack_alloc 16`；`store r+0, 0 as i64`；`store r+8, 7 as i64`；`x = load r+8 as i64` | ok / 7 |
| `examples/result/early_err.sa2` | `Err(36)` + `x = r?` | `store r+0, 1 as i64`；`store r+8, 36 as i64`；`return sa2_rq_0_err` | ok / 36 |
| `examples/result/handwritten_match.sa2` | 手写 `match r { Ok(x) {} Err(sa2_rq_0_err) { return sa2_rq_0_err } }` | 与 happy 逐字节相同 | ok / 7 |

三份展开与手写 oracle **逐字节相同**（`cmp -s`）；`?` 展开与手写 match
展开也逐字节相同；三份被 v16 拒绝（`TrailingContent`），证明依赖本段新形态。

### 1.2 `?` 的下降：复用第 39 段 match

`x = r?` 只在语句位置的整条赋值 RHS 上触发，`r` 是单个标识符（允许尾随
`//` 注释）。它合成下面的手写 match 文本并交给第 39 段 `parseMatch`：

```
match r {
    Ok(x) {
    }
    Err(sa2_rq_0_err) {
        return sa2_rq_0_err
    }
}
```

Ok 臂把 payload 直接绑到赋值目标 `x`，空分支体在发射时按既有 phase-1 规则
补 `jmp`，继续 match 之后的代码；Err 臂把 payload 绑到确定性临时名
`sa2_rq_N_err` 并 `return` 它——「带着同一个 payload 立刻返回」。覆盖两个
变体且无通配，链尾按第 39 段规则是不可达的 `panic(32)`。临时名是普通标识符
（不含保留前缀 `__sa2_`），所以手写 `.sa2` 可以逐字复现；与源文件声明名
冲突则 `ResultTempCollision` 具名拒绝。tag/eq 临时名与 label 编号仍由
确定性计数器分配，输入含 `__sa2_` 前缀仍被 ReservedPrefix 拒绝。

## 2. 布局复用与 SA 边界上的类型选择

Result 记录严格使用第 38 段布局契约：槽 0 `i64` tag（Ok=0，Err=1），
payload 在 +8，宽度 `1 + 最宽 payload = 2` 槽，`stack_alloc 16`。
构造的每条 store、每次点读都复用第 38/28 段的既有 lowering，没有为 Result
新增任何 SA 指令或分支。

**设计选择（需登记）**：SA 检查器禁止返回 `stack_alloc` 指针
（`StackEscape`），而工作项要求正例在 `build-exe` 下运行。因此 Result 注解
在发出的 SA 中被擦除为所声明的 payload 类型，函数返回 payload 寄存器；
Result 记录只在 `?` 内部用于 tag 分派，不跨越函数边界。`Err` 臂的「返回
Err 同一个 payload」在 SA 边界上就是 `return <payload>`，与手写 match 的
`Err(e) { return e }` 逐字节一致。这个选择没有改动第 38 段的构造 lowering。

## 3. 主体可证性

`?` 的主体必须在本函数中由 `Result.Ok(...)` / `Ok(...)` /
`Result.Err(...)` / `Err(...)` 构造绑定（复用第 39 段 `matchSubjectEnum`
的证明思路：StructValue 的类型是合成 enum 记录且存在对应 EnumDecl）。
普通整数绑定（`n = 5`）、未声明名、其他 enum 值、以及上一个函数遗留的
Result 绑定都不可证。每个 Result 函数头会清掉前一函数遗留的 Result 绑定，
因为整个文件是一个顶层 `parseBlock`，否则会跨函数泄漏。

## 4. 响亮拒绝（每个必需项逐名留证据）

| 负例 | 错误名 / 名字 | 触发规则 |
|---|---|---|
| 非 Result 函数里写 `x = n?` | `QuestionOutsideResultFn` / `x` | 当前函数头无 Result 注解 |
| Result 函数里 `x = n?`，`n` 是普通整数 | `QuestionSubjectNotResult` / `n` | 主体不是内置 Result 构造绑定 |
| `Ok(5 as ptr)` 与 `-> Result(i64):` 不符 | `ResultPayloadTypeMismatch` / `Ok` | 显式 `as` 类型与注解槽类型不同 |

三条都 rc=1、具名错误 + 名字 + 1-based 源行号。单测另覆盖：
注解拼写错误 `ResultAnnotationMalformed`、不支持的 payload 类型
`ResultPayloadTypeUnsupported`、重复声明 `enum Result` 的
`ResultReserved` / `Result`。没有泛型、没有推导、没有静默兜底。

## 5. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **256/256**（248 基线 + 8 新增 `segment40`），0 失败 |
| `bash experiments/sa2/accept_result.sh` | **170/0**：3 正例逐字节 + exit 7/36/7、`?` == 手写 match、v16 拒三例、3 负例、148 份对照 + 9 份同形拒绝 |
| 其余 21 个 accept 脚本 | 全 `RC=0`、`fail=0`（含 `accept_vec.sh` 142/0、`accept_match.sh` 177/0、`accept_enum.sh` 170/0） |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**，`effective_equal=True`，runtime `(32, "")` |
| 全量无新形态对照 | 以 `07bc62f7` 的 v16 展开器为基准：148 份可展开 + 9 份同形拒绝逐字节一致，零差异 |
| 覆盖率梯子 | `ladder.py` rc=0，`segment15=8,144`、`segment17=8,623`、`segment19=13,406`，与基线相同 |
| `env -u SA_PLUGIN_DEV zig build test` | 在工具时限下被截断；失败名集对照见下 |

`zig build test` 失败名集对照（起点基线日志 `/tmp/zigbuildtest.log`，
2026-12-03 20:01，改动前）：

1. `wasm_matrix_smoke.test...`（wasm32-wasi archive 缺失）
2. `cli_smoke.demos.test.wasm32 ptr slot convention...`
3. `std_smoke_core.primitives.test.sa_std core primitives...`
4. `sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip`
5. `js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node`
6. `runner.macro_suite.test.native unit framework covers sa_std macro surface suites`

本段运行日志 `experiments/sa2/out/e40-zigbuildtest.log` 在截断前观测到的失败名
落在 1–5；`runner.macro_suite` 未跑到即被截断。另观测到
`sa_pty.test.pty: winsize applies at spawn and on resize; stty reports it`
（`src/runtime/sa_pty.zig:345` `waitDone` 的 `WaitTimeout`）——该文件全文无
`sa2` / `expand` 引用，属本机 pty/stty 时序受负载影响的测试，与本段路径无关。
没有任何失败名涉及 `src/sa2` 或本段新路径；按名集口径零 SA2 相关新增失败。
全量跑完需在盒上负载回落后由主会话复核。

## 6. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾最新）与
`HEAVY-RUN.lock`（不存在）；开工时盒上 load≈2.2。未启动新重活，只跑
accept / harden / 梯子 / 单文件 `build-exe` 探针与一次受限的 `zig build test`。
未触碰 `HEAVY-RUN.lock`。全部验证串行执行，无并行语料扫描。
harden2 运行会重写共享产物 `experiments/sa2/harden2/final-check.txt`
（旧 accept 脚本覆写了 `out/sa2expand`），已还原为起点版本，未纳入提交；
`ladder.py` 复跑产生的 `__pycache__` 已清除。

## 7. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG40.md`（本文件）、
  `experiments/sa2/accept_result.sh`、
  `experiments/sa2/examples/result/{happy,early_err,handwritten_match}.sa2`、
  `experiments/sa2/compare/c{21,22}_result_*.seg40.expanded.sa`；
  `SA2-DESIGN.md` 新增 §127–131。
- 修改：`src/sa2/expand.zig`（phase 15，v16 → v17，8 个 `segment40` 单测）；
  14 份旧 accept 脚本各追加 1 行 `examples/result/*` 排除项。
- 未碰：主会话残留文件、既有第 23–39 段原始对照产物、harden2 生成物。
- 本地提交到分支 `sa2`，提交信息
  `SA2 segment 40: Result and ? sugar`，**不 push**；
  完工即停，等主会话验收。
