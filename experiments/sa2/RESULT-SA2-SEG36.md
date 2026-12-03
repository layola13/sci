# SA2 第 36 段：导入函数与可证明 fnptr 的调用省略

分支 `sa2`，起点 `43348fbe`（第 33 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、导入钩子 `src/sa2/import_cache.zig`、
`SA2-DESIGN.md` 新增 §112–116、新验收脚本 / 语料，以及 11 份带全量扫描的
旧 accept 脚本的**新形态排除项**；未动编译器与 SA 管线其他部分。
既有残留文件均未碰；Python 复跑产生的 `__pycache__` / `_pool_dir` 已清除；
`harden2/final-check.txt` 的 vec 行缓存命中波动（1426→1428）已还原到 HEAD。

## 0. 结论摘要

1. **纯结构下降 / 零新语义**：把第 31 段的 `name(args)` 调用糖扩到两类新
   被调用者——当前文件 `@import` 进来的 `.sai` 里签名完整的 `@extern`
   函数，下降为逐字节相同的 `call @name(args)`；声明处可证明是 fnptr 的
   绑定，下降为逐字节相同的 `call_indirect name(args)`。括号内容原样拷贝，
   不解析参数、不造临时、不改所有权规则。
2. **三正例全过**：导入调用与两种 fnptr 调用展开与手写 SA oracle **逐字节
   相同**，`sa check` ok，`sa build-exe` 运行退出码 36 / 206 / 206。
3. **四负例逐名拒绝**：未导入名、签名不全、不可证明 fnptr、裸 fnptr 调用
   全部 rc=1、具名错误 + 函数名 + 源行号，不猜调用约定。
4. **`@sa:` 透传块零处理**：块内 `call_indirect` / `call @` 原样保留，
   v13/v14 展开逐字节相同。
5. **回归全绿**：展开器单测 **225/225**（210 基线 + 15 新增 `segment36`）；
   18 个 accept 脚本全 `fail=0`（新 `accept_import_fnptr_call.sh` **156/0**）；
   `env -u SA_PLUGIN_DEV zig build test` **393/403 passed、4 skipped、6 failed**，
   与起点 `43348fbe` 的同环境基线**计数与失败名集均相同，零新增失败**；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；无新形态全量对照零差异；
   梯子复跑 `covered=13,406`（31.92%），0 行 / 0 pt。

## 1. 用户目标与逐字节证据

| 正例 | 输入形态 | 手写 SA oracle | 展开 | check / 运行 |
|---|---|---|---|---|
| 导入函数 | `sa_print_bytes(&OUT, 4)`（`@import "sa_std/io/print.sai"`） | `compare/c07_import_call.seg36.expanded.sa` 的 `call @sa_print_bytes(&OUT, 4)` | 逐字节相同 | ok / exit 36 |
| fnptr 参数 | `@apply(cb: fnptr, ...)` + `r = cb(a, b)` | `compare/c13_fnptr_param.seg36.expanded.sa` 的 `@apply(cb: ptr, ...)` + `r = call_indirect cb(a, b)` | 逐字节相同 | ok / exit 206 |
| vtable 槽位 fnptr | `t = &VT` → `fp = load t+0 as ptr` → `r = fp(x, y)` | `compare/c14_fnptr_vtable.seg36.expanded.sa` 的 `r = call_indirect fp(x, y)` | 逐字节相同 | ok / exit 206 |

`: fnptr` 标注擦成 `: ptr`，与手写签名逐字节一致；三份新形态 `.sa2` 被
v13 展开器全部拒绝，证明它们确实依赖本段新规则。

## 2. 实现落点

| 位置 | 内容 |
|---|---|
| `src/sa2/expand.zig` 顶部注释 | Phase 12 说明，指向 §112–116 |
| `FuncSig` 之后 | `ImportSig` / `FnptrScope`；`Ctx` 增 `import_sigs`、`vtable_names`、`fnptr_scopes`、`msg_name` |
| `prescanFunctionsAndVars` | 登记 `@const ... = vtable` 名；`let` 绑定也进变量表（用于具名诊断） |
| `parseSaiDecl` / `registerSaiSources` | `.sai` 的 `@extern name(params) -> ret` 完整签名解析；不完整声明按名字记住；转发 `.sai` 的完整声明覆盖不完整声明 |
| `rewriteFnptrParams` | `: fnptr` → `: ptr`，并在函数内绑定为可证 fnptr |
| `registerFnptrBinding` | `let/g = f` 拷贝、vtable 槽位 `load t+0 as ptr` 登记；不可证来源不登记 |
| `callSurface` / `lowerCall` | 可证 fnptr → `call_indirect`；源码函数 → `call @`；导入完整签名 → `call @`；其余响亮拒绝 |
| `Diag` / `failNamed` | 固定缓冲携带具名诊断，CLI 与导入钩子均打印 `name '...'` |
| `expandSourceWithImports` / `collectSaiSources` | 展开核心仍无文件 I/O；调用方解析 `.sai` 路径（含转发链）后传入 |
| `expander_version` | `sa2-expand-v13` → `sa2-expand-v14` |
| 测试 | 新增 15 个 `segment36` 单测 |

`src/sa2/import_cache.zig`：`expandImportedSa2` 改用 `expandSourceWithImports`
并把 `.sai` 内容纳入缓存键（`cacheKeyHexWithSai`），接口变更不会复用旧展开；
失败诊断同样带函数名。

## 3. 负例清单（均 rc=1、具名错误 + 函数名 + 源行号）

| 负例 | 错误名 / 名字 |
|---|---|
| 未导入的名字 `r = nosuch(x)` | `CallTargetUndeclared` / `nosuch` |
| 签名不全 `@extern half(x)` 后调用 | `ImportSignatureIncomplete` / `half` |
| 不可证明的 fnptr `let f = 1; r = f(1)` | `FnptrNotProvable` / `f` |
| 裸 fnptr 调用 `cb(x)`（返回值不可证） | `FnptrResultDiscarded` / `cb` |

单测另覆盖：完整转发覆盖不完整、源码同名函数优先、非 vtable 的 `&CONST`
不产生可证 fnptr、嵌套块作用域、显式 `call @` / `call_indirect` 透传、
重复展开确定性。

## 4. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **225/225**（210 基线 + 15 `segment36`） |
| `bash experiments/sa2/accept_import_fnptr_call.sh` | **156/0**：3 正例逐字节 + exit 36/206/206、4 负例、`@sa:` 透传、3 正例 v13 拒绝、135 份对照 + 7 份同形拒绝 |
| 其余 17 个 accept 脚本 | 全 `RC=0`、`fail=0`（含 `accept_call.sh` 154/0、`accept_vec.sh` 142/0） |
| `env -u SA_PLUGIN_DEV zig build test` | **393/403 passed、4 skipped、6 failed**，与起点同环境基线计数一致 |
| `zig build` | rc=0 |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**，`effective_equal=True`，runtime `(32, "")` |
| 全量无新形态对照 | 以 `43348fbe` 的 v13 展开器为基准：135 份可展开 + 7 份同形拒绝逐字节一致，零差异 |
| 覆盖率梯子 | `ladder.py` rc=0，`segment15=8,144`、`segment17=8,623`、`segment19=13,406`（31.92%），与基线相同 |

`zig build test` 的 6 项失败按名集对照（与起点 `43348fbe` / `RESULT-SA2-SEG33.md`
记录同源，**零新增**）：

1. `wasm_matrix_smoke.test...llvmc wasm rosetta and support demos...`（wasm archive 缺失）
2. `cli_smoke.demos.test.wasm32 ptr slot convention: MAP_FAILED sentinel...`
3. `std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable`
4. `sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip`
5. `js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node`
6. `runner.macro_suite.test.native unit framework covers sa_std macro surface suites`

这些失败均不经 `src/sa2/expand.zig` 的新路径；输入为既有 `.sa` / 测试样本，
与导入签名表和 fnptr 绑定表无关。

## 5. 边界与缺口登记

1. **只认 `.sai` 接口**：`.sa` / `.sal` 导入 untouched；未找到的 `.sai` 文件
   不制造错误，仍由 flattener 的既有导入诊断负责。
2. **签名完整性硬口径**：参数必须 `[&|^]name: type`，返回类型单 token；
   变长/表达式形式不在放行面，按签名不全拒绝。
3. **fnptr 可证性保守**：只认 `: fnptr` 参数、整条右值拷贝、文件级 vtable
   常量的槽位加载；`load ... as ptr` 来自普通 `ptr` 或 `&` 非 vtable 常量
   一律不登记。裸 fnptr 调用因返回类型不可证而拒绝。
4. **不做作用域级精确推导**：沿用第 31 段的文件级变量表做歧义判定；可证
   fnptr 绑定优先于歧义判定。
5. **`util/account.py` 本机无法跑**：它调用的 `experiments/sa2/bloat_survey.py`
   已不存在（属主会话残留文件，按约定未碰、未补），报 `JSONDecodeError`；
   与展开器改动无关。三利用率文件本身逐字节未改。
6. **一次性环境抖动**：首轮 `accept_vec.sh` 在并发脚本循环中因 Python
   辅助脚本的 `seeded` 未绑定而中断；单独重跑 142/0 全过，确认非本段回归。
   `harden2/final-check.txt` 的 vec 缓存命中波动已还原。

## 6. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）与
`HEAVY-RUN.lock`（不存在）；开工时盒上负载约 3.9，`zig build`、单文件
`build-exe` 探针、单模块 `zig test`、accept / harden / 梯子复跑均为轻活。
中途他人 `sa sla check splice90_testing_iotest.gsa` fresh check 在跑（非本段
启动），本段未在其峰值期启动新重活；`env -u SA_PLUGIN_DEV zig build test`
在其结束后按用户口径跑了一次。未触碰 `HEAVY-RUN.lock`。

## 7. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG36.md`（本文件）、
  `experiments/sa2/accept_import_fnptr_call.sh`、
  `experiments/sa2/examples/import_call/expr.sa2`、
  `experiments/sa2/examples/fnptr_call/{param,vtable}.sa2`、
  `experiments/sa2/compare/{c07_import_call,c13_fnptr_param,c14_fnptr_vtable}.seg36.expanded.sa`；
  `SA2-DESIGN.md` 新增 §112–116。
- 修改：`src/sa2/expand.zig`、`src/sa2/import_cache.zig`；11 份旧 accept
  脚本各追加 2 行新形态排除项。
- 未碰：主会话残留文件、既有第 23–34 段原始对照产物；`__pycache__` /
  `_pool_dir` 已清除，不入仓。
- 本地提交到分支 `sa2`，提交信息
  `SA2 segment 36: call sugar for imported and provable fnptr callees`，
  **不 push**；完工即停，等主会话验收。
