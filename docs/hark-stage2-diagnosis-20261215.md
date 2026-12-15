# Hark 诊断简报：阶段二严格覆盖为何慢、剩余漏洞如何收（2026-12-15）

> 读者：Hark（主会话验收前）。基线 `main@ac1f9f29`、
> `dot-sci-read-trajectory@d6d895b2`，候选合并 `7fa5d6c1`。
> SAB 已封存：本文不测、不修、不报告 SAB。
> 冻结头 PASS ≠ 阶段二完成；dot 自估五阶段约 40% 是进度自估，不是漏洞关闭率。

## 0. 一句话结论（待 Hark 裁决）

阶段二慢的主因按证据排序：**分母不清 > 切分过细 > 验证方式过重 > 架构本身**。
dot 的 179 个提交几乎全部落在“证明一条已签边的来源/顺序/类型”上，
而“分母”（第二阶段所有入口 × 所有义务的完整清单）至今没有冻结表；
因此每修一条边就新增一条相邻未证边，进度无法收敛。

## 1. 合并事实（候选分支，可复现）

| 项 | 值 |
|---|---|
| 候选分支 | `stage2-hark-candidate-20261215`，从 `main@ac1f9f29` 建 |
| 合并提交 | `7fa5d6c1` `merge dot-sci-read-trajectory into stage2 Hark candidate` |
| 双亲 | `ac1f9f29`（main） + `d6d895b229d4ba8013fd0941f60c332f959790ab`（dot） |
| merge-base | `5af05ba3eb254352f18abd06bf0e43f4d8a876bd` |
| 冲突 | 无（`git merge-tree` 预检 rc=0；实际 ort 合并无冲突标记） |
| ahead/behind | dot 领先基线 179 提交、落后 16 提交（main 侧） |
| 文件重叠 | 基线后 main 改 24 文件、dot 改 47 文件，重叠集为空 → 无冲突可解释 |
| diff stat（merge vs main-ac1f9f29） | 47 files, +21412 / -620（即 dot 侧全量） |
| diff stat（merge vs dot-d6d895b2） | 24 files, +1240 / -229（即 main 侧全量） |
| 推送 | 未推 main、未推候选、未改 dot、未 force push |

> 注：`git merge origin/dot-sci-read-trajectory` 在本 worktree 首次调用时
> 返回 “Already up to date”，因为并行会话已在同一候选分支落下 `7fa5d6c1`；
> 双亲与 reflog `Merge made by the 'ort' strategy` 已核验，未重复合并。

## 2. 本次定向测试（只跑定向，未跑全量；命令与 rc 如实记录）

环境：Linux x86-64，Zig 0.17.1（`/opt/zig/zig`），LLVM 18 头/lib 在场但默认
配置指向 LLVM 14 不存在 → 统一用 `-Dllvm=false`（check-only 路径）。

| # | 命令（在候选 worktree 根执行） | rc | 结果 / 失败名字集 |
|---|---|---|---|
| 1 | `zig test src/verifier/ownership_ledger.zig --test-filter "text ledger"` | 0 | 18/18 OK |
| 2 | `zig test -Odebug -lc --dep sio -Mroot=src/verifier.zig -Msio=src/sa_io.zig --test-filter "text dispatch"` | 0 | 91/91 OK |
| 3 | 同上 `--test-filter "text ledger"` | 0 | 20/20 OK（含账本 18 + effects 1 + 装载项 1） |
| 4 | 同上无过滤（verifier 根全量） | 0 | 564/564 OK |
| 5 | `zig build -Dllvm=false lib-root-smoke --summary all` | 0 | 4/4 steps；缓存命中时未重跑用例（已注：不计新证据） |
| 6 | `zig build -Dllvm=false sa-cli-compile` | 0 | 产出(candidate) `zig-out/bin/sa` |
| 7 | `python3 tools/check_strict_text.py --check-only --sa ./zig-out/bin/sa --work-dir /tmp/opencode/hark-work` | 0 | 4/4 groups OK；compatible 严格拒证 `result_binding@4` |
| 8 | 同上加 `--stage2` | 0 | 38/38 groups、17 对 jobs；`unrelated-literal` 拒 `result_binding@1`；其余 signed 组严格冷/暖一致 |
| ✗ | `zig build -Dllvm=false test`（全量，**误跑后即停**，不计入结论） | 1 | 53/71 steps；521/554→373/403 两轮不一致；含网络/PTY/JS/C 矩阵与 `sa_std_fs_open_create_excl` 等无关失败。**此行只证明“全量在 `-Dllvm=false` 下不可作门禁”，不证明任何 verifier 结论。** |
| ✗ | `zig test src/verifier/text_schedule.zig ...` 直接以子文件为根 | 1 | `import of file outside module path`（模块根须为 `src/verifier.zig` + `-Msio`）；已用 #2 正确入口替代 |
| ✗ | 第一次 `--stage2` 用未创建的 `--work-dir` | 1 | `FileNotFoundError`（harness 要求目录已存在）；`mkdir` 后重跑 #8 通过。属 harness 前置，非编译器失败 |

失败名字集（定向范围内）：**空**。超过定向范围的全量失败集见 ✗ 行，
按要求不跑全量套件、不以此判阶段二。

未跑（未验清单）：LLVM 开的 build-obj/exe/lib/incremental 矩阵、
`--normal-exit`、ReleaseSafe 定向、Windows/跨平台、运行时执行、平台 CI。
原因：本机 LLVM 14 缺失、`-Dllvm=false` 下原生发射路径不可达；如实标注未验，
不抄 dot 历史 PASS 充当本次证据（历史口径见 §5）。

## 3. Hark 四问回答（证据→推论，标注强度）

### Q1 第二阶段为什么慢：架构、切分、验证方式还是分母不清？

**主因：分母不清（强证据）。** `docs/strict-text-stage2-result.zh-CN.md`
（dot 侧 468 行）§3 自认七个验收族“均没有整族严格实证”；§5–§10.16 每节新增
一条边证明就单列一节、附“未覆盖/仍须单列”。分母从未冻结为
`入口 × 义务 × 路径形态` 的有限表，故无法回答“还剩多少”。

**次因：切分过细（强证据）。** dot 179 提交中大量为
`bind X to Y at commit/slot/index` 类单点收紧（例 `d6d895b2` 只加
独立值判定 +48 行）。这种切分可审计，但单点提交 + 每点全矩阵脚本复跑
（§9.1 的 128 次调用量级）使边际成本极高。

**次因：验证方式过重（中证据）。** 证据口径为“字节相等 + 冷暖 + jobs 配对”；
字节相等证明“未改默认行为”，却反复用来陪跑每条新签边，属可并行、可抽样，
现行全量陪跑放大墙钟。

**架构本身（弱证据，不否认难度）。** `text_effects.zig` 10550 行、
`text_schedule.zig` 3359 行的单文件证据链确实深；但慢的直接症状是分母扩张，
不是单点不可证。有界子域（直线、双出口、单回边、相邻 `?`、单/双纯值调用）
均已逐一签下，说明架构可证、只是边界未封。

### Q2 剩余漏洞应如何分家族、并行和排序？

按“同根值二次取用”后果分四族（任务书原列七项 + 重点漏洞并入）：

| 族 | 成员 | 排序理由 |
|---|---|---|
| F1 可失败借用全程处置 | 被调用方保留/转交/释放借用；`return!` 拒绝端；失败路径借用对应 | 静默接受风险最高（假借用→悬垂/双释），排第 1 |
| F2 两类首次发射凭据 | 非增量 obj/static + exe 两族 `take()`→发射同一只读视图核对 | 无此凭据则“已签”在发射端不可消费，排第 2；与 F1 可并行（不同文件面） |
| F3 二次取用家族 | 聚合/常量/集合/适配器/match/async/宏 的同值双取 | 崩溃或静默错值；按出现频度排序，宏与 match 先行（编译期可造反例） |
| F4 复杂调用与清理对应 | 复杂调用、运行时清理、失败/正常路径借用对应、容器深清理 | 依赖 F1 的处置行定义，排第 3 |

严格覆盖分母清单（建议 Hark 冻结后再开工）：对每入口
(check / build-obj / build-exe / build-lib static / incremental-obj / incremental-exe /
分片-exe) × 每义务 (acquire/move/view-end/release/handoff/field-store/field-load/
plain-call/?-early/?-success/return) 标 `已证(提交) | 明确拒证(诊断+位置) | 未证` 三态。
无此表，任何百分比都不可引用。

### Q3 继续 dot、拿回成员、CB 做机械段、混合分工，哪种最快？

**混合分工最快（推论，强度中）**：

- dot 继续 F1+F4 的证据链主线（上下文最全、单点纪律适合深链）；
- 成员并行 F2（发射视图绑定，文件面独立、接口明确）与 F3 的
  宏/match/常量子族（可独立造反例、可独立提交）；
- CB 做机械段：分母表维护、矩阵脚本增删组、冷暖/jobs 配对脚本化——
  这类工作不需要证据链上下文，适合整段外包且可立即验收。

单靠继续 dot 最慢（串行单点）；全量拿回最慢（重建 179 提交上下文）；
纯 CB 做主线风险最高（深链断裂、重复证明）。混合的关键是 F2 接口先冻：
只读视图字段（单元/声明/边/注解序/根令牌/持有代/角色）先定，F1 行定义与之对齐。

### Q4 候选版能否合入 main，合入前最小门禁是什么？

**结论：可合，但不得宣称阶段二完成；合入 = 代码入主线，不 = 验收通过。**

最小门禁（合入前，均为本次或可补跑的廉价项）：

1. 本简报 §2 的 #1–#4、#7–#8 定向集在合入机复跑 rc=0（Debug）；ReleaseSafe 抽跑 text dispatch/ledger 两组。〔未跑 ReleaseSafe，标未验〕
2. 默认模式差分：同输入默认 check/obj 与 dot 前版字节一致（脚本 baseline 模式）；严格不得静默降级——缺证报 `MissingStrictTextPermit` 且输出目录不变。〔本次为 check-only 同版冷暖，无 baseline 差分，合入前补〕
3. 三类反例探针（§4）至少各一例在仓 harness 中可复现且结论如预期。
4. 分母表首版冻结（§3 Q2 表落盘 docs），F1–F4 标三态；未冻表不合“阶段二完成”表述。
5. LLVM 开矩阵在备齐 LLVM 14 的机器补跑（build-obj/exe/lib/incremental + `--stage2`）；未补前简报口径为“check-only 已验”。

不满足 1–3 不得合；满足 1–3 可合入并明确标注“阶段二进行中、F1/F2 未闭”。

## 4. 送 Hark 前自检（差分 / 三类反例 / 语料纪律 / harness / 证伪探针）

### 4.1 差分对照（已做 / 未做）

- ✅ 本次：同版冷/暖、jobs=1/2 配对（脚本内建，#7–#8）；合并双亲与 stat 已核（§1）。
- ⏳ 未做：与直接前版 ` 58c3524a`/`40af3d4c` 的 baseline 字节差分（需双编译器）。
  dot 历史 §10.4/§10.5 已为 ` plain-call` 组做过此差分，本简报引用但标为历史证据、
  非本次复跑。合入前按 Q4-2 补。

### 4.2 三类反例（探针设计；期望独立于当前行为）

期望来源纪律：以下期望由任务书语义（所有值至多处置一次、严格缺证必拒、
默认合法不变）推出，**不抄当前编译器输出**；实现与期望不一致即判探针命中问题。

| 类 | 探针（仓内可跑：`tools/check_strict_text.py` 扩组 或 Zig 单测） | 期望 | 当前状态 |
|---|---|---|---|
| 静默接受 | 同一所有值经 match 两臂各释放一次；经数据结构常量取用两次后各返回一份 | 严格拒证（`MissingStrictTextPermit`），默认合法 | 未跑 → **未验**（F3） |
| 静默接受 | 可失败借用叶在失败路径保留借用、成功路径释放 | 严格拒证，直到 F1 行定义落盘 | 未跑 → **未验**（F1） |
| 错译/错值 | 同型多参纯值调用交换两实参，叶选第一参，调用方返回结果 | 返回错位实参对应的值（语义值，非字节值） | dot §10.4 历史已验换序取 `price`；本次 #8 含 plain-call 组冷/暖一致（弱证据） |
| 错译/错值 | 同一标量经一层副本再传参（副本源 vs 原参混淆） | 拒证或精确指向原形参序号 | dot §10.5/§10.9 历史覆盖单层；多层为 F3 未验 |
| 误拒 | 合法直线 + 单回边 + 相邻 `?` 已签子域正控 | 严格通过、默认通过，冷暖一致 | ✅ 本次 #8 的 direct/move/mixed/loop/question 组（check-only） |

### 4.3 语料期望与 harness

- 语料期望不得抄当前行为：§4.2 期望全部先于运行写定；凡以字节相等为唯一判据处
  一律标“仅证未改默认行为”，不升格为语义证明。
- 仓内可复现 harness：`tools/check_strict_text.py`（已在仓，随合并入候选）、
  `zig test ... -Mroot=src/verifier.zig -Msio=src/sa_io.zig`（本次实际命令见 §2）。
  直接以 `src/verifier/text_schedule.zig` 为根的跑法不可复现（模块路径错误），
  已记录为反面教材，不写入门禁。

### 4.4 每声称配证伪探针或标未验（清单）

| 声称 | 证伪探针 | 状态 |
|---|---|---|
| 无冲突合并 | `git merge-tree` + 重叠集为空 | ✅ 已验（§1） |
| 账本 18 例不可条件释放 | 删一边/错根/错代必拒（单测内含） | ✅ 本次 #1 |
| strict 缺证必拒且不降级 | compatible 组冷/暖拒证 + 输出不变 | ✅ 本次 #7–#8（check-only）；发射端输出不变 ⏳ 未验 |
| 字节相等 ⇒ 未改默认 | baseline 差分 | ⏳ 本次未跑，历史 §10.4/§10.5 为间接证据 |
| F1 可失败借用全程处置 | §4.2 静默接受探针 ×2 | **未验** |
| F2 首次发射凭据消费 | 两族发射入口各一探针（视图错配必拒） | **未验** |
| 五阶段 40% | 分母冻结后重算 | ⏳ 自估，仅作进度感，不可引用为关闭率 |

## 5. 已知证据口径（引用任务书与 dot 文档，不冒认本次复跑）

- `d6d895b2` 已有 ruili、Beacon 冻结范围 PASS；小猫同头验证仍在跑（任务书告知，本次未复核）。
- dot 历史矩阵规模以仓内 `docs/strict-text-stage2-result.zh-CN.md` §7–§10 为准
  （如 LLVM 开 140 组/58 对、关 check-only 38 组/17 对的量级），本次 check-only
  38 组与之同量但入口不同，不累加、不互替。
- 冻结头 PASS ≠ 阶段二完成；五阶段：1 台账分类，2 严格覆盖全部入口（进行中），
  3 默认拒绝，4 兼容清退，5 全组合验收。

## 6. 请 Hark 裁决点（四问之外）

1. 分母表由谁冻结、何时冻？（建议：合入前首版，CB 起草、dot 审核、Hark 批）
2. F2 只读视图字段是否按 §Q3 提法先行落盘接口（不落实现）？
3. LLVM 14 机器与 ReleaseSafe 抽跑在合入前还是合入后补？（建议合入前，见 Q4 门禁）
4. “继续 dot / 成员 / CB 混合”分工是否按 Q3 执行，F1 是否仍归 dot 单点主线？
