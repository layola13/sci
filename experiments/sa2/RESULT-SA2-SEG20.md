# SA2 第 20 段：let 声明标记（R2185 放行）

分支 `sa2`，起点 `c31a6c56`（第 19 段已落地），本地提交、不 push。展开器正式组件
`src/sa2/expand.zig`。R2185 的放行理由即铁规：`let` 是**纯擦除型声明标记**——
只被消费、不产生任何 SA 里没有的东西。`let+const` 本段只做 `let`，`const` 留第 21 段。
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的既有改动与 `experiments/sa2/bloat_survey.py`
均保持原状，未纳入本段。

## 0. 结论摘要

1. 语料普查：`experiments/sa2/**/*.sa2`（95 份）+ `/home/ctyun/sa2-probe` +
   `/home/ctyun/sa_all/sla` 的 `.sa/.sa2`，`let` 声明 **0 行**；带类型注记的
   `let name: ty = ...` **0 条实据**（唯一含 `let` 的字节是 rosetta demo 字符串
   字面量 `utf8:"let"`，不是声明）。按铁规**响亮拒绝并登记**，不凭想象加。
2. 目标形态只有一种：行首 `let name = <既有 RHS 形态>`；展开结果与去掉 `let`
   后的现行展开逐字节相同。非声明位 `let`、缺名、缺 `=`、缺值、类型注记、
   `mut` 一律响亮报错。
3. `expander_version`：`sa2-expand-v2` → `sa2-expand-v3`。不含 `let` 的既有
   `.sa2` 逐字节不变：**81/81**（第 19 段的 75 份 + 新增 6 份 memaddr），
   6 份负例仍以原样 rc=1 拒绝。
4. 验收全绿：`zig test` **78/78**（73 基线 + 5 新增）；八期脚本
   7/11/8/8/6/7 + harden1 全通过 + harden2 9/9（`effective_equal=True`、
   runtime probe `(32, "")`）+ memaddr 14/14；新 `accept_let.sh` **12/12**。
5. 梯子复跑：仍为 **13,406 / 41,998 = 31.92%**，相对第 19 段增量 **0 行 / 0 pt**。
   如实报：`let` 是**可写性**不是覆盖，没有解锁任何原先未覆盖的行，
   不为数字把别的东西算进来。

## 1. 形态测量与类型注记裁决

| 项 | 实测 | 处置 |
|---|---:|---|
| 语料现行声明写法 | 裸赋值 `x = ...` | 既有通路，不变 |
| 语料中 `let` 声明 | 0 行 | 目标形态为新增可写形态 |
| `let name: ty = ...` 实据 | 0 条 | **拒绝**，登记于 `SA2-DESIGN.md §56` |
| 字符串里的 `let` | 1 处（`utf8:"let"`） | 非声明，误报防护已覆盖 |

普查口径：词元边界 `(^|[^A-Za-z0-9_])let([^A-Za-z0-9_]|$)`；展开器
`containsLetToken` 对注释与字符串字面量做豁免，避免误报。

## 2. 实现范围（`src/sa2/expand.zig`）

- 新增 `isLetKeywordAt` / `deLetLine` / `containsLetToken` / `letErrorMessage`
  （`:1184` 起）：`parseBlock` 在声明位消费 `let`，只删关键字与其后空白，
  剩余字节原样交给既有 `expandAssignment` / `parseExpression` / `.raw` 通路。
- 非声明位词元扫描在任何关键字分派之前执行，因此 `if let c {` / `while let c {`
  / `x = let y = 1` 都走同一条响亮拒绝路径；注释与字符串不算词元边界。
- 缺名 / 缺 `=` / 缺值 / 类型注记 / `mut` 分别给出具名错误
  `LetMissingName` / `LetMissingEq` / `LetMissingValue` /
  `LetTypedAnnotation` / `LetMutNotReleased`，CLI 打印 `line N: <原因> (<错误名>)`。
- `expander_version` 由 `sa2-expand-v2` 升到 `sa2-expand-v3`（`:1747`），
  使 `import_cache.zig` 的缓存键失效。
- 未碰：`const`、类型推导、可变性区分、作用域规则、R1/R5、`EXPAND`、
  `RESULT_ALL_DEMOS.md`、`bloat_survey.py`。

## 3. 验收证据

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **78/78**（68 基线 + 5 segment19 + 5 segment20，新增从 `:2958` 起） |
| 反向兼容（第 19 段 75 份对照法） | 旧(v2)/新(v3) 对全部 81 份可成功展开的既有 `.sa2` 逐字节比对，**81/81 无差异**；6 份负例 rc 不变 |
| 八期验收脚本 | `accept.sh` 7/7、`accept_s2.sh` 11/11、`accept_ternary.sh` 8/8、`accept_expr.sh` 8/8、`accept_bitwise.sh` 6/6、`accept_unsigned.sh` 7/7、`harden1/check.sh` 8/8、`harden2/check.sh` 9/9 且 `effective_equal=True` + runtime `(32, "")`、`accept_memaddr.sh` 14/14，均不退化 |
| 本段新脚本 | `bash experiments/sa2/accept_let.sh` → **12/12**（4 正例 + 8 负例） |
| 三利用率文件复跑 | `util/account.py`：`hashmap`/`binary_heap`/`vec_deque` 三份 `.util.sa2` 均 `verify=true`、探针 `(32, "")`；`accounting.json` 与 leftover 台账未变 |

`accept_let.sh` 正例：`expr`(exit 9)、`call`(12)、`memaddr`(9)、`block_auto`(21)。
每例先由 `.sa2` 机械去掉行首 `let ` 得到裸形态，两边用同一展开器展开后
`cmp` 逐字节比对，再 `sa check` + `sa run` 比对退出码与 stdout。
负例：`non_decl_rhs` / `non_decl_cond` / `non_decl_loop` / `no_name` / `no_eq` /
`no_value` / `typed_annotation` / `mut_modifier`，均 rc=1 且带对应错误名。

## 4. 梯子复跑前后对照（分母 41,998 自有行）

脚本：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe
--srcs /home/ctyun/sa_all/sla`（未改梯子口径，未新增"覆盖"状态）。

| 文件 | 自有行 | 第 17 段 | 第 19 段 | 第 20 段 | 本段增量 |
|---|---:|---:|---:|---:|---:|
| `test_smoke2_http_server.sa` | 14,493 | 3,627 | 5,006 | 5,006 | 0 |
| `test_unit_reg1_dns_codec_a.sa` | 9,524 | 1,325 | 3,082 | 3,082 | 0 |
| `test_smoke1_process.sa` | 5,483 | 1,294 | 1,799 | 1,799 | 0 |
| `bytes.sa` | 4,926 | 912 | 1,508 | 1,508 | 0 |
| `bigint.sa` | 3,873 | 750 | 1,255 | 1,255 | 0 |
| `net.sa` | 3,379 | 715 | 756 | 756 | 0 |
| **合计（函数/@test 区）** | **41,678** | **8,623** | **13,406** | **13,406** | **0** |

按任务指定的 41,998 总集口径（另含 320 行自有 vtable 常量）：

| 口径 | 覆盖行 | 覆盖率 |
|---|---:|---:|
| 第 17 段 | 8,623 | 20.53% |
| 第 19 段 | 13,406 | 31.92% |
| 第 20 段（本段终态） | 13,406 | **31.92%** |
| **增量** | **0** | **0 pt** |

原因：`let` 给的是**可写性**（同一声明多一种写法），不是解锁新行；语料里
本来就没有 `let` 声明可供计覆盖。没有为了数字把 §52 的剩余形态或
`EXPAND`(1,526 行) 算进来。

## 5. 不凑数与避让记录

- 类型注记 `let name: ty = ...` 零实据 → 拒绝并登记（`SA2-DESIGN.md §54/§56`），
  没有因为"看起来合理"就加；`mut` 同样拒绝。
- 未触碰剩余的 `^x` 借用值 store(196 行)、`EXPAND`(1,526 行)、多使用非字面量
  temp def 等既有边界。
- 动手前查了盒上中继公告（#28844 单重活协调令）：Kit 07:21 报备的 t100k
  LLVM 238 逐 mod 二分在 08:35 实测无进程、无 `HEAVY-RUN.lock`，Muse 08:21
  状态标注 Kit 无在跑任务；期间只有他方短时 `sa build-exe` 探针。本段全部验证
  均为轻量展开 / 小例 `sa check` / `sa run`，未发起重型构建，未与重活撞车。

## 6. 落盘与提交

- 本段改动：`src/sa2/expand.zig`、`experiments/sa2/SA2-DESIGN.md`、
  `experiments/sa2/accept_let.sh`、`experiments/sa2/examples/let/*`、
  本文件。均在本地提交到分支 `sa2`，**不 push**。
- `RESULT_ALL_DEMOS.md`、`bloat_survey.py` 的既有工作区改动未纳入本次提交。
