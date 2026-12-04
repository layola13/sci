# 任务 51 · DEF-BUILDEXE-MEM-EXT（mem-ext 分支）— 草稿

基线：`sci main 51519e9e`（DEF-BUILDEXE-MEM 已落地）。工作树：独立 clone
`/media/vdb/sa_all/asm-exp-work/sci-memext`，分支 `mem-ext`，未动共享树 /
他人目录。隔离 HOME `/home/ctyun/cb-perf-home`，构建前清 `.zig-cache`、
`zig-out`、`.sa_cache`、`.sla-cache`、`~/.cache/sa/frontend`、`~/.cache/zig`，
导出 `SLA_NO_FRESHNESS_CACHE=1`。基线/改后二进制均装机到 cb-perf-home 并
md5 + sha256 双确认（见 §6）。

## 1. 定层结论（两种根因分开）

### 1.1 pass 侧：不是主因
51519e9e 已对 >20000 指令函数跳过 InstCombine/Inliner/GVN/SCCP；本形状
opt0 也死、跳全部 passes 更差，pass 不是超线性来源。`llvm-dis` 普查表明
优化后 IR 每推 37–38 条指令（push1000: 38099 条 / 1000 推；push1500:
56099 条 / 1500 推），且 `ptrtoint`/`inttoptr` 各约 3.1/7.3 每推——IR 体量
随推数线性增长，无法解释 1.3→2.8MB/推的峰值曲线。

### 1.2 发射侧 IR 形状 / 验证器状态保持：真正主因（实测推翻原定层）
用 `systemd-run --user --scope -p MemoryMax=3G -p MemorySwapMax=0` +
cgroup `memory.peak` 测量，并在 C 发射器与 Zig 前端加临时阶段探针（已撤销）：
- `sa` 进程 RSS 在 ~12 秒内从 2.75GB 线性涨到 3.15GB 后触发 cgroup OOM；
- C 侧 `build_sa_llvm_module`（LLVM IR 生成）的第一条探针**从未触发**；
- Zig 侧阶段日志停在 `before:verify`，即 `referee.verifyWithOptions` 内部。

根因：`src/verifier/clear_borrow_ctx.zig:352 captureLabelSnapshot()` 在**每个
分支目标**处把全部“已改变”的寄存器（含已消费寄存器）复制进快照，
`vb.labels` 一直保留到函数结束。每推带来若干 label/分支，且第 k 推的快照
含 O(k) 个已改变寄存器 → 总驻留内存 O(推数²)。这就是“每推成本从 1.3MB
涨到 2.8MB”的解释：峰值由尚未到达的 label 快照之和决定，而不是 LLVM IR
体量。Kit 原定层“IR 生成阶段”应修正为“IR 生成之前的 SA 验证器阶段”；
`SA_DUMP_IR` 钩子从未触发与此一致。

## 2. 修复

`src/verifier/`：
- `verify_body_ctx.zig`：新增 `backedge_labels`（目标为回边的 label）。
- `verify_body_arms_assign_branch.zig`：jmp/br/br_null 命中已定义 label 时
  记入 `backedge_labels`。
- `verify_body.zig:418`：到达 label 定义、`updateLabel()` 恢复状态后，若该
  label 不是回边目标，立即释放其快照（`fetchRemove` + free `changes`）。
  前向标签到达后不可能再被跳转命中，快照已无用；回边标签（循环头）保留。

效果：快照驻留从 O(推数²) 降为 O(活动标签数)；每推成本由 O(k) 降为 O(1)。
语义不变（仅释放已恢复且不可再命中的快照），无 pass 参数调整。

## 3. 验收（本收尾段已证部分）

### 3.1 单测名集对照（修复树 vs 基线工作树）

口径：`/home/ctyun/cb-perf-home/mexext/run_unittests.sh <tree> <tag>`，两树均跑
完整 `zig build test`（各自跑到 `index=632/632`，非编译失败早退；`TEST_RC=1`
仅因基线既存失败名）。修复树 = 本工作树（51519e9e + 工作区校验器修复），
基线 = `/home/ctyun/cb-perf-home/mexext/baseline-wt`（同为 51519e9e、干净）。

- 修复树 `unittests_fixed.names`：**6** 个失败名。
- 基线 `unittests_baseline.names`：**10** 个失败名。
- 逐名 `comm -23`（修复树新增）→ **空集：无新增失败名**。
- 被修复消除的 4 名（在基线失败、修复树通过）：`cli_smoke.sa_test … arc drop
  frees once (task 104)`、`cli_smoke.sa_test … barrier123 three workers drop
  Arc once (task 125)`、`plugin_host_smoke.installer_core … installed plugin
  exporting referenced extern`、`sa_std_runtime.c_abi … dynamic loading helpers
  are usable from C`。
- 两树共同残留 6 名，均为基线既存、与本次修复无关：wasm32 MAP_FAILED、
  js rosetta、runner macro_suite、sa_ssh、std_smoke_core primitives、
  wasm_matrix_smoke llvmc。

结论：修复未引入任何新失败，且消除了 4 个基线失败名。脚本未超时，故未启用
“缩小到 src/verifier 相关测试文件”的备用口径。

### 3.2 10588-push 实测结局与方向改定（不是通过，勿粉饰）

形状：`push10588.gen.sa`（10588 推、317693 行单函数，sha256
`deb271abd089dc1fed8ccebdf044f5a37244d8e4ecaf510b090a1ae57a4736c4`），用修后
二进制 `mexext-fixed-sa`，隔离 HOME 六处缓存全清、`--no-incremental --mem-report`，
置于独立 systemd --user 服务 `f10588accept.service`，`MemoryMax=3G /
MemorySwapMax=0`。结局（`journalctl --user` 实录）：

- 15:43:42 启动；16:00:59 该 unit 的进程被 OOM killer 杀掉；
- 16:01:00 `Failed with result 'oom-kill'`；
- **Consumed 17min 16.551s CPU time**：跑满约 17 分钟 CPU 后仍撞 3G 上限；
- 日志只留下 START 一行，未产出 `--mem-report`/峰值/status（进程在写出前被杀）。
- 另一次同形状运行 `memext10588-run2.service` 同样 `oom-kill`，
  Consumed 18min 40.006s CPU（15:39）。

因此 **10588-push 在 3G 下未通过**，本段不把它记为通过、也不作为验收门。
方向改定（用户 2026-12-04 16:09 亲定）：根子改由 **gsa 生成侧**修——31.7 万行
的单函数本就不应被生成出来，该项主会话已另派；本收尾段只把 §2 已证的校验器
快照释放修复落地，不追 10588 的 3G 通关。

### 3.3 已证内存数据摘要

push1500 = 431,497,216 B (411 MiB)、push2000 = 717,352,960 B (684 MiB) rc=0，
见 §4 表与 §5 复现物；本收尾段未重跑 build-exe，数据沿用已证结果。盒上保留的
`push2000.fixed1.log` 另记 `MEXEXT_RC=0 MEXEXT_PEAK_BYTES=722182144`（689 MiB），
与 §4 表值同为 rc=0、同量级，差值属 `memory.peak` 采样抖动，结论不变。

## 4. 峰值曲线（3G cap，MemorySwapMax=0，cgroup memory.peak）

| 推数 | 修前 | 修后 |
| --- | --- | --- |
| 1000 | 1,364,914,176 B (1301 MiB) | 225,763,328 B (215 MiB) |
| 1500 | 3,006,730,240 B (2867 MiB) | 431,497,216 B (411 MiB) |
| 2000 | OOM-kill（3G 上限，rc=143/scope oom-kill） | 717,352,960 B (684 MiB)，rc=0 |
| 10588 | OOM（~4.4 GB，任务背景实测） | 3G OOM-kill（独立服务 17min CPU，见 §3.2）；生成侧修另派 |

修前 1000/1500 为同口径实测：`--mem-report` + cgroup `memory.peak`，日志
`push1000.baseline.log` / `push1500.baseline.log`（隔离 HOME 内）。修后每推
内存成本从约 1.3 MB/推降到约 0.34 MB/推，峰值由“未到达 label 的快照之和
O(推数²)”变为“活动标签快照 O(活动标签数)”。（修前 1000→1500 增 1.64 GB、
1500→2000 越界；修后 1000→1500 增 196 MiB、1500→2000 增 273 MiB，近似线性。）

## 5. 复现物说明

- `probes/push2000.gsa`（sha256 前 8 位 4b1d2985）在盒上对 ctyun 权限为
  root:nogroup 2770，无法读取。改用 `experiments/asm_exp/gen_push_shape.py`
  生成的同形状 `push2000.sa`：脚本对 N=1000 逐字节复现 Kit 的
  `tests/test_regression_def_buildexe_mem_push1000.sa`，N=2000 为同一单函数
  展开链（2000 推、60053 行）。修前 3G OOM、修后 rc=0，与该 probe 背景事实
  一致。固化为 `tests/test_regression_def_buildexe_mem_ext_push2000.sa`。
- `demo_lit_96` 盒上不可读；同规模替代物 `push10588.sa`（10588 推、317693
  行），生成方式相同。验收用隔离 HOME 内重新生成的
  `push10588.gen.sa`（sha256 `deb271abd089dc1fed8ccebdf044f5a37244d8e4ecaf510b090a1ae57a4736c4`），
  与已有 `push10588.sa` 仅差首行空行（同形状、同 10588 推）。
- `gen_push_shape.py` 的输出与 Kit 的 `push1000.sa`、本段固化的 `push2000.sa`
  除首行空行外逐字节一致。

## 6. 环境/二进制

- 隔离 HOME `/home/ctyun/cb-perf-home`；修后二进制先在树内
  `zig-out/bin/sa` 构建，再装机到 `mexext/mexext-fixed-sa`，md5 + sha256 双确认：
  - md5 `d2f9f9f125687a70a91b98ab4e699eaa`（两处一致）
  - sha256 `17eef65bd5587c3550c5f51449960934dbab0ea01e9834edefbe1cff9fdf8552`（两处一致）
- 每次构建前清六处缓存面：项目 `.zig-cache` / `.sa_cache` / `.sla-cache`、
  隔离 HOME 的 `.cache/zig` 与 `.cache/sa/frontend`、各工作目录 `.sa_cache`；
  并导出 `SLA_NO_FRESHNESS_CACHE=1`、传入 `--no-incremental`。
- 所有体积验证均在 `systemd-run --user --scope -p MemoryMax=3G
  -p MemorySwapMax=0` 内，单个重活串行。
