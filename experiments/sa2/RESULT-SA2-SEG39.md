# SA2 第 39 段：match 分派（声明枚举）

分支 `sa2`，起点 `bdff609b`（第 38 段提交），**只本地提交、不 push**。
本段以第 38 段的 enum 声明与变体构造为基础，沿用其布局契约（槽 0 `i64`
tag = 变体声明序号，payload 紧随 +8/+16，宽度 `1 + 最宽 payload`），
未另起炉灶。只改展开器 `src/sa2/expand.zig`（v15 → v16）、
`SA2-DESIGN.md` 新增 §122–126、新验收脚本 / 语料 / 手写 oracle，
以及 13 份旧 accept 脚本的新形态排除项；未动编译器与 SA 管线其他部分。
既有残留文件未碰；`__pycache__` / `_pool_dir` 未入仓。

## 0. 结论摘要

1. **窄形态、零新语义、零推导**：新增语句形态
   `match v { Variant(bind, ...) { ... } ... _ { ... } }`。主体只能是第 38 段
   可证的 enum 绑定；每个分支是独立 `parseBlock`（沿用 phase-2 出口自动
   `!`）；整段下降为 `__sa2_m_N_tag = load v+0 as i64` + 按 tag 比较的
   if/else 链 + 逐 slot 的 `bind = load v+<off> as <ty>`。没有新 SA 指令、
   没有类型推导、没有穿透。
2. **完备性静态校验**：必须覆盖全部变体或有 `_` 兜底；两者皆无则
   `MatchIncomplete` 并一次性列出全部缺失变体名；覆盖全部时链尾 else 为
   `panic(32)`，绝不静默落到 match 之后的代码。
3. **三正例全过**：展开与手写 SA oracle 逐字节相同，`sa check` ok，
   `sa build-exe` 运行退出码 **8 / 37 / 7**；三例均被 v15 拒绝。
4. **八负例逐名拒绝**：未知变体、重复变体、绑定个数错、主体不可证
   （普通整数 / 未声明名）、非完备列缺名、通配不在末位、重复通配，
   全部 rc=1、具名错误 + 名字 + 源行号。四个必需负例逐项留名证据。
5. **回归全绿**：展开器单测 **248/248**（237 基线 + 11 新增 `segment39`）；
   22 个 accept 脚本全 `RC=0`、`fail=0`（新 `accept_match.sh` **177/0**）；
   harden1 8/8、harden2 9/9 + runtime `(32, "")`；无新形态语料 v15/v16
   全量逐字节对照 151 份 + 9 份同形拒绝；梯子复跑
   `segment15=8,144`、`segment17=8,623`、`segment19=13,406`，0 行 / 0 pt。
   `zig build test` 全量两次均被盒上负载 / 工具时限截断；观测到的失败名集
   与起点基线同源，唯一多出的 `sa_http_server.h05`（并发 accept 时序）不含
   任何 `sa2` / `expand` 依赖，判为环境漂移（§5）。

## 1. 放行形态与下降

### 1.1 语法

```
match v {
    Circle(r) {
        ...
    }
    Square(s, p) {
        ...
    }
    _ {
        ...
    }
}
```

- 分支头是「变体名 + 载荷绑定名」，绑定名按声明 slot 顺序一一对应；
  无参变体可写 `Variant {` 或 `Variant() {`。
- `_` 是通配兜底，必须是最后一臂。
- 每个分支体是独立 `parseBlock`，声明只在分支内可见。
- `match` 只在语句位置触发；注释 / 字符串里的 `match` 不触发。

### 1.2 下降链

正例与手写 oracle（`compare/c18..c20*.seg39.expanded.sa`）：

| 正例 | 输入形态 | 手写 SA oracle 关键行 | check / build-exe |
|---|---|---|---|
| `examples/match/nested.sa2` | match 里套 if + 分支内提前 return | `__sa2_m_0_tag = load v+0 as i64`；`c0 = eq tag, 0`；`br c0 -> then/else`；嵌套 `L_SA2_then_1` / `L_SA2_end_1`；链尾 `panic(32)` | ok / 8 |
| `examples/match/vec_release.sa2` | 分支内 `xs = V.new()`，作用域出口自动 `!xs` | `xs = call @sa_vec_new()`；`!xs` 紧跟分支末 `jmp L_SA2_end_0`；另一分支无 `!` | ok / 37 |
| `examples/match/wildcard.sa2` | 双 payload 臂绑定 `x,p` + `!p`，通配兜底 | `x = load v+8 as i64`；`p = load v+16 as ptr`；`!p`；`L_SA2_else_0: return 42`（无 panic） | ok / 7 |

三份展开与手写 oracle **逐字节相同**（`cmp -s`）；三份被 v15 拒绝
（`TrailingContent`），证明它们确实依赖本段新形态。

生成的 tag 临时名与 eq 临时名（`__sa2_m_N_tag` / `__sa2_m_N_cK`）由确定性
计数器分配；输入含 `__sa2_` 前缀仍被 ReservedPrefix 拒绝，因此不会与
作者名冲突。`eq` / `br` / `panic(32)` / `load` 全部是既有 sa_std 指令，
没有新 lowering 规则。

## 2. 主体可证性

`match` 主体必须同时满足：当前或外层块中由 `NAME.Variant(...)` 构造
（`lookupStructValue` 命中）、其类型是合成枚举记录
（`StructDecl.is_enum_record`）、且存在对应 `EnumDecl`（取变体表）。
普通整数绑定（`n = add 1, 2`）、未声明名、`: string` 参数、普通 struct 值
等都是 `MatchSubjectNotEnum`，错误带主体名与源行号。没有任何
「看起来像 tag 的整数就当 enum」的猜测。

## 3. 分支作用域与释放

每个分支走完整 `parseBlock`，压入 const/struct/string/vec/buf/fnptr/enum
七张表并在退出时弹出；分支内声明不泄漏到其他分支或 match 之后。
phase-2 的同一套 `emitScopeExits` 负责分支出口与提前 `return` 的释放：
`vec_release.sa2` 的 `xs` 在分支出口自动 `!xs`；`nested.sa2` 在嵌套 if
的两条路径上分别释放同 scope 的活跃绑定。字符串字面量绑定按既有规则
不可显式 `!`（stack_alloc → StackEscape），因此作用域出口释放的交叉
场景用 Vec 绑定证明（需求为「Vec 或 string」）。

## 4. 响亮拒绝（每个必需项逐名留证据）

| 负例 | 错误名 / 名字 | 触发规则 |
|---|---|---|
| 分支写不存在的变体 `C(c)` | `MatchVariantUnknown` / `C` | 变体不在声明表 |
| 同一变体两个分支 `A` 两次 | `MatchDuplicateVariant` / `A` | 已覆盖变体再次出现 |
| 绑定个数与 payload 不符 `A(a)`（声明 2 slot） | `MatchBindingArity` / `A` | 绑定数 ≠ payload 字段数 |
| 主体是普通整数 `match n` | `MatchSubjectNotEnum` / `n` | 非 enum 构造绑定 |
| 主体未声明 `match q` | `MatchSubjectNotEnum` / `q` | 名字不在任何表中 |
| 非完备且缺 B、C | `MatchIncomplete` / `B,C` | 缺名一次性列出 |
| 通配后出现具名臂 | `MatchWildcardNotLast` / `A` | 通配必须末位 |
| 两个通配 | `MatchDuplicateWildcard` / `_` | 通配最多一个 |

全部通过 `fail` / `failNamed` 写出 1-based 源行号，具名错误不靠猜。
单测另覆盖：两变体逐字节、通配无 panic、嵌套 if + 早退、Vec 自动释放、
确定性、版本 v16。

## 5. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **248/248**（237 基线 + 11 新增 `segment39`），0 失败 |
| `bash experiments/sa2/accept_match.sh` | **177/0**：3 正例逐字节 + exit 8/37/7、v15 拒三例、8 负例、151 份对照 + 9 份同形拒绝 |
| 其余 21 个 accept 脚本 | 全 `RC=0`、`fail=0` |
| harden | `harden1/check.sh` **8/8**；`harden2/check.sh` **9/9**，`effective_equal=True`，runtime `(32, "")` |
| 全量无新形态对照 | 以 `bdff609b` 的 v15 展开器为基准：151 份可展开 + 9 份同形拒绝逐字节一致，零差异 |
| 覆盖率梯子 | `ladder.py` rc=0，`segment15=8,144`、`segment17=8,623`、`segment19=13,406`，与基线相同 |
| `env -u SA_PLUGIN_DEV zig build test` | 两次均在盒上负载下被工具时限截断；失败名集对照见下 |

`zig build test` 失败名集对照（起点基线日志 `/tmp/zigbuildtest.log`，
2026-12-03 20:01，改动前；与 `RESULT-SA2-SEG38.md` §5 的 6 项同源）：

1. `wasm_matrix_smoke...`（wasm32-wasi archive 缺失）
2. `cli_smoke.demos.test.wasm32 ptr slot convention...`
3. `std_smoke_core.primitives.test.sa_std core primitives...`
4. `sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip`
5. `js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node`
6. `runner.macro_suite.test.native unit framework covers sa_std macro surface suites`

本段两次全量运行（日志 `/tmp/e39-zigbuildtest.log`、
`/tmp/e39-zigbuildtest-run2.log`）在截断前观测到的失败名全部落在 1–5；
`runner.macro_suite` 两次均未跑到即被截断。另观测到
`sa_http_server.h05.test.v2 accept: concurrent acceptors receive each request
exactly once`：该文件 `src/runtime/sa_http_server/h05.zig` 全文无 `sa2` /
`expand` 引用（`grep -r sa2 src/runtime/` 为空），本段只改 `src/sa2/expand.zig`
与 SA2 实验目录，且独立 `zig test` 该模块需 build.zig 注入的 `sio` /
`sa_ws_stream` 模块，属本机网络并发时序受负载影响的测试；同一 SA2
展开器单测 248/248、22 个 accept 全绿、harden 全绿，无任何失败名涉及
`src/sa2` 或本段新路径。按名集口径零 SA2 相关新增失败；全量跑完需在盒上
负载回落后由主会话复核。

## 6. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾最新）与
`HEAVY-RUN.lock`（不存在）；开工时盒上 load≈5.3。未启动新重活，只跑
accept / harden / 梯子 / 单文件 `build-exe` 探针与两次受限的 `zig build test`。
未触碰 `HEAVY-RUN.lock`。harden2 运行会重写共享产物
`experiments/sa2/harden2/final-check.txt`（因旧 accept 脚本覆写了
`out/sa2expand`），已还原为起点版本，未纳入提交。

## 7. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG39.md`（本文件）、
  `experiments/sa2/accept_match.sh`、
  `experiments/sa2/examples/match/{nested,vec_release,wildcard}.sa2`、
  `experiments/sa2/compare/c{18,19,20}_match_*.seg39.expanded.sa`；
  `SA2-DESIGN.md` 新增 §122–126。
- 修改：`src/sa2/expand.zig`（phase 14，v15 → v16，11 个 `segment39` 单测）；
  13 份旧 accept 脚本各追加 1 行新形态排除项。
- 未碰：主会话残留文件、既有第 23–38 段原始对照产物、harden2 生成物。
- 本地提交到分支 `sa2`，提交信息
  `SA2 segment 39: match on declared enums`，**不 push**；
  完工即停，等主会话验收。
