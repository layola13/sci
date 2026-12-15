# RESULT｜SCI stage2 并行修复（oc-stage2-fix-20261216，2026-12-16）

> 基线 `7dac5dbb`（`stage2-hark-candidate-20261215`）。本分支从该头新建，
> 未改 main、未合 main。SAB 未触碰。每族一提交、提交后即推、推后
> `ls-remote` 回读一致（推送经运行时进程环境提取 GIT_TOKEN，仅进程内传递，
> 未打印、未落盘、未写入 remote URL）。
>
> 环境：Linux x86-64，Zig 0.17.1。LLVM 14 头/lib 不在场（系统 LLVM 18 不被
> 默认配置接受），统一 `zig build -Dllvm=false`；原生发射矩阵未验（见 §4）。
> 注：`zig build -Dllvm=false sa-cli-compile` 只编译不安装到 `zig-out/bin/sa`，
> 本轮 CLI 探针均以安装构建 `zig build -Dllvm=false` 刷新的二进制复跑。

## 1. 提交与推送事实

| 提交 | 族 | subject |
|---|---|---|
| `f485be68` | F2 | stage2 F2: bind first emission to the taken readonly view |
| `ad3685fd` | F3 | stage2 F3: reject double extraction of one owning field |
| `83123a93` | F1 | stage2 F1: fallible early exit cannot keep a live owner |
| `144b5835` | F4 | stage2 F4: borrow view cannot escape through an owned return |

推送方式：`git push origin HEAD:refs/heads/oc-stage2-fix-20261216`，每族推后
`git ls-remote origin refs/heads/oc-stage2-fix-20261216` 回读与本地 HEAD 一致。

## 2. 每族状态

### F2 两处首次发射凭据 —— 已修（代码层），LLVM 发射未验

- 新增 `Admission.emissionView` / `EmissionView`（`src/verifier/text_schedule.zig`）：
  take() 时捕获只读视图——签名/符号名/注解/常量的切片身份 + 内容摘要，
  只绑发射实际读取的 `VerifyOk` 字段，不依赖已释放的扁平指令数组。
- 两族首次发射共同消费同一视图（调用者侧、单元存活时核对实际传入的
  `owned.verified`）：
  - obj/static 族 `emitLlvmcToArtifacts`：`build-obj` 非增量（`build_exe.zig`）、
    static `build-lib`（`build_lib.zig`）；
  - exe 族：非增量 `emitLlvmcToFile`、CGU 分片 `emitLlvmcToObject` 工人启动前、
    增量 obj/exe 的 `buildIncrementalObject` 入口、`sa test` 检查发射。
- 兼容视图遇严格请求报 `MissingStrictTextPermit` 并携带原缺口诊断；
  结果被替换（他模块结果或借用其注解的副本）报 `WrongTextHandoff`。
- 严格性本身仍在 take() 的 `borrow/requireFor` 处强制；视图是同一单元的
  第二道身份核对，不另发凭据、不跨批拼凑。check 入口原已消费同一 Admission。
- 二进制（.sab）输入无文本 Admission，视图为 null；严格文本作用于二进制
  已在 take() 响亮拒绝（原有行为）。

### F3 double-take 家族 —— 部分已修

已修（默认验证器，`armLoad`）：

- `take`（move-out）与 owning 类型 `load` 对同一（寄存器值，静态偏移）字段的
  第二次提取现报 `UseAfterMove`（此前两份所有者可各释放一次 = 双重释放）。
- 记录在字段重写（store/atomic-store/批量拷贝/transfer）、目的寄存器重绑定、
  标签与函数起点清除；独占臂各取一次、store 后再取、标量字段复制保持合法。
- 严格模式原本已整模块拒绝 take 路由（`local_producer`），行为不变。

剩余面（如实登记）：

- 跨标签/汇合的双取（臂内取、join 再取）与循环跨迭代双取未追踪
  （标签处重置）；动态偏移、经别名寄存器（ptr_add/借用视图）取同一字段未追踪；
  宏展开与 async 形态未单独建模（展开后同一直线段的双取由上述规则覆盖，
  跨段形态不在内）。上述模块在严格模式仍被响亮拒绝（take 路由未签域），
  默认模式剩余面见上。

### F1 可失败借用 —— 部分已修

已修（默认验证器，`armTry`/`?` 早退扫描）：

- 可失败借用调用后、调用方根在 `?` 之后才释放：失败出口泄漏，现报
  `EarlyReturnLeak`（此前函数级 consumed 兜底把成功路径的释放误判为失败路径已结清）。
- 转交所有权的被调方在失败路径未释放即 `?` 传播：现同样报 `EarlyReturnLeak`。
- 判据：ordinary text 本体中 flags==0、无 origin/lock/interior 父且仍
  active 的寄存器即活所有者；借用视图（borrow_view 位）豁免。`?` 前释放、
  已签标量问号正控不变。

剩余面：

- 严格签发未扩：可证形态（借用根在 `?` 前释放、转移参数在 `?` 前释放）
  默认合法可过，但严格仍报 `fallible_contract` 响亮拒绝——扩签需把
  §10.10 观察升级为 ExitPlan 证据链，本轮未做，不冒充完成。
- `return!` 在普通文本路线仍无 lowering（flatten 时响亮拒绝，原有行为）；
  借用被被调方转交/再借用（store 进容器）的深层处置未扩签，严格拒绝。

### F4 复杂调用与清理对应 —— 部分已修

已修（默认验证器，`consumeReturnValue`）：

- 借用视图经 by-value/move 自有结果返回（被调方 `return tag`、声明 `-> ptr`）：
  调用方得同一根的第二所有者后双重释放。此前返回处置无条件按 end_view 结清。
  现声明能力非 borrow 时报 `BorrowConflict`；返回自有参数、声明 `-> &ptr`
  借用返回保持合法；raw 结果处置不变。

剩余面：

- 深层转发签发未扩：两层 relay、纯值链深度 2 严格仍报 `call_link` 拒绝；
  同根两次只读调用严格仍报 `direct_call`；fork 共同出口/双臂视图等形态
  严格仍报 `branch_contract`/`predecessor`——均为响亮拒绝，非静默接受。
- 容器深清理配对未实现（transfer 仅记 owns_children 位，见 armTransfer 既有注释）；
  分片汇合后释放、后端实际清理记录的逐笔对应未验。
- fallthrough 入臂的双重释放（臂 A 释放后落入臂 B 再释放）默认仍接受、
  严格拒绝（`explicit_block`）——标签合并的前驱状态冲突未定位修复，登记剩余。

## 3. 探针清单（修复前失败、修复后通过；均入仓）

| 探针 | 位置 | 修复前 | 修复后 |
|---|---|---|---|
| emission view binds the taken result without the input | `src/verifier/text_schedule.zig`（text dispatch） | 编译失败（API 不存在） | 通过 |
| stage2 F3: double take of one owning field is rejected | `src/verifier.zig` | FAIL（双取被接受） | 通过（双取/双载荷 trap，正控合法） |
| stage2 F1: fallible borrow and transfer failures cannot leak the owner | `src/verifier.zig` | FAIL（失败路径泄漏被接受） | 通过（泄漏 trap，? 前释放合法） |
| stage2 F4: borrow view cannot escape through an owned return | `src/verifier.zig` | FAIL（别名双释被接受） | 通过（BorrowConflict，正控合法） |

CLI 复核（安装构建二进制，fresh HOME/缓存）：F3 双取/双载荷
`UseAfterMove(1009)`；F1 借用晚释放/转移保留 `EarlyReturnLeak(1026)`；
F4 借用别名返回 `BorrowConflict(1008)`；各正控默认通过、严格按上表口径。

## 4. 测试读数（每族后复跑，最终口径）

基线（`7dac5dbb`）：verifier 根 564/564，失败名集为空。

最终（`144b5835`）：

| 命令 | 结果 |
|---|---|
| `zig test -Odebug -lc --dep sio -Mroot=src/verifier.zig -Msio=src/sa_io.zig` | 568/568（564 + F2/F3/F1/F4 探针） |
| 同上 `--test-filter "text ledger"` | 20/20 |
| 同上 `--test-filter "text dispatch"` | 92/92 |
| `zig build -Dllvm=false`（含 sa_std prep 289 objects） | rc=0 |
| `python3 tools/check_strict_text.py --check-only --stage2 --sa ./zig-out/bin/sa --work-dir <fresh>` | rc=0，38 组，17 对 jobs |

失败名集与基线对比：定向范围失败名集仍为空（564→568 全过，
新增 4 例即上表探针）。逐族读数与最终一致（F2 时 565，F3 时 566，
F1 时 567，F4 时 568）。

未验项：

- LLVM 开的 build-obj/build-exe/build-lib/incremental 发射矩阵（无 LLVM 14，
  `-Dllvm=false` 下原生发射不可达）——F2 视图在发射入口的实际消费仅由
  单元测试与 check-only 路径证成，产物层未验。
- `--normal-exit`、ReleaseSafe 抽跑、baseline 前版字节差分（未构建前版二进制）、
  运行时执行、Windows/跨平台/CI、全量 `zig build test`（按任务只跑定向）。

## 5. 剩余分母（下一步）

1. F1：fallible borrow-read 签发扩域（§10.10 观察 → ExitPlan），含失败路径借用对应。
2. F3：taken 字段跨标签/汇合/循环合并、动态偏移与别名追踪、宏/async 形态。
3. F4：多层 relay 与纯值链签发、同根多次只读、fork 视图/共同出口签发、
   深层容器清理配对、fallthrough 前驱合并冲突。
4. F2：LLVM 机器补发射矩阵，逐入口证成视图消费与拒绝时输出不变。

阶段二仍未全面通过；本轮关闭的是上表探针命中的四个双取/泄漏/别名/
凭据缺口，其余按 §2 剩余面如实保留。
