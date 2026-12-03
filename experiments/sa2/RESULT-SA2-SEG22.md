# SA2 第 22 段：string / Vec 形态普查（纯测量段，禁止改展开器 / 禁止实现新糖）

分支 `sa2`，起点 `1e6d0ae5`（第 21 段本地提交），本地提交、不 push。
本段是 R2185 复议的前置：string 与 Vec 上轮被否，理由之一是「覆盖收益未实测」。
本段只产出那个实测数字，供主会话带数重新提票。**展开器 `src/sa2/expand.zig`
与 `SA2-DESIGN.md` 的语法面一律不动**，DESIGN 只新增一节（§60）记录普查口径。
既有未提交残留 `experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与
`experiments/sa2/bloat_survey.py` 未碰、不纳入提交。

## 0. 结论摘要

1. **string**：命中 **981 行 / 41,998 = 2.336 个百分点**。660 个构造点按种类分布：
   字面量常量 `LIT` 305、`SLICE_NEW_LIT` 304、`BUF_FROM_UTF8` 38、`SLICE_NEW_OTHER` 3、
   `BUF_AS_BYTES` 4、`BUF_AS_STR` 3、`FORMAT_BEGIN` 3；链接 321 行
   （`STR_PTR` 123、`STR_LEN` 108、`PASS_CALL` 86、`STRING_LEN` 3、`FORMAT_PUSH*` 1）。
2. **Vec**：严格口径命中 **1,244 行 / 41,998 = 2.962 个百分点**
   （`VEC_FIELD_*` 801、`VEC_CLONE` 142、`VEC_PUSH` 100、`VEC_INDEX_CHAIN` 90、
   `VEC_NEW` 47、`VEC_LEN_CALL` 36、`VEC_AS_SLICE` 28）。
   泛化 `L_INDEX_OK` 边界检查块 382 行单列、**不计入严格上限**；宽口径合计
   1,626 行 = 3.872 个百分点。
3. **接收者可判性（上轮否决的核心子问，用数字回答）**：核心读写操作
   （push/get/set/len，965 个操作点）中，**同函数可判 620 / 965 = 64.25%**，
   **不可判 345 / 965 = 35.75%**；若把 `VEC_CLONE` 的源也算进来（1,107 个），
   可判 620 = 56.01%、不可判 487 = 43.99%。即使按最有利于放行的口径，仍有
   **约 1/3 到 44% 的 Vec 操作点的接收者在同函数里没有构造声明**——上轮
   「需要接收者类型追踪」的否决理由得到实测确认。
4. 两项严格口径合计 **2,225 行 = 5.298 个百分点**（宽口径 2,607 行 = 6.207 pt）。
   这是**上限**不是可得收益：已排除 `!x` 释放（12,975 行）、`VEC_FREE`（278 行），
   不把通用 `EXPAND` 池（1,526 行）与 `memory_addr` 池（4,979 行）叠加进来抬数；
   与 `memory_addr` 重叠的 801 行 `Vec_len/ptr/cap` 单列供主会话去重。

## 1. 普查口径（先写清，再统计）

脚本：`experiments/sa2/survey_str_vec.py`，可复跑：

```sh
python3 experiments/sa2/survey_str_vec.py \
  --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla
```

只读盒上文件、不写盘；导入 `baseline_split.py` 的 `FILES` / `source_functions` /
`own_regions` / `split`，归属口径与第 16 段逐字一致。完整口径 D0–D6 写在脚本
docstring，摘要如下：

- **D0 分母**：`baseline_split.split` 的 `own` 合计 = **41,998** 行（含 320 行自有
  vtable 常量）；链走查范围为 `own_regions` 的 **41,678** 行函数/@test 区，
  两者差即那 320 行常量，比例一律用 41,998。
- **D1 一条链**：从一个**构造点**出发，在同一函数/@test 区内、沿行序向后紧邻的
  协议链接序列；种子一次，吸收引用「链内已产生值」（直接引用或经同函数
  `x = y` 别名赋值传递）的协议行；遇控制流标签、非协议行或区尾即停。
  `!x` 释放行与空行走链时跳过，**不计入链长也不计入命中行**。链长 = 链内协议行数
  （含构造点）。
- **D2 命中行**：全部协议行的**并集**，按 (文件, 行号) 去重；一条链接被多条链
  引用只归给最近的上游构造点一次，避免重复计数。
- **D3 string 构造点**：`LIT` = `@const SLA_STR_n = utf8:"..."`；
  `SLICE_NEW_LIT` = `EXPAND SLICE_NEW dst, &SLA_STR_n, len`；
  `SLICE_NEW_OTHER` = 源非字面量；`BUF_FROM_UTF8` = `EXPAND
  STRING_BUF_FROM_UTF8_UNCHECKED dst, src`；`BUF_AS_BYTES` / `BUF_AS_STR`；
  `FORMAT_BEGIN`（+ `FORMAT_PUSH_*` 归其链）。链接：`STR_PTR` / `STR_LEN` /
  `STRING_LEN` / `SLICE_GET*` / `PASS_CALL`（调用实参里传入链内值的 call 行）。
- **D4 Vec 构造点**：`VEC_NEW`（`EXPAND VEC_NEW dst`）、`VEC_CLONE`
  （`EXPAND VEC_CLONE dst, src, width`，dst 为新值）。操作链：`VEC_PUSH` /
  `VEC_AS_SLICE` / `VEC_LEN_CALL`（`call @sa_vec_len(&recv)`）/ `VEC_FIELD_LEN|PTR|CAP`
  （`load|store recv+Vec_len|Vec_ptr|Vec_cap`）/ `VEC_INDEX_CHAIN`
  （`br ... -> L_VEC_INDEX_OK*` 的边界检查块）。`L_INDEX_OK*`（泛化）单列、不进上限。
- **D5 接收者可判性**：接收者 `recv` ∈ 同函数 Vec 值集合 `V` 则**可判**；
  `V` = 本区 `VEC_NEW`/`VEC_CLONE` 的 dst，再对同区 `x = y` 整行赋值做不动点
  传播。否则**不可判**（函数参数、跨函数返回值、从结构体字段取出的 Vec 等，
  SA 文本里没有构造声明，必须做接收者类型追踪）。
- **D6 上限估算**：命中行 / 41,998 即「若放行且全部转化的可覆盖行」占比；另给
  「每链压成 1 行」的节省行数 = 命中行 − 链数（近似）。明确排除 `!x` /
  `VEC_FREE` / `STRING_BUF_FREE` 等释放行，也不叠加通用 `EXPAND` 池与
  `memory_addr` 池。

## 2. string 形态普查

### 2.1 命中与链

| 项 | 实测 |
|---|---:|
| 命中行（并集） | **981** |
| 占 41,998 | **2.336 pt** |
| 构造点 / 链数 | 660 |
| 链接行 | 321 |
| 链长分布 | 1 行 387 链、2 行 225 链、3 行 48 链 |
| 若每链压成 1 行的节省行 | 321 |

按文件：`test_smoke2_http_server.sa` 562、`test_smoke1_process.sa` 249、
`test_unit_reg1_dns_codec_a.sa` 156、`bigint.sa` 8、`bytes.sa` 3、`net.sa` 3。
string 与 Vec 命中行交集为 **0**，两项可直接相加不重复。

### 2.2 构造点种类分布（每种 2 个原文样本行号）

| 构造点 | 站点数 | 样本 1 | 样本 2 |
|---|---:|---|---|
| `LIT` | 305 | `test_smoke2_http_server.sa:2083` `@const SLA_STR_0 = utf8:"127.0.0.1\0"` | `test_smoke2_http_server.sa:2089` `@const SLA_STR_1 = utf8:"127.0.0.1\0"` |
| `SLICE_NEW_LIT` | 304 | `test_smoke2_http_server.sa:2086` `EXPAND SLICE_NEW tmp_490, &SLA_STR_0, tmp_491` | `test_smoke2_http_server.sa:2092` `EXPAND SLICE_NEW tmp_493, &SLA_STR_1, tmp_494` |
| `BUF_FROM_UTF8` | 38 | `test_unit_reg1_dns_codec_a.sa:9536` `EXPAND STRING_BUF_FROM_UTF8_UNCHECKED tmp_2705, tmp_2704` | `test_unit_reg1_dns_codec_a.sa:9567` `EXPAND STRING_BUF_FROM_UTF8_UNCHECKED tmp_2717, tmp_2716` |
| `SLICE_NEW_OTHER` | 3 | `net.sa:3323` `EXPAND SLICE_NEW tmp_859, tmp_856, tmp_858` | `net.sa:3438` `EXPAND SLICE_NEW tmp_889, tmp_886, tmp_888` |
| `BUF_AS_BYTES` | 4 | `bytes.sa:139` `EXPAND STRING_BUF_AS_BYTES tmp_26, s` | `bytes.sa:2050` `EXPAND STRING_BUF_AS_BYTES tmp_532, s` |
| `BUF_AS_STR` | 3 | `test_unit_reg1_dns_codec_a.sa:7207` `EXPAND STRING_BUF_AS_STR tmp_1990, s` | `test_unit_reg1_dns_codec_a.sa:7280` `EXPAND STRING_BUF_AS_STR tmp_2007, s` |
| `FORMAT_BEGIN` | 3 | `bigint.sa:3507` `EXPAND FORMAT_BEGIN tmp_926, 0` | `bigint.sa:3518` `EXPAND FORMAT_BEGIN tmp_930, 1` |
| **合计** | **660** | | |

典型链（`test_smoke1_process.sa:1706–1725`，两条 `SLICE_NEW_LIT` 链汇入一次传递）：

```
1706  @const SLA_STR_2 = utf8:"/bin/true\0"          <- LIT（独立构造点）
1707  tmp_489 = 9
1708  tmp_488 = stack_alloc Slice_SIZE
1709  EXPAND SLICE_NEW tmp_488, &SLA_STR_2, tmp_489  <- SLICE_NEW_LIT 链首
1710  !tmp_489                                       <- 释放：跳过、不计
1711  EXPAND STR_PTR tmp_487, tmp_488                <- STR_PTR 链接
1712  @const SLA_STR_3 = utf8:"/bin/true\0"          <- LIT（独立构造点）
1713  tmp_492 = 9
1714  tmp_491 = stack_alloc Slice_SIZE
1715  EXPAND SLICE_NEW tmp_491, &SLA_STR_3, tmp_492  <- SLICE_NEW_LIT 链首
1716  !tmp_492                                       <- 释放：跳过、不计
1717  EXPAND STR_LEN tmp_490, tmp_491                <- STR_LEN 链接
1725  tmp_497 = call @sla__s1_spawn1(tmp_487, tmp_490, tmp_496)  <- PASS_CALL
```

说明：`LIT` 与紧随其后的 `SLICE_NEW_LIT` 之间夹着 `tmp = 9` /
`tmp = stack_alloc Slice_SIZE` 等**非协议行**，按 D1 各自成链，不强行拼接；
`STR_PTR`/`STR_LEN` 均由 `SLICE_NEW` 结果驱动，是「其后紧跟的 len/索引/传递临时链」；
一次 `PASS_CALL` 同时吃掉两条链的结果，按 D2 只计一行。

### 2.3 上限估算（string）

- 可覆盖行 = 981 行 → **2.336 个百分点**。
- 估算方法（D6）：981 行均为 string 构造协议专用行，假设放行后每条都能由一条
  高层 string 写法替代，则该 981 行即上限。每链压成 1 行的节省行数 = 981 − 660
  = 321 行（0.765 pt），这是更保守的「净省行」读数。
- 未计入：`!x` 释放行、`STRING_BUF_FREE`（6 行）、夹在 LIT 与 SLICE_NEW 之间的
  字面量赋值/`stack_alloc`（它们是 `memory_addr` 池的一部分），不靠它们抬数。

## 3. Vec 形态普查

### 3.1 命中与形态分布（每种 2 个原文样本行号）

| 形态 | 站点数 | 样本 1 | 样本 2 |
|---|---:|---|---|
| `VEC_FIELD_LEN` | 416 | `test_unit_reg1_dns_codec_a.sa:7225` `tmp_1996 = load out+Vec_len as u64` | `test_unit_reg1_dns_codec_a.sa:7237` `store out+Vec_len, tmp_2002 as u64` |
| `VEC_FIELD_PTR` | 285 | `test_unit_reg1_dns_codec_a.sa:7232` `tmp_1999 = load out+Vec_ptr as ptr` | `test_unit_reg1_dns_codec_a.sa:7383` `tmp_2030 = load w+Vec_ptr as ptr` |
| `VEC_CLONE` | 142 | `test_unit_reg1_dns_codec_a.sa:11197` `EXPAND VEC_CLONE tmp_3224, tmp_3223, 1` | `test_unit_reg1_dns_codec_a.sa:11213` `EXPAND VEC_CLONE tmp_3230, tmp_3229, 1` |
| `VEC_FIELD_CAP` | 100 | `test_unit_reg1_dns_codec_a.sa:7226` `tmp_1997 = load out+Vec_cap as u64` | `test_unit_reg1_dns_codec_a.sa:7377` `tmp_2028 = load w+Vec_cap as u64` |
| `VEC_PUSH` | 100 | `test_unit_reg1_dns_codec_a.sa:7250` `EXPAND VEC_PUSH out, tmp_1995, 1` | `test_unit_reg1_dns_codec_a.sa:7401` `EXPAND VEC_PUSH w, tmp_2026, 1` |
| `VEC_INDEX_CHAIN` | 90 | `test_unit_reg1_dns_codec_a.sa:8788` `br tmp_2468 -> L_VEC_INDEX_OK_842, L_VEC_INDEX_OOB_843` | `test_unit_reg1_dns_codec_a.sa:8822` `br tmp_2479 -> L_VEC_INDEX_OK_847, L_VEC_INDEX_OOB_848` |
| `VEC_NEW` | 47 | `test_unit_reg1_dns_codec_a.sa:7202` `EXPAND VEC_NEW tmp_1988` | `test_unit_reg1_dns_codec_a.sa:7373` `EXPAND VEC_NEW tmp_2025` |
| `VEC_LEN_CALL` | 36 | `test_unit_reg1_dns_codec_a.sa:11234` `tmp_3239 = call @sa_vec_len(&tmp_3238)` | `test_unit_reg1_dns_codec_a.sa:11350` `tmp_3280 = call @sa_vec_len(&tmp_3279)` |
| `VEC_AS_SLICE` | 28 | `test_unit_reg1_dns_codec_a.sa:7274` `EXPAND VEC_AS_SLICE tmp_2005, v` | `test_unit_reg1_dns_codec_a.sa:8608` `EXPAND VEC_AS_SLICE tmp_2406, v` |
| **严格口径合计** | **1,244** | | |
| `GENERIC_INDEX_CHAIN`（不进上限） | 382 | `test_smoke2_http_server.sa:2034` `br tmp_474 -> L_INDEX_OK_31, L_INDEX_OOB_32` | `test_smoke2_http_server.sa:2066` `br tmp_484 -> L_INDEX_OK_36, L_INDEX_OOB_37` |

按文件（严格口径）：`test_unit_reg1_dns_codec_a.sa` 656、`bytes.sa` 346、
`bigint.sa` 242；`http_server` / `smoke1` / `net` 为 0。

### 3.2 接收者可判性（上轮否决的核心子问）

按操作点（每条 push/get/set/len/clone 算一个操作点）统计，命中行按 (文件,行号)
去重，故操作点数与命中行数不同（`Vec_len/ptr/cap` 的 801 行对应 801 个操作点，
`VEC_CLONE` 142 个操作点对应 142 行）：

| 操作 | 可判 | 不可判 | 说明 |
|---|---:|---:|---|
| `VEC_PUSH` | 93 | 7 | 多数 `out`/`w`/`m` 是同函数 `VEC_NEW` 的别名 |
| `VEC_FIELD_LEN` | 232 | 184 | `load/store recv+Vec_len` |
| `VEC_FIELD_PTR` | 160 | 125 | `load recv+Vec_ptr` |
| `VEC_FIELD_CAP` | 93 | 7 | `load recv+Vec_cap` |
| `VEC_LEN_CALL` | 36 | 0 | 接收者全为同函数 `VEC_CLONE` 的 dst |
| `VEC_AS_SLICE` | 6 | 22 | `name`/`enc`/`v` 多为参数 |
| `VEC_CLONE`（源） | 0 | 142 | 源多从结构体字段 `load ... as ptr` 取得 |
| **合计** | **620** | **487** | 1,107 个操作点 |

两种读法（主会话提票时任选其一，建议两种都摆出来）：

| 口径 | 可判 | 不可判 | 可判占比 |
|---|---:|---:|---:|
| 核心读写（push/get/set/len，965 点） | 620 | 345 | **64.25%** |
| 含 `VEC_CLONE` 源（1,107 点） | 620 | 487 | **56.01%** |

**可判例**（`test_unit_reg1_dns_codec_a.sa:7202` 起）：
`EXPAND VEC_NEW tmp_1988` → `out = tmp_1988`（同函数别名赋值）→
`:7250  EXPAND VEC_PUSH out, tmp_1995, 1`。接收者 `out` 的构造声明在同一函数内
可见，词法即可判定为 Vec。

**不可判例**（`test_unit_reg1_dns_codec_a.sa:11193` / `:11296`）：
`tmp_3220 = load msg+24 as ptr` → `:11296  EXPAND VEC_PUSH tmp_3220, tmp_3222, 8`。
`tmp_3220` 同函数内没有 `VEC_NEW`/`VEC_CLONE` 构造，SA 文本里只是 `ptr`；要确认
它是 Vec 必须知道 `msg+24` 字段的类型契约，即**跨函数类型追踪**。这正是上轮
否决「需要接收者类型追踪」的实证样本。

### 3.3 上限估算（Vec）

- 严格口径可覆盖行 = 1,244 行 → **2.962 个百分点**。
- 宽口径（含泛化 `L_INDEX_OK` 块 382 行）= 1,626 行 → **3.872 个百分点**，
  仅作对照，不建议直接计入：这些块是「边界检查 + ptr_add + load」的通用
  下标 lowering，接收者可能是 slice 而非 Vec，其可判性未逐条追踪。
- 估算方法（D6）：1,244 行均为 Vec 协议专用行，假设放行且全部转化则每行可被
  一条高层 Vec 写法替代；`VEC_FREE`（278 行）与 `!x` 释放行被排除，未计入。

## 4. 与既有池的边界（不抬数）

| 项 | 行数 | 处置 |
|---|---:|---|
| `string` 命中（严格） | 981 | 本段上限，2.336 pt |
| `Vec` 命中（严格） | 1,244 | 本段上限，2.962 pt |
| 两项合计 | 2,225 | **5.298 pt**；交集为 0，可直接相加 |
| 宽口径合计（含泛化 index） | 2,607 | 6.207 pt，仅对照 |
| `Vec_len/ptr/cap` 与 `memory_addr` 池重叠 | 801 | 第 19 段 4,979 池已计；主会话汇总时**只取一次** |
| `!x` 释放行（自有区） | 12,975 | last-use 释放池，本段不碰、不计 |
| `VEC_FREE` / `STRING_BUF_FREE` | 278 / 6 | 释放行，本段排除 |
| 通用 `EXPAND` 池 | 1,526 | 第 16 段口径，本段不叠加；string/Vec 专用 EXPAND 已含在各自命中里，不重复计 |
| `memory_addr` 池 | 4,979 | 第 19 段口径，本段不叠加；只有上述 801 行重叠需去重 |

## 5. 落盘与提交

- 本段新增 / 改动：`experiments/sa2/survey_str_vec.py`（普查脚本）、
  `experiments/sa2/RESULT-SA2-SEG22.md`（本文件）、`experiments/sa2/SA2-DESIGN.md`
  （只新增 §60 记录普查口径）。本地提交到分支 `sa2`，**不 push**。
- 未碰：`src/sa2/expand.zig`、DESIGN 既有语法面、任何 `accept_*.sh` / examples、
  `experiments/asm_exp/RESULT_ALL_DEMOS.md` 的既有改动、
  `experiments/sa2/bloat_survey.py`。未实现任何新糖、未改覆盖率梯子
  （仍为 13,406 / 41,998 = 31.92%）。
- 脚本只读、不写盘；python 复跑产生的 `__pycache__` 已清除、不入仓。
