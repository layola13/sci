# SA2 第 21 段：const 字面量常量（R2185 裁决放行，let 已在第 20 段先行）

分支 `sa2`，起点 `bb4e0baa`（第 20 段已落地），本地提交、不 push。
展开器正式组件 `src/sa2/expand.zig`。铁规照旧：`const` 只做**整数/浮点
字面量的整词替换**——展开期把 const 名替换为其字面量文本，替换发生在
表达式解析之前，替换后走既有通路，零新语义。非字面量 RHS（表达式、
call 结果、字符串）属于常量折叠＝新语义，一律响亮拒绝并登记；不做类型
推导、不做字符串/Vec 糖、不碰 R1/R5 与 `EXPAND`。
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的既有改动与
`experiments/sa2/bloat_survey.py` 保持原状，未纳入本段。

## 0. 结论摘要

1. 先量后做：`experiments/sa2` + `/home/ctyun/sa2-probe` 的 `.sa2` 共 **111 份**，
   裸 `const` 声明 **0 行**、`const` 词元（去注释/字符串）**0 行**；SA 原生
   `@const` **1 行**（逐字透传、豁免）；`.sla` 中带类型 `const NAME: ty = ...`
   **25 条**（20 条数值 RHS）属 SLA 语料，不是 SA2 实据 → 类型注记按零实据
   响亮拒绝并登记（`SA2-DESIGN.md §57/§59`）。
2. 形态：文件/块作用域声明位 `const NAME = <literal>`；RHS 仅整数（含负号）、
   浮点字面量或**已声明** const 名的链式引用（无环）。声明行被消费、零输出、
   不改 phase-2 auto-!；引用点整词替换，字符串/`//`/`@`-前缀（含 `@const`）
   豁免。跨层同名按 SA 既有规则**内层遮蔽外层**，同层重定义响亮拒绝。
3. `expander_version`：`sa2-expand-v3` → `sa2-expand-v4`（缓存键失效）。
   不含 const 的既有 `.sa2` 全量对照：旧 v3 / 新 v4 逐份 `cmp`，
   **85/85 逐字节相同**；6 份 v3 拒绝件 v4 仍拒绝，状态零变化。
4. 验收全绿：`zig test` **82/82**（78 基线 + 4 新增）；八期脚本
   7/11/8/8/6/7 + harden1 8/8 + harden2 9/9（`effective_equal=True`、runtime
   `(32, "")`）+ memaddr 14/14 + let 12/12 均不退化；新 `accept_const.sh`
   **106/0**（6 正例 + 9 负例 + 85 全量对照 + 6 负例状态一致）。
5. 梯子复跑：仍为 **13,406 / 41,998 = 31.92%**，相对第 20 段增量 **0 行 / 0 pt**。
   如实报：`const` 给的是可写性（一个字面量多一种写法），不是解锁新行；语料
   本就没有 SA2 `const` 声明可计覆盖，没有为数字把别的形态算进来。

## 1. 形态测量与裁决

| 项 | 实测 | 处置 |
|---|---:|---|
| `.sa2` 文件（两段普查域） | 111 份 | 普查全集 |
| `.sa2` 裸 `const` 声明 | 0 行 | 新增可写形态，不是解锁既有行 |
| `.sa2` 中 `const` 词元（去注释/字符串） | 0 行 | 同上；覆盖率涨幅应为 0 |
| `.sa2` 中 SA 原生 `@const` | 1 行 | 既有语法，整行豁免、逐字透传 |
| `.sla` 带类型 const | 25 条（20 条数值 RHS） | SLA 实据，不是 SA2；类型注记拒绝 |
| 非字面量 RHS（表达式/call/字符串） | 零放行依据 | 响亮拒绝并登记（折叠＝新语义） |

词元口径 `(^|[^A-Za-z0-9_@])const([^A-Za-z0-9_]|$)`，先去 `//` 注释与字符串
字面量；整词替换在展开器里同样对字符串、注释、`@`-前缀标识符豁免，避免误报。

## 2. 实现范围（`src/sa2/expand.zig`）

- 新增 `ConstEntry` / `ConstScope`（`:112`）与 `Ctx.const_scopes`：每个
  `parseBlock` 一个表（index 0 = 文件作用域），块尾/错误路径均弹出。
- `isConstKeywordAt` / `containsConstToken` / `constDeclParts` /
  `isLiteralToken` / `lookupConst` / `resolveConstRhs` / `constErrorMessage`
  （`:1277` 起）：声明位消费 const，`RHS` 只允许整数 `-?[0-9]+`、浮点
  `-?[0-9]+\.[0-9]+` 或已声明名的链引用；非字面量、未声明、自引用/环、
  同层重定义分别给出具名错误，CLI 打印 `line N: <原因> (<错误名>)`。
- `prescanFutureConsts`（`:1467`）在块入口前扫本块声明名到 future 集，
  使"声明前引用"响亮失败（`ConstUseBeforeDecl`），不静默当成普通寄存器；
  嵌套块跳过，块级 const 不进入外层表。
- `substituteConsts`（`:1500`）在表达式解析**之前**做整词替换；`parseBlock`
  声明位处理见 `:1702`。`store` 独立句与 `while`/`for` 条件也改走替换后的
  行文本，保证与 `if`、赋值 RHS 同一口径。无 const 在作用域时整段跳过，
  不分配、不改写任何字节。
- `parseLoop` 接收替换后的行文本；独立 `store` 输出 `.raw = effective_line`，
  故 `store p+OFF, ...` 与 `store p+8, ...` 展开一致。
- `expander_version` 由 `sa2-expand-v3` 升到 `sa2-expand-v4`（`:2079`）。
- 未碰：类型注记、可变性、作用域规则变化、R1/R5、`EXPAND`、两个既有残留。

## 3. 验收证据

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **82/82**（78 基线 + 4 segment21，新增从 `:3390` 起） |
| 全量对照（旧 v3 / 新 v4） | 85 份可展开既有 `.sa2` 逐字节 `cmp` **85/85 无差异**；6 份 v3 拒绝件 v4 仍拒绝 |
| 八期验收脚本 | `accept.sh` 7/7、`accept_s2.sh` 11/11、`accept_ternary.sh` 8/8、`accept_expr.sh` 8/8、`accept_bitwise.sh` 6/6、`accept_unsigned.sh` 7/7、`harden1/check.sh` 8/8、`harden2/check.sh` 9/9（`effective_equal=True` + runtime `(32, "")`）、`accept_memaddr.sh` 14/14、`accept_let.sh` 12/12 |
| 本段新脚本 | `bash experiments/sa2/accept_const.sh` → **106/0**（6 正例 + 9 负例 + 85 全量对照 + 6 状态一致） |
| 三利用率文件复跑 | `util/account.py`：`hashmap`/`binary_heap`/`vec_deque` 三份 `.util.sa2` 均 `verify=true`、探针 `(32, "")`；`accounting.json` 与 leftover 台账逐字节未变 |

`accept_const.sh` 正例：`expr`(exit 9)、`memaddr`(9)、`cond`(7)、`block`(11)、
`shadow`(5)、`chain`(12)。每例把 const 形态与**字面量拼写基线**用同一展开器
展开后 `cmp` 逐字节比对，再 `sa check` + `sa run` 比对退出码与 stdout。
负例：`nonliteral_expr` / `nonliteral_call` / `cycle_self` / `undeclared_chain` /
`chain_use_before` / `redefinition` / `use_before_decl` / `typed_annotation` /
`non_decl`，均 rc=1 且带对应错误名。全量对照钉住第 20 段提交 `bb4e0baa`
的 v3 展开器为基准，覆盖 `experiments/sa2/**` 与 `/home/ctyun/sa2-probe`
的 `.sa2`，提交后复跑口径不变。

## 4. 梯子复跑前后对照（分母 41,998 自有行）

脚本：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe
--srcs /home/ctyun/sa_all/sla`（未改梯子口径，未新增"覆盖"状态）。

| 文件 | 自有行 | 第 19 段 | 第 20 段 | 第 21 段（本段） | 本段增量 |
|---|---:|---:|---:|---:|---:|
| `test_smoke2_http_server.sa` | 14,493 | 5,006 | 5,006 | 5,006 | 0 |
| `test_unit_reg1_dns_codec_a.sa` | 9,524 | 3,082 | 3,082 | 3,082 | 0 |
| `test_smoke1_process.sa` | 5,483 | 1,799 | 1,799 | 1,799 | 0 |
| `bytes.sa` | 4,926 | 1,508 | 1,508 | 1,508 | 0 |
| `bigint.sa` | 3,873 | 1,255 | 1,255 | 1,255 | 0 |
| `net.sa` | 3,379 | 756 | 756 | 756 | 0 |
| **合计（函数/@test 区）** | **41,678** | **13,406** | **13,406** | **13,406** | **0** |

按任务指定的 41,998 总集口径（另含 320 行自有 vtable 常量）：

| 口径 | 覆盖行 | 覆盖率 |
|---|---:|---:|
| 第 20 段 | 13,406 | 31.92% |
| 第 21 段（本段终态） | 13,406 | **31.92%** |
| **增量** | **0** | **0 pt** |

原因：`const` 给的是可写性（同一字面量多一种写法），不是解锁新行；语料里
本来就没有 SA2 `const` 声明可供计覆盖。没有为了数字把 `.sla` 的 25 条带类型
const、§52 的剩余形态或 `EXPAND`(1,526 行) 算进来。

## 5. 不凑数与避让记录

- `.sla` 的 25 条带类型 const 虽有 20 条数值 RHS，但不是 SA2 形态零实据 →
  按 §59 拒绝并登记，没有"看起来合理"就加类型注记；`mut` 同样拒绝。
- 非字面量 RHS 一律拒绝：没有折叠 `1 + 2`、没有求值 `call @f()`，也没有
  把字符串当常量；链引用只解析已声明名并带 visited 防御环。
- 未触碰剩余的 `^x` 借用值 store(196 行)、`EXPAND`(1,526 行)、多使用非
  字面量 temp def 等既有边界；浮点 RHS 只登记声明，进入表达式仍撞既有
  `FloatOutOfScope`。
- 动手前查了盒上中继公告（#28844 单重活协调令）：09:00 实测负载 2.09、
  可用内存 11G、无 `HEAVY-RUN.lock`，Kit 07:21 报备的 t100k LLVM 238 逐 mod
  二分已无进程/无报备在跑；盒上仅小火车单文件 tabwriter `build-exe` 短探针。
  本段验收均为轻量展开、小例 `sa check`/`sa run` 与三份既有利用率文件复跑，
  未发起重型构建，未与重活撞车。
- 既有工作区残留 `RESULT_ALL_DEMOS.md` 与 `bloat_survey.py` 的 md5 在复跑前后
  一致，未改动、未纳入提交；python 复跑产生的 `__pycache__` 已清除。

## 6. 落盘与提交

- 本段改动：`src/sa2/expand.zig`、`experiments/sa2/SA2-DESIGN.md`、
  `experiments/sa2/accept_const.sh`、`experiments/sa2/examples/const/*`、
  本文件。均在本地提交到分支 `sa2`，**不 push**。
- `RESULT_ALL_DEMOS.md`、`bloat_survey.py` 的既有工作区改动未纳入本次提交。
