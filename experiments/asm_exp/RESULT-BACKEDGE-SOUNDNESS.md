# 53b · REF-BACKEDGE-SOUNDNESS（RETRY）— MEM-EXT 回边检查健全性修正

- 工作树（唯一）：`/media/vdb/sa_all/asm-exp-work/sci`，分支 `fix-backedge-soundness`，
  基址 `ac0b6505`（sci 现头，含 CB seg-54 memmove 提交）。未另开 clone/worktree。
- 复核依据：`/home/ctyun/sa_all/asm-exp-work/MEMEXT-VERIFIER-EVICTION-REVIEW-kit.md`
  （Kit，2026-12-04，81 行）已读全文。
- 重活协调：开工前查 beacon relay（#28844 单重活），2026-12-04 22:55 在 relay
  报备（消息 id 32659）；等 G32 全量第二轮结束后才串行跑全量名集与 push2000。
- 本轮为重做：第一轮的 `50a28272` / RESULT 在目标树均不存在（已用 `git cat-file`
  确认），本轮所有证据均落在本树 `experiments/asm_exp/53b_retry_logs/`。

## 0. 基址说明（重要）

目标树的历史线与 `sci main f5e8bebc` **不同源**：本树不含 MEM-EXT 的
`backedge_labels` / evict 代码（`git cat-file -t f5e8bebc` = 不存在）。因此先在本树
工作区落地 MEM-EXT 的等价最小 hunk（`verify_body_ctx.zig` 加 `backedge_labels`；
`verify_body.zig` init/deinit/函数边界 clear/到达 label 时 evict；三条分支臂记
回边目标），作为可复现的「f5e8bebc 等价基线」，再在其上验证缺陷与修正。
基线二进制：`experiments/asm_exp/53b_retry_prefix/bin/sa`；构建日志
`53b_retry_logs/build_baseline.log`。

## 1. 缺口复现（修正前，基线）

`53b_retry_logs/check_baseline.log`（2026-12-04 22:58）：

| 语料 | 基线结果 |
| --- | --- |
| `backedge_phi_conflict_single.sa` | `check ok rc=0`（漏检，应 trap 1015） |
| `backedge_phi_conflict_multi.sa` | `check ok rc=0`（漏检，应 trap 1015） |
| `phi_conflict.sa`（前向 join 对照） | `PhiStateConflict 1015 rc=1`（正常） |

与 Kit 读码一致：label 定义时 `backedge_labels` 必为空，循环头快照被 evict，
回边到达时 `getPtr` 为空 → 新建快照而不跑 `snapshotStatesCompatible`。

## 2. 修正（`src/verifier/verify_body.zig`）

- `verifyBody` 主扫描前增加一遍廉价预扫描：先记所有 label 定义位置，再把
  「目标定义位置 < 跳转位置」的 `jmp`/`br`/`br_null` 目标写入 `backedge_labels`；
  释放点不变（`!contains` 才 `fetchRemove`）。循环头快照按原意保留，回边到达时
  `snapshotStatesCompatible` 真跑。
- 去掉函数边界的 `backedge_labels.clearRetainingCapacity()`：label id 模块内
  intern，预扫描集合按模块计算；`resetLabels()` 仍在每个函数边界清 `vb.labels`，
  不会跨函数恢复陈旧状态。
- 未降级/绕过任何检查，未改 pass 参数，O(1) 快照驻留保持不变。

## 3. 修正后语料实测

修后二进制 `53b_retry_fixed_prefix/bin/sa`，md5 `539130df9f1f0f3157f0c89bef31ee26`，
构建日志 `53b_retry_logs/build_fixed.log`。

- `53b_retry_logs/check_fixed.log`：两份回边语料均 `PhiStateConflict 1015 rc=1`。
- `53b_retry_logs/buildexe_fixed.log`：走 golden 测试实际使用的 `build-exe` 路径，
  两份回边语料均 `PhiStateConflict 1015 rc=1`。
- 语料：`demos/support/backedge_phi_conflict_single.sa`（单回边）与
  `demos/support/backedge_phi_conflict_multi.sa`（两条回边）；测试固化在
  `tests/golden/trap_baseline.zig` 的两条 `trap_baseline.test.backedge phi conflict: ...`。

## 4. 全量单测名集对照（失败名集，不看计数）

脚本：`experiments/asm_exp/53b_retry_logs/run_nameset.sh`，两树同一工作树先后跑
完整 `zig build test`（均跑到 `TEST_RC` 收尾）。

- 基线 `53b_retry_logs/unittests_baseline_retry.log`（2026-12-04 23:49 结束）：
  **9** 个失败名，含两条新增回边失败名（`.names` 文件同前缀）。
- 修正 `53b_retry_logs/unittests_fixed_retry2.log`（2026-12-05 01:34 结束）：
  **7** 个失败名，回边相关 **0** 名。
- `comm -23 fixed2 baseline`（修正树新增失败）= **空集**。
- `comm -13 fixed2 baseline`（修正树消除）= 正好两条回边失败名：
  `trap_baseline.test.backedge phi conflict: single backedge still trapped` /
  `... multiple backedges still trapped`。

**重要坑（已修口径）**：第一次修正名集跑（`unittests_fixed_retry.log`，7 名之前那次
10 名）出现两条回边名仍失败，定位为 `demos/support/.sa_cache` 的**嵌套**项目构建
缓存命中（缓存 key 不含编译器源码，基线二进制的成功工件被子进程复用，
`verifyBody` 根本没被调用）。已清掉全树所有嵌套 `.sa_cache`/`.sla-cache` 后重跑；
`unittests_fixed_retry2.log` 为权威结果。清缓存口径见 §7。

## 5. push2000 / 3G 内存复测

固定二进制，清缓存后冷跑，均在 `systemd-run --user --scope -p MemoryMax=3G
-p MemorySwapMax=0` 内：

- `53b_retry_logs/push2000_check_retry.log`（验证器路径，`sa check`，
  2000 推 / 57952 指令）：`PUSH2000_CHECK_RC=0
  PUSH2000_CHECK_PEAK_BYTES=125403136`（119.6 MiB）。验证器内存行为在 3G 下
  **通过且无回退**。
- `53b_retry_logs/push2000_retry.log`（完整 `build-exe`）：
  `MEMEXT_ACCEPT_RC=134`，峰值 `753528832` B（718.7 MiB），与已证 684 MiB
  同量级、未撞 3G；但 LLVM 报 `Instruction Combining seems stuck in an infinite
  loop after 1000 iterations` 而中止。该树历史线不含 `51519e9e`
  （DEF-BUILDEXE-MEM：超长函数跳过 InstCombine 等 pass），属**与本修正无关的
  既有代码生成问题**，不记作 push2000 build-exe 通过，也不粉饰 rc。
  第一轮 sci-backedge 树的 720826368 B rc=0 不能移植为本树结论。

## 6. Rust sla（sars）同步面

`53b_retry_logs/sars_check.log`，`/media/vdb/sars-bench/target/release/sars check`：
两份回边语料与前向对照均 `[E1015] PhiStateConflict rc=1`。
Rust 侧未出现同败，本段不修 Rust 侧。

## 7. 缓存面

每轮构建/测量前清：项目 `.zig-cache`、`.sa_cache`、`.sla-cache`（**含所有嵌套
目录**，尤其 `demos/support/.sa_cache`）、隔离 HOME 的 `.cache/zig` 与
`.cache/sa/frontend`、工作目录 `.sa_cache`，以及 sa 的 verdict 缓存
`~/.cache/sa/std-flatten/v1/verdicts`（第七面，本轮重定向到
`/media/vdb/53b_home/.cache/sa/std-flatten/v1/verdicts` 后清空）；
导出 `SLA_NO_FRESHNESS_CACHE=1`，push2000 传 `--no-incremental`。

## 8. 交付

- 本地分支 `fix-backedge-soundness`，本地提交，未 push，等主会话安排。
- 二进制与临时全局缓存（53b_retry_prefix / 53b_retry_fixed_prefix /
  /media/vdb/53b_zig_global_cache）仅为验证产物，未纳入提交。
- 权威日志：`check_baseline.log`、`check_fixed.log`、`buildexe_fixed.log`、
  `unittests_baseline_retry.log`/`.names`、`unittests_fixed_retry2.log`/`.names`、
  `push2000_check_retry.log`、`push2000_retry.log`、`sars_check.log`。
