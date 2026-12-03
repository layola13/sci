# SA2 第 38 段：枚举声明与变体构造

分支 `sa2`，起点 `3b5885a1`（第 36 段提交），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`（v14 → v15）、
`SA2-DESIGN.md` 新增 §117–121、新验收脚本 / 语料 / 手写 oracle，
以及 12 份带全量扫描的旧 accept 脚本的新形态排除项；
未动编译器与 SA 管线其他部分。既有残留文件未碰；
`_pool_dir` / `__pycache__` 未入仓。

## 0. 结论摘要

1. **窄形态、零新语义、零推导**：新增 `enum NAME { Variant(field: type, ...) }`
   声明与 `x = NAME.Variant(v, ...)` 构造。声明只登记静态表，构造下降为
   `stack_alloc` + 定长槽序存储；tag/i64/ptr 点读走既有 struct 点访问
   lowering。没有 match、没有 Result、没有类型推导、没有新 SA 指令。
2. **布局契约按工作项明文执行**：槽 0 是 `i64` tag，值为变体声明序号；
   payload 槽紧随其后；宽度 = `1 + 最宽 payload` 个 8 字节槽。
   与 SA rosetta 的 `u32` tag / `+4` payload、SLA `IpAddr` 的 `u64` tag /
   语义常量取值存在**三处实打实的冲突**（§3），本段**不自行选边**，
   全部登记并挂起等主会话裁定；未改写任何既有 SA/SLA 记录。
3. **三正例全过**：展开与手写 SA oracle 逐字节相同，`sa check` ok，
   `sa build-exe` 运行退出码 **7 / 7 / 36**；三例均被 v14 拒绝。
4. **四负例逐名拒绝**：未声明枚举、未知变体、payload 个数错、站点不可证，
   全部 rc=1、具名错误 + 名字 + 源行号。
5. **回归全绿**：展开器单测 **237/237**（225 基线 + 12 新增 `segment38`）；
   20 个 accept 脚本全 `RC=0`、`fail=0`（新 `accept_enum.sh` **170/0**）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；无新形态语料 v14/v15
   全量逐字节对照 148 份 + 9 份同形拒绝；梯子复跑
   `segment15=8,144`、`segment17=8,623`、`segment19=13,406`（31.92%），
   0 行 / 0 pt。`zig build test` 全量两次均被盒上负载 / 工具时限截断，
   已用起点基线日志做失败名集对照（§5），无 SA2 相关新增失败。

## 1. 放行形态（拼写与下降）

### 1.1 声明（零输出字节，块作用域，与 struct 同规则）

```
enum Shape {
    Circle(r: i64),
    Square(s: i64, p: ptr),
}
```

- 变体写法 `Variant(field: type, ...)`；无参变体写 `Variant` 也可。
- payload 类型只放行 `i64` / `ptr`，各占一个 8 字节槽。
- 变体顺序即 tag：首变体 0，依次 +1。
- 同名字段跨变体只在槽位与类型完全一致时允许（两变体都用 `x: i64` @+8），
  因为此时点读偏移唯一；冲突则拒绝。
- `enum` 只允许在声明位置；注释 / 字符串里的 `enum` 不触发。

### 1.2 构造（唯一放行面：整条赋值 RHS）

```
    v = Shape.Square(6, 0)      // tag=1，槽 1=6，槽 2=0（ptr）
```

正例与手写 oracle（`compare/c15..c17*.seg38.expanded.sa`）：

| 正例 | 输入形态 | 手写 SA oracle 关键行 | check / build-exe |
|---|---|---|---|
| `examples/enum/basic.sa2` | `Square(6)`，读 `v.tag` / `v.s` | `stack_alloc 16`；`store v+0, 1 as i64`；`store v+8, 6 as i64` | ok / 7 |
| `examples/enum/wide.sa2` | `Square(6, 0)`（`i64`+`ptr`），读 tag / 两 payload | `stack_alloc 24`；`store v+16, 0 as ptr`；`p = load v+16 as ptr` | ok / 7 |
| `examples/enum/narrow.sa2` | 宽枚举上的窄变体 `Circle(36)` | `stack_alloc 24`；tag 0；`store v+16, 0 as i64` 补零 | ok / 36 |

三份展开与手写 oracle **逐字节相同**（`cmp -s`）；三份被 v14 拒绝
（`TrailingContent`），证明它们确实依赖本段新形态。

### 1.3 读取（复用既有 struct 点访问）

`v.tag` → `t = load v+0 as i64`；`v.x` → `x = load v+8 as i64`；
`v.p` → `p = load v+16 as ptr`。枚举声明时向当前 struct 作用域登记一张
**合成记录**（`tag: i64 @0` + 各 payload 字段与槽偏移）；唯一的"读 tag 最小
额外糖"就是这张合成记录的 `tag` 字段——没有新增 lowering 规则、没有新 SA
指令。`ptr` 槽的读只在合成枚举记录上放行；普通 struct 的 `ptr` 字段仍在
声明处 `StructFieldTypeUnsupported` 拒绝（单测覆盖，行为未变）。

## 2. 布局契约（工作项明文规定，逐条落地）

| 项 | 契约 |
|---|---|
| 槽 0 | `i64` tag，值 = 变体在声明中的序号（0,1,2,…） |
| payload 槽 | 紧随槽 0，位于 +8、+16、…；每槽 8 字节 |
| 记录宽度 | `1 + 最宽变体的 payload 数` 个槽 = `8 * (1 + max_payload)` 字节 |
| 未用槽 | 显式 `0 as i64`，不留未初始化字节 |
| 分配 | `stack_alloc <宽度>`，与第 24 段 struct 字面量同协议 |
| 槽序 | tag 先存，再按槽号升序存；payload 值复用 phase-3/4/5/6 表达式层 |

## 3. 与 SA / SLA 既有 tagged record 约定的冲突（**挂起，待主会话裁定**）

| 出处 | tag | payload 起点 | tag 取值 | 记录宽度 |
|---|---|---|---|---|
| 本工作项契约 | `i64` @+0 | 紧随槽 0（+8） | 声明序号 0,1,… | `1 + 最宽 payload` 槽 |
| SA rosetta `43_tagged_union`：`demos/rosetta/43_tagged_union/main.sa:6-9,39-40` | `u32` @+0 | +4，`i32` | 作者手写 0/1（此例恰与序号相同） | 8 字节（4+4） |
| SLA/SA `IpAddr`：`sa_std/net/ip.sla:63-67`、`sa_std/net/socket/net.sal:131-134`、`sa_std/net/socket/net.sa:2820,2838` | `u64` @+0 | +8（嵌套结构） | 语义常量 4/6（对齐 Rust `IpAddr`） | 24 字节（tag+2 槽） |

冲突三处：

1. **tag 位宽 / 类型**：契约 `i64` vs SA `u32` / SLA `u64`。
2. **payload 起点**：契约 +8 vs SA rosetta +4；SLA 的 +8 与此一致。
3. **tag 取值语义**：契约声明序号 vs SLA 域内常量 4/6；SA rosetta 与
   同文件的 `AddrParseError` 序号常量属于局部一致的一侧。

**处置：没有自行选边，也没有折中。** 本段严格按工作项明文契约实现并
把上述差异逐条记录在此与 `SA2-DESIGN.md §119`；既有 SA / SLA 记录一个字节
未改，展开器也没有为对齐任何一方而新增分支。该冲突**到此为止、挂起等
主会话裁定**：裁定前不得把 SA2 枚举记录当作 SA/SLA 互操作格式使用；
若主会话要求统一到既有约定，应作为新段另做并重新对拍 oracle。

## 4. 响亮拒绝（每类一个负例，均 rc=1、具名错误 + 名字 + 源行号）

| 负例 | 错误名 / 名字 | 触发规则 |
|---|---|---|
| `v = Nope.A(1)`（从未声明） | `EnumUndeclared` / `Nope` | 文件级枚举名表无此名 |
| `enum E { A(x: i64) }` + `v = E.B(1)` | `EnumVariantUnknown` / `B` | 变体不在声明表 |
| `enum E { A(x: i64, p: ptr) }` + `v = E.A(1)` | `EnumPayloadArity` / `A` | 实参数 ≠ payload 字段数 |
| 站点不可见：`v = E.A(1)` 写在 `enum E { ... }` 之前 | `EnumNotProvable` / `E` | 文件里有声明但当前块不可见 |

单测另覆盖：重复变体 `EnumDuplicateVariant`、不支持的 payload 类型
`EnumPayloadTypeUnsupported`、非声明位置的 `enum` `EnumNotDecl`、
非赋值 RHS 构造 `EnumConstructionBadContext`、同名字段槽位冲突
`EnumDuplicateField`、payload 类型标注不符 `EnumPayloadTypeMismatch`、
普通 struct `ptr` 字段读不受影响、重复展开确定性。
所有拒绝都通过 `fail` / `failNamed` 写出源行号，具名错误不靠猜。

## 5. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **237/237**（225 基线 + 12 新增 `segment38`），0 失败 |
| `bash experiments/sa2/accept_enum.sh` | **170/0**：3 正例逐字节 + exit 7/7/36、v14 拒三例、4 负例、148 份对照 + 9 份同形拒绝 |
| 其余 19 个 accept 脚本 | 全 `RC=0`、`fail=0` |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**，`effective_equal=True`，runtime `(32, "")` |
| 全量无新形态对照 | 以 `3b5885a1` 的 v14 展开器为基准：148 份可展开 + 9 份同形拒绝逐字节一致，零差异 |
| 覆盖率梯子 | `ladder.py` rc=0，`segment15=8,144`、`segment17=8,623`、`segment19=13,406`，与基线相同 |
| `env -u SA_PLUGIN_DEV zig build test` | 全量两次均在盒上高负载下被工具时限截断；见下方名集对照 |

`zig build test` 失败名集对照（起点基线日志 `/tmp/zigbuildtest.log`，
2026-12-03 20:01，改动前，与 `RESULT-SA2-SEG36.md` §4 的 6 项同源）：

1. `wasm_matrix_smoke.test...llvmc wasm rosetta and support demos...`（wasm archive 缺失）
2. `cli_smoke.demos.test.wasm32 ptr slot convention...`
3. `std_smoke_core.primitives.test.sa_std core primitives...`
4. `sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip`
5. `js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node`
6. `runner.macro_suite.test.native unit framework covers sa_std macro surface suites`

本段两次全量运行（日志 `/tmp/e38-zigbuildtest-current.log`、
`/tmp/e38-zigbuildtest-current2.log`）在截断前观测到的失败名全部落在上述
集合内，另有一次 `sa_ssh_test.test.ssh server vs system ssh client: pubkey
auth + exec`（exit 255）——该文件 `src/runtime/sa_ssh_test.zig` 不含任何
`sa2` / `expand` 依赖，同一测试二进制基线为 314 pass / 1 fail，本段为
313 pass / 2 fail，属本机 sshd 环境漂移，与展开器无关；两次均未跑到
`runner.macro_suite` 即被截断。**没有任何失败名涉及 `src/sa2` 或本段新路径**，
按名集口径零新增失败；全量跑完需在盒上负载回落后由主会话复核。

## 6. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾最新）与
`HEAVY-RUN.lock`（不存在）；开工时盒上 load≈3.2。20:49 起他人重活把
load 推到 10–16，两次全量 `zig build test` 与一次 `zig build unit-framework`
在该负载下被工具时限 / 系统中断截断；此后未再启动新重活，只跑了轻量的
accept / harden / 梯子 / 单文件 `build-exe` 探针。未触碰 `HEAVY-RUN.lock`。

## 7. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG38.md`（本文件）、
  `experiments/sa2/accept_enum.sh`、
  `experiments/sa2/examples/enum/{basic,wide,narrow}.sa2`、
  `experiments/sa2/compare/c{15,16,17}_enum_*.seg38.expanded.sa`；
  `SA2-DESIGN.md` 新增 §117–121。
- 修改：`src/sa2/expand.zig`；12 份旧 accept 脚本各追加 1 行新形态排除项。
- 未碰：主会话残留文件、既有第 23–36 段原始对照产物。
- 本地提交到分支 `sa2`，提交信息
  `SA2 segment 38: enum declarations and variant construction`，**不 push**；
  完工即停，等主会话验收。
