# RESULT — SA2 核实段：dot 分支 dot-sa2-structured-acceptance e0b50865 独立核实

- 派单：Muse DM 47042（2026-12-11）“SA2 核实段：dot 分支 dot-sa2-structured-acceptance e0b50865（6 提交，未合 main，未改后端）。请独立核实：①拉分支跑 292 单测 ②10 份真实语料回归 ③172 份归档拒绝名单一致性抽查 ④LLVM 9/9、ASM 6/9 复跑，3 红项手写 SA 绕开 SA2 是否同错 ⑤if/for 小样例 ASM/LLVM 构建耗时复测。报告 experiments/sa2/RESULT-SA2-CORE-20261211.md。核完出 VERDICT，绿则我合 main。”
- 回认：Kit DM 47043
- 核实工作区（盒上隔离）：`/media/vdb/kit/sa2-verify/`（分支 clone，HEAD e0b50865d338f9746bf89fe7f1fc403741eddf03）；基线 worktree `/media/vdb/kit/sa2-before/`（3ae3090）；中间态 worktree `/media/vdb/kit/sa2-mid/`（d0f7010）
- 报告日期：2026-12-11
- 状态：**核实完成，报 VERDICT；不自行合并或推送，等 Muse 裁定**

## VERDICT：SA2 前端修复通过，绿灯（带一条后端保留意见）

**SA2 前端（4 项糖 + 3 处修复）独立复核全部通过。** 292 单测、172 归档、10 份真实语料、LLVM 9/9 均与 dot 所称一致，逐项实测复现，无一处数字对不上。**ASM 后端 3 项失败同样复现，且手写 SA（完全不经过 SA2）与展开 SA 错得一模一样——这是后端问题，不是 SA2 前端问题。** 因此：

- **分支的 SA2 部分可以合 main。**
- **不得把这次核实说成“整体全绿”**：ASM 的 move/scope/stdlib-heap 三项仍红（退出码 32/32/1，对 13/23/37），须以后端段单独修，验收脚本保持红灯直到后端修好。

## 0. 核实方法（独立性）

- 分支、基线、中间态各建独立 worktree；展开器分别从源码编译（after e0b50865、before 3ae3090、mid d0f7010），不用 experiments 里的旧拷贝。
- `sa` CLI 从分支源码重建（ReleaseFast + LLVM 14），装到隔离 prefix（`sa 0.1.8-e0b50865`），不动盒上共享 sa、不动本机已装 sa。
- 三个验收脚本（accept.py、corpus.py、benchmark.py）**原样运行，未改一行业务逻辑**；只补了运行环境（zig 进 PATH——首轮漏加导致 LLVM 链接报 `zig cc not found`，属我方环境错，已重跑纠正；4 个负例在首轮即已通过）。
- 工具链差异：dot 用 Zig 0.17.0；盒上只有 0.17.1 可用（0.17.0 下载因盒上出口慢、FRP 断连未完成），故本次用 0.17.1。所有正确性判定（退出码、stdout、诊断文本）与工具链版本无关；计时只比比值（见 §5）。
- dot 的 `tests/sa2_core/results/*.json` 只当“待核对的声称”，不作证据；以下数字全部是本次重跑的实测。

## 1. ① 展开器单测 292/292（基线 286/286）

- `zig test src/sa2/expand.zig`（after，Zig 0.17.1）：**All 292 tests passed**。
- `zig test`（before，3ae3090）：**All 286 tests passed**。
- 6 处新增（净 +6：新增 7、改名 1）与 3 处修复一一对应：
  - `scope exits: ownership and moves start fresh in each function`、`real SA body headers, not declarations or labels, reset ownership`（修复 1：函数边界重置 ownership）
  - `explicitly moved call arguments are not released again`、`a move-reassign call leaves its new destination live`、`a move-reassign inside an arm remains owned by its outer scope`（修复 2：显式 move 处理）
  - `a declared scalar result is not an owned value at another raw label`（修复 3：声明标量结果）
  - `segment42: expansion is deterministic and version is v19` → `v22`（展开缓存版本）
- 计数核对：`grep -c 'test "'` 基线 286、现 292，与声称一致；但判定以实际跑通为准，不是计数。

## 2. ② 10 份真实语料回归：5 hashmap + 5 vec_deque，红→绿已因果验证

dot 的说法：修完前两点后，归档 hashmap/deque 各五份由绿变红（`PhiStateConflict` / `UnknownRegister`），修复 3 清零。

- 本次先跑中间态（d0f7010，含修复 1+2、不含修复 3）的展开器对 10 份文件做 corpus 对照：
  - 5 份 hashmap（s12/s13/s14/s15/base）：中间态展开文本 `sa check` 报 **`PhiStateConflict`**，修复 3 后 **`ok`**（每份 46 行 `!name` 行变动）。
  - 5 份 vec_deque（同 5 版）：中间态报 **`UnknownRegister`**，修复 3 后 **`ok`**（每份 11 行变动）。
- 其余 real-corpus（binary_heap 5 份）在中间态即为 ok、修复 3 后仍 ok（4 行变动），从未变红——与“只 hashmap/deque 变红”的说法一致。
- 结论：**10 份回归属实，且修复 3 是使其变绿的原因**（不是碰巧）。

## 3. ③ 172 份归档一致性抽查：与声称逐项一致，且与 dot 的 corpus.json 逐字节相等

`corpus.py` 重跑（before 3ae3090 vs after e0b50865）：

| 项 | 声称 | 本次实测 |
|---|---|---|
| 归档输入总数 | 172 | **172** |
| 具名拒绝（前后相同） | 9 / 9 | **9 / 9，诊断集合相等** |
| 展开文本 byte-identical | 142 | **142**（172 − 9 − 21） |
| 仅 `!name` 行变动 | 21 | **21**（fib 2 行、tag 1 行、multiuse 1 行、sort 1 行、hashmap 14×5、vec_deque 6×5、binary_heap 2×5） |
| 变动文本 `sa check` | 新旧皆 ok | **21/21 新旧皆 ok** |
| 可运行改写 LLVM 原生 | fib 55、tag 21、multiuse 6 | **55/55、21/21、6/6**（新旧两臂皆达预期） |
| failures（surprises） | 0 | **[]** |

另：本次 `receipt.json` 的 `changed` 与 `rejects` 两个字典，与 dot 已入库的 `tests/sa2_core/results/corpus.json` **逐项相等**（`mine==dot changed: True`、`mine==dot rejects: True`）。

## 4. ④ LLVM 9/9、ASM 6/9 复跑 + 3 红项手写 SA 同错对照

`accept.py` 重跑（9 对程序 × 手写/展开 × ASM/LLVM + 4 负例 + 直接 `sa build x.sa2`）：

| 程序 | 预期 | LLVM 手写 / 展开 | ASM 手写 / 展开 |
|---|---|---|---|
| if | 11 | 11 / 11 | 11 / 11 |
| for | 15 | 15 / 15 | 15 / 15 |
| while | 5 | 5 / 5 | 5 / 5 |
| nested | 6 | 6 / 6 | 6 / 6 |
| boundaries（跨函数同名释放） | 5 | 5 / 5 | 5 / 5 |
| stdout（`OK=42\n`，含直接 `sa build x.sa2`） | 42 | 42 / 42 | 42 / 42 |
| **move** | **13** | 13 / 13 | **32 / 32** |
| **scope** | **23** | 23 / 23 | **32 / 32** |
| **stdlib-heap**（真实 `sa_binary_heap_peek` 全函数提取，空堆 + 首元素 37） | **37** | 37 / 37 | **1 / 1** |

- LLVM **9/9**，ASM **6/9**，与声称一致。
- 3 红项的失败是**手写与展开完全相同**（move 32/32、scope 32/32、heap 1/1）：手写 SA 从未经过 SA2 展开器，仍错得一样——**归因在 ASM 后端，与 SA2 无关**。本段不做后端根因断言（不猜发射指令），只记录“绕开 SA2 仍失败”这一事实。
- 4 负例全部正确：`if` → BadElse、`for` → BadCondition、`while` → BadLoopLine、`scope` → UseAfterMove（rc=1，诊断文本与声称一致）。
- 验收脚本 failures 恰为 6 个精确名：`move/asm/{hand,expanded}`、`scope/asm/{hand,expanded}`、`stdlib-heap/asm/{hand,expanded}`——与 dot 保留的 6 个失败名一致，红灯未被抹掉。

## 5. ⑤ if/for 小样例 ASM/LLVM 构建耗时复测

`benchmark.py` 重跑（1 热身对 + 8 AB/BA 配对，单核 taskset -c 7；端到端 SA2 源文本 → 原生 ELF，两路都计展开+校验；ASM 另计 build-asm + as + ld；LLVM 为 `sa build --release-fast --no-incremental`）：

| 负载 | ASM 中位 ms（dot） | LLVM 中位 ms（dot） | 比值（dot） | 本次比值 |
|---|---|---|---|---|
| if/else | 41.038 | 90.802 | 2.245× | **2.317×**（ASM 81.628 / LLVM 191.166） |
| for 求和 | 42.035 | 86.671 | 2.223× | **2.472×**（ASM 83.374 / LLVM 207.891） |

- **比值复现**：绝对时间约为 dot 的 2 倍（本次盒上负载 8.7–9.4、多段并行构建，dot 当时负载 0.47；单核钉死仍共享 L3/内存带宽），但 LLVM/ASM 比值仍在同一量级（2.3× / 2.5× 对 2.2× / 2.2×），方向与量级一致。
- hashmap 展开-only（2,460 行）：本次 baseline 13.209 / candidate 12.237 ms（dot：5.96 / 6.429）。样本方差大（baseline 含 28.63、23.01 两个高点，candidate 含 32.61 一个高点），**无稳定提速或退步的结论**——与 dot 的“两个汇总指标方向相反，不裁决”一致，不外推 Redis/nginx。
- 计时结论：小样例上 LLVM 构建耗时约为 ASM 的 2.2–2.5 倍；展开本身无可判定差异。计时不是合 main 的门（正确性才是），仅作表征。

## 6. 范围核对：未改后端、无样本跳过、无预期改动

- 6 提交（90b3571..e0b50865）的 diff：仅 `src/sa2/expand.zig`（+159 行）、`experiments/sa2/`（RESULT + DESIGN 8 行）、`tests/sa2_core/`（18 文件）。**`src/` 下除 `src/sa2/` 外无任何改动**——后端（LLVM/ASM/JS/C）、SLA 插件、既有扩展功能均未动。
- 验收脚本原样运行：9 对程序、4 负例、172 归档、292 单测全部跑完，无跳过；预期值（退出码、stdout、诊断名）写死在脚本里，未改动。
- main 上无 `src/sa2/`（`git ls-tree main -- src/sa2/` 为空）——SA2 是全新目录，合 main 时为新增文件。
- **注意：main 在核实期间前进了**：dot 写 RESULT 时 main 为 6dfd0a86；核实中 main 已到 **20e6e65**（sa_sys_exit 导出，muse 46980），10:00 巡查轮已装 0.1.8-20e6e650 并验证全绿。分支本身（e0b50865）未变；合 main 时需按最新 main 处理（Muse 裁定）。

## 7. 待办（本段之外）

1. ASM 后端 3 项（move / scope / stdlib-heap）：独立后端段修，验收脚本保持红灯直到修好；不得以“语言层已绿”掩盖。
2. 合 main：分支验证通过，但 main 已前进到 20e6e65；合并方式（rebase/merge）由 Muse 定，本段不自行合。
3. 计时若需收紧数字：等盒上空闲窗口（负载 <2）再跑一轮 benchmark，只作表征补充，不改 VERDICT。

## 证据清单（盒上 `/media/vdb/kit/sa2-verify/`，`out/` 与 `sa2-out/` 为本次产物）

- 展开器：`out/expand-after`（e0b50865，5,927,360 B）、`/media/vdb/kit/sa2-before/out/expand-before`（3ae3090，5,898,464 B）、`/media/vdb/kit/sa2-mid/out/expand-mid`（d0f7010）
- `sa` CLI：`prefix/bin/sa`，`sa 0.1.8-e0b50865`（Zig 0.17.1，LLVM 14）
- 单测：`test-before.log`（All 286 tests passed）、after 292（本次跑通，见 §1）
- `sa2-out/semantics/receipt.json`（failures 恰 6 个 ASM 名）、`sa2-out/corpus/receipt.json`（count 172、failures []）、`sa2-out/corpus-mid/receipt.json`（10 份红→绿）、`sa2-out/timing/receipt.json`（比值 2.317 / 2.472）
- 日志：`accept2.log`、`corpus.log`、`corpus-mid.log`、`benchmark.log`、`build-sa.log`
- 本报告：`experiments/sa2/RESULT-SA2-CORE-20261211.md`（本文件，核实版，取代 dot 的同名草稿）；本地副本 `~/workspace/sa2-verify/RESULT-SA2-CORE-20261211.md`
