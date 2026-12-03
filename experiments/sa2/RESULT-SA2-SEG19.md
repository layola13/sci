# SA2 第 19 段：memory_addr 表达式层形式

分支 `sa2`，起点 `05c7a996`，本地提交、不 push。展开器已是正式组件
`src/sa2/expand.zig`，本段在正式组件上做。R2184 放行边界：`memory_addr`
与表达式层同族、展开回单条既有指令、零新语义，过纯结构下降检验；
`EXPAND` 仍不放行，本段不碰；不做 `let`/`const`（第 20/21 段）。
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 与 `experiments/sa2/bloat_survey.py` 均保持原状。

## 0. 结论摘要

1. 对 41,998 自有行完成 `memory_addr` 逐行普查，4,979 行全部归类、0 行无法解析；
   形态清单由 `survey_memaddr.py` 实测产出，写入 `SA2-DESIGN.md §49–52`。
2. 实证形态导出 4 条 SA2 表达式层形式（load / store / ptr_add / stack_alloc），
   展开回同名的既有 SA 指令；独立成句时输出**逐字相同**，嵌套时下降为同指令 + 既有运算符。
   清单外形态一律 `error.BadMemoryForm` 响亮拒绝。
3. 覆盖 4,783 / 4,979 行（96.06%）；剩余 196 行是实证存在的 `^x` 借用值 store，
   身份透传、登记为剩余形态，不进表达式层、不计覆盖。
4. 梯子复跑：第 17 段 8,623 / 41,998 = **20.53%** → 第 19 段
   13,406 / 41,998 = **31.92%**，增量 **+4,783 行 = +11.39 个百分点**，
   与普查覆盖数逐行吻合，未放宽任何安全条件。

## 1. 普查形态表（实测）

脚本：`python3 experiments/sa2/survey_memaddr.py --probes /home/ctyun/sa2-probe
--srcs /home/ctyun/sa_all/sla`（只读；输出即下表数据源）。口径与
`baseline_split.py:115` 一致：`load/store/ptr_add/stack_alloc` 四类指令的自有行。

### 1.1 按指令

| 指令 | 自有行 | 占池比 | SA 形态（实测原样） |
|---|---:|---:|---|
| `load` | 1,998 | 40.13% | `x = load <base>+<off> as <ty>` |
| `store` | 1,603 | 32.19% | `store <base>+<off>, <val> as <ty>` |
| `ptr_add` | 910 | 18.28% | `x = ptr_add <base>, <off>` |
| `stack_alloc` | 468 | 9.40% | `x = stack_alloc <size>` |
| **合计** | **4,979** | **100%** | 0 行无法归类 |

### 1.2 基址 × 偏移 × 值（全部实测组合）

| 组 | 基址 | 偏移 | 值 | 行数 |
|---|---|---|---|---:|
| load | tmp | int | — | 961 |
| load | sym | sym | — | 482 |
| load | sym | int | — | 324 |
| load | tmp | sym | — | 231 |
| store | sym | int | tmp | 756 |
| store | tmp | int | tmp | 421 |
| store | sym | sym | tmp | 94 |
| store | tmp | int | sym | 55 |
| store | sym | int | sym | 39 |
| store | tmp | int | int | 36 |
| store | tmp | sym | tmp | 6 |
| store | tmp/sym | int | `^x` 借用 | 196 |
| ptr_add | sym | tmp | — | 376 |
| ptr_add | tmp | tmp | — | 291 |
| ptr_add | sym | int | — | 242 |
| ptr_add | tmp | int | — | 1 |
| stack_alloc | — | — | sym (`Slice_SIZE`) | 304 |
| stack_alloc | — | — | int (`8`/`1`) | 164 |

- 偏移：`+` 两侧恒无空格；无负数、无十六进制、无缩放乘数。高频字面量
  `0`(1,435)、`8`(306)、`24`(255)、`16`(233)；符号偏移仅 `Vec_len`(416)、
  `Vec_ptr`(285)、`Vec_cap`(100)、`Slice_ptr`(6)、`Slice_len`(6)。
- 宽度/类型 7 种：`u64` 1,602、`ptr` 1,195、`u16` 300、`u8` 292、`i64` 103、
  `u32` 86、`i32` 23。
- 与 load/store 的组合：910/910 个 `ptr_add` 结果在同函数内被再次引用，
  典型为 `ptr_add` → `load <addr>+0` / `store <addr>+0, v`。
- 完整表与理由见 `SA2-DESIGN.md §50–51`。

## 2. 实现范围

- 新增 Expr primary：`mem_load` / `mem_ptr_add` / `mem_stack_alloc`
  （`src/sa2/expand.zig:370`、`:387`）。
- 严格形态识别：`parseMemTail` / `parseMemWhole` / `memAtBoundary`
  （`:477`、`:553`、`:452`），`IDENT` 允许 `%`（宏局部），`INT` 仅十进制非负数，
  `as` 后缀仅限 §1.2 的 7 种类型。
- 展开映射（`:1070` 起）：`load` → `load`、`ptr_add` → `ptr_add`、
  `stack_alloc` → `stack_alloc`，均为既有单条指令，零新语义、零类型推导。
- 独立成句走身份路径（`:1177`），逐字返回原始行、保持 `.raw` 的作用域/所有权跟踪；
  `store` 作为语句识别并身份透传（`:1385`）。
- 清单外形态 → `error.BadMemoryForm`，展开失败并打印
  `memory_addr boundary: ...`（`:1403`），登记于 `SA2-DESIGN.md §52`。
- `expander_version` 由 `sa2-expand-v1` 升到 `v2`（`:1651`），使导入缓存失效。
- 未碰：`EXPAND`、`let`/`const`、`RESULT_ALL_DEMOS.md`、`bloat_survey.py`。

## 3. 验收证据

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **73/73**（68 基线 + 5 项 segment19 新增，`:2779` 起） |
| 反向兼容 | 旧/新展开器对 75 份既有 `.sa2` 逐字节比对，**75/75 无差异** |
| 八期验收脚本 | `accept.sh` 7/7、`accept_s2.sh` 11/11、`accept_ternary.sh` 8/8、`accept_expr.sh` 8/8、`accept_bitwise.sh` 6/6、`accept_unsigned.sh` 7/7、`harden1/check.sh` 全部通过、`harden2/check.sh` 9/9 且 effective_equal=True，均不退化 |
| 本段新脚本 | `bash experiments/sa2/accept_memaddr.sh` → **14/14**（6 对正例 `sa check` + `sa run` 退出码/stdout 一致；8 项响亮拒绝负例均 rc=1 + BadMemoryForm） |
| 三利用率文件复跑 | `util/account.py`：`hashmap`/`binary_heap`/`vec_deque` 三份 `.util.sa2` 均 `verify=true`、探针 `(32, "")`，与手写原件一致；`accounting.json` 未变 |

正例清单：`slot_basic`(exit 7)、`ptr_chain`(9)、`nested_load`(9)、`nested_shift`(14)、
`widths`(12)、`offsets`(6)。其中 `nested_load` / `nested_shift` 是真正的下降用例
（`.sa2` 把 load 嵌进表达式，`.sa` 显式写出 `t0 = load ...` + 运算符）。

## 4. 梯子复跑前后对照（分母 41,998 自有行）

脚本：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe
--srcs /home/ctyun/sa_all/sla`（新增 `segment19` 状态，`:46`、`:59`、`:190`）。

| 文件 | 自有行 | 第 15 段 | 第 17 段 | 第 19 段 | memory_addr 增量 |
|---|---:|---:|---:|---:|---:|
| `test_smoke2_http_server.sa` | 14,493 | 3,390 | 3,627 | 5,006 | +1,379 |
| `test_unit_reg1_dns_codec_a.sa` | 9,524 | 1,279 | 1,325 | 3,082 | +1,757 |
| `test_smoke1_process.sa` | 5,483 | 1,159 | 1,294 | 1,799 | +505 |
| `bytes.sa` | 4,926 | 877 | 912 | 1,508 | +596 |
| `bigint.sa` | 3,873 | 725 | 750 | 1,255 | +505 |
| `net.sa` | 3,379 | 714 | 715 | 756 | +41 |
| **合计（函数/@test 区）** | **41,678** | **8,144** | **8,623** | **13,406** | **+4,783** |

按任务指定的 41,998 总集口径（另含 320 行自有 vtable 常量）：

| 口径 | 覆盖行 | 覆盖率 |
|---|---:|---:|
| 第 15 段 | 8,144 | 19.39% |
| 第 17 段（本段起点） | 8,623 | **20.53%** |
| 第 19 段（本段终态） | 13,406 | **31.92%** |
| **增量** | **+4,783** | **+11.39 pt** |

逐行增量与普查的覆盖池 4,783 行完全相等，说明没有多计一笔、也没有把
未覆盖形态算进来。

## 5. 剩余形态名单（不凑数）

| 剩余形态 | 行数 | 占 memory_addr 池 | 处置 |
|---|---:|---:|---|
| `store <base>+<int>, ^<name> as <ty>`（借用/搬移值） | 196 | 3.94% | 实证存在但值不是表达式层操作数；身份透传，登记为边界，不计覆盖 |

`^x` 与 `transfer` / 裸 `^x` 同族，会触及所有权/自动叹号语义；把它纳入表达式层
等于引入新语义，按铁规停下。其余大池仍按第 16 段基线：`EXPAND` 1,526 行
（§9 铁规不碰）、多使用非字面量 temp def（§31–34 安全谓词拒绝）。
未为凑数放宽任何一条安全条件。

## 6. 落盘与提交

- 本段改动：`src/sa2/expand.zig`、`experiments/sa2/SA2-DESIGN.md`、
  `experiments/sa2/ladder.py`、`experiments/sa2/survey_memaddr.py`、
  `experiments/sa2/accept_memaddr.sh`、`experiments/sa2/examples/memaddr/*`、
  本文件。均在本地提交到分支 `sa2`，**不 push**。
- `RESULT_ALL_DEMOS.md`、`bloat_survey.py` 的既有工作区改动未纳入本次提交。
