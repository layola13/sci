# ASM 优先段 3/3：asm 路吃下 SLA 编译器完整输出（分支 `asm-host`，基点 `08297af3`）

纪律：只测 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM、未做 asm/LLVM 对拍**。
撞墙两轮同签名即停并登记卡点；本段在这一规则下收口。

## 1. 逐构造定层：BadConst/BadOp 普查结果

按任务要求「从小到大喂」，先取真实 SLA 生成物。生成器 `/media/vdb/sa_all/sla/target/debug/sla build <file>.sla --out <out>.sa`，
现存生成语料 `/media/vdb/vtest/proj/{sla_val,sla_t10k,sla_t50k,sla_t100k}/` 与
`/media/vdb/sapy-humanise-land/corpus/**/*.sa`。抽样最小生成物 `sla_val/main.sa`（38,054 B）确认含三类形态：
`@const SLA_FNPTR_VT_* = vtable { call = @... }`（vtable @const）、`[MACRO] ... [END_MACRO]`（宏定义）、
`!tmp_0` / `!x`（释放标记）。

| 批次 | 文件数 | 样本 | `BadConst` | `BadOp` | 其它 emit 错误 |
| --- | ---: | --- | ---: | ---: | ---: |
| sapy-humanise-land 生成 `.sa`（<200 KB） | 581 | 全部 | 0 | 0 | 0 |
| 现存 SLA 工程生成 `.sa` | 4 | sla_val / t10k / t50k / t100k | 0 | 0 | 0 |

**结论：当前 emit_x86 已能吃下 SLA 编译器生成的全部语法形态，无 `BadConst` / `BadOp` 缺口，
故本项逐构造修复名单为空（不是漏测，是实测 0 命中）。**
既有修复清单见 `experiments/asm_exp/GAPS_T4.md`（含 `const_int/const_bytes` 的 `BadConst` 与
`assign/borrow/...` 的 `BadOp`）与 `GAPS_T5.md`（2254 文件全扫 GAP 0），本段未重复计入。

## 2. 逐构造修复名单与提交号

实测中定位到一个**非 BadConst/BadOp 的发射器缺构造**（运行时语义层）：

| # | 构造 / 根因 | 证据 | 修复 | 提交 | 验收 |
| --- | --- | --- | --- | --- | --- |
| 1 | SLA 生成的 `EXPAND <macro>`，其 `[MACRO]` 定义在 `@import` 的 sa_std 文件里；独立发射器只展开同文件宏，静默丢弃 `VEC_NEW`/`VEC_PUSH`/`VEC_FREE`，导致向量指针槽未初始化 → SIGSEGV | `sla_val/main.sa` 原文 `EXPAND VEC_NEW tmp_158`；旧发射器产出 `.s` 中 `sla__vec_0_2_L_VEC_INDEX_OK_11` 解引用垃圾指针 `(%r10)`，`run_rc=-11`；`gdb` 回溯落在 `VEC_INDEX_OK_11` | `asm_emit_cli.zig` 新增 `collectImportedMacros()`：递归读 `@import` 图，把 `[MACRO]...[END_MACRO]` 前置到源码再发射；本地定义仍优先（`collectMacros` 后者覆盖） | `4022d7d8` | `verify_sla_imports.py` 对 `sla_val/main.sa`：`emit/as/ld` 全通，SIGSEGV 消失，`run_rc=181`；40 个 rosetta/sa_std 回归只 2 文件产出变化（补回先前被丢弃的 `sa_btree_map_*` 操作），两者均 `as`/`ld` 通过 |

## 3. 大规模：t100k main.sa（asm 路）

输入：`/media/vdb/vtest/proj/sla_t100k/main.sa`，44,021,826 B（~42 MiB），104,054 行，10 模块 × 800 函数。
链接形态：`entry_stub.o + sa_std_runtime.o + 程序 .o + libsa_std_asm.a + -lc + libgcc`（T5 项 3 既有形态）。

| 阶段 | 结果 | 墙钟 |
| --- | --- | ---: |
| `asm_emit`（含 import 宏收集） | rc=0，输出 74,361,324 B `.s` | 3,228.6 ms |
| `as --64` | rc=0 | 5,650.9 ms |
| `ld -static` | rc=0（仅 `.note.GNU-stack` 既有非致命告警） | 173.1 ms |
| **编译合计** | **PASS** | **9,052.6 ms（9.05 s）** |

与段 1/3 的 16 MB 上限修复前基线（6.93 s，独立发射器 2,120 ms + as 4,653 ms + ld 158 ms）同量级；
本段多了 import 宏前置（3.2 s vs 2.1 s emit），as 受机器负载波动影响，均不构成新缺口。

## 4. 撞墙与卡点登记（撞墙两轮同签名即停）

### 卡点 A（已由 #1 解除）：SIGSEGV

- 签名：`emit/as/ld` 全通，`run_rc=-11`，stdout 空；两轮同签名。
- 根因：见 §2 #1（import 宏未展开）。已修，复测 `run_rc=181`，不再 SIGSEGV。

### 卡点 B（未解，本段收口）：输出与预期不符

- 签名：`emit/as/ld` 全通，`run_rc=181`，`stdout=b''`；**sla_val（预期 240）与 t100k（预期 238）两轮同签名**，按规则停手登记。
- 预期来源：`/media/vdb/vtest/proj/{sla_val,sla_t100k}/meta.json` 的 `expected_exit`；
  `v_val/app_v`（V 编译器同语料程序生成物）实测 `rc=240`，确认 240 是可达预期。
- 实测：
  - `sla_val/main.sa`：`run_rc=181`（预期 240）。
  - `sla_t100k/main.sa`：`run_rc=181`（预期 238）。
- 分层证据（确认是**发射器语义缺陷**，非输入形态问题、非宿主符号缺口）：
  - SLA 源 `mod_000.sla::rec_0_1(12345)` 手算应为 `111583`；asm 路单函数实测返回 `620701`
    （`gdb` 在 `sla__rec_0_1` 返回点读 `%rax`），低 8 位碰巧同为 `157`，故单看退出码会误判为正确。
  - 最小复现：`stack_alloc` 指针槽的 `store r+0, <ptr> as ptr` 被发射为**写 `r` 自身槽**
    （`objdump`：`mov %rax,-0x48(%rbp)`，随后该槽又被 `add` 结果覆盖），未按指针间接写；
    标量版等价算式 `t5_macro_suite` 风格逐语句发射结果正确，问题锁定在 SLA 生成的
    `alloc 32 + stack_alloc 8 + load/store <slot>+N as ptr` 结构。
  - 与宿主符号无关：`ld` 无 undefined，`sa_vec_new/push/len` 均在 `libsa_std_asm.a`。
- 影响：small→large 两轮都停在「编译通过但输出不对」。修复需改发射器的指针槽/间接寻址语义，
  超出本段「补单构造」授权口径，按撞墙规则停手登记，不换形态自磨。

### 卡点 C（本段未触发）：宿主符号缺口

`ld` 在两套语料上均无 undefined reference；上一段补齐的 27 枚 HOST 符号足够覆盖 SLA 生成物调用面。
`RESULT-ASM-SYMBOLS.md` §4 中未补的 2,113 枚不在本段语料出现。

## 5. 纪律声明

- 全程只测 asm 路；未跑 LLVM，未做 asm/LLVM 对拍。
- 提交 `4022d7d8` 仅为 import 宏收集；工作树该提交仅含 `asm_emit_cli.zig` 与新增
  `experiments/asm_exp/verify_sla_imports.py`，未改 `src/emit_x86/mod.zig` 发射逻辑、
  未改 `.sa` 语料语义。本地提交，未 push（推送由维护者办理）。
- 上一段残留 `experiments/asm_exp/RESULT_ALL_DEMOS.md` 与 `experiments/sa2/bloat_survey.py`
  属他人/主会话，全程未碰、未纳入提交。
- 撞墙两轮同签名即停：卡点 A 两轮（SIGSEGV）已修；卡点 B 两轮（`run_rc=181` 对不上预期）登记收口。
