# RESULT-SEG60-BENCH — CB seg-60 JSON 基准验收（主会话派单，子代理执行）

日期：2026-12-05 11:24–11:38 CST。场地：25027（0bjhddea-RWzdJRUy7S），树 /media/vdb/sa_all/sci-jsonbench @ cc22cab5（代码 2fb296d5）。
验收线（用户 2026-12-05 定）：sa parse-dom 在四语料上快过 Go encoding/json parse。

## 0. 头号发现：seg-60 按提交原样编译不过（已用一行修复绕行，未提交）

按提交原样重建 libsa_std.a 时编译失败：

    src/runtime/sa_std/json_config.zig:19:33: error: expected type expression, found 'a document comment'
    pub const fast_dom: bool = true;

根因：json_config.zig 末行是容器文档注释（//! Rebuild libsa_std.a after changing any knob.），出现在声明之后，zig 0.17.1 不接受。本机以 /tools/zig/zig ast-check 对该文件单独复核，同样报错——即 CB RESULT-SEG60 第 0 节所称「zig ast-check 覆盖全部 5 个改动文件、sa-std-unit 316/1 双配置通过」与已提交文件内容不一致（CB 侧应是在提交前改过该行或自检口径有误）。

处置（仅为跑通验收，未提交、未改语义）：把末行 //! 改为 //（一行，git diff 1 file, 1 insertion, 1 deletion），ast-check 通过后重建。本报告全部数字基于「seg-60 代码 + 这一行注释修复」。该修复如何入账（回 CB 补段或主会话 fixup 提交）由主会话裁定；工作区目前保留这处未提交改动。

## 1. 结论

四语料 parse-dom 全部超过 Go parse，验收线达成（同窗交错、中位数口径）：

| 语料 | sa parse-dom (seg-60) | Go parse | 倍率 | 判定 |
|---|---|---|---|---|
| objarr_1m | 40.97 | 17.27 | 2.37x | 过 |
| objarr_10m | 42.54 | 17.73 | 2.40x | 过 |
| deep_1m | 29.80 | 11.86 | 2.51x | 过 |
| strings_1m | 204.99 | 87.09 | 2.35x | 过 |

对照 phase-5 基线（旧码、25024）：sa parse-dom 6.54/6.37/5.28/34.55 → 本轮 40.97/42.54/29.80/204.99，约 6–8 倍。mode 0 旧路径根本不走扫描器，此量级变化只能来自 jsonDocumentFromSlice 改走 fast DOM（json_dom_fast.zig）；且四语料 parse checksum 与 Go 逐一相同（见第 3 节），可判定 fast DOM 真实生效、未静默回退。

扫描模式（参考）：scan-scalar 275.95/267.33/190.92/959.98；scan-simd 231.39/233.88/184.14/1038.64。融合重构后 SIMD 在 objarr/deep 上仍慢于 scalar（约 0.84–0.96x），仅 strings 上更快（1.08x）——扫描器侧的 SIMD 优势仍未成立，缺省保持 scalar 的口径不变；本轮过线靠的是 DOM 构建路径，不是扫描器。

## 2. 全表（MB/s，中位数 of 3，iters=10/轮，交错同窗）

| 语料 | sa parse-dom | sa scan-std | sa scan-scalar | sa scan-simd | Go parse | Go scan |
|---|---|---|---|---|---|---|
| objarr_1m | 40.97 | 275.54 | 275.95 | 231.39 | 17.27 | 71.59 |
| objarr_10m | 42.54 | 274.60 | 267.33 | 233.88 | 17.73 | 75.77 |
| deep_1m | 29.80 | 246.13 | 190.92 | 184.14 | 11.86 | 54.11 |
| strings_1m | 204.99 | 369.38 | 959.98 | 1038.64 | 87.09 | 139.25 |

原始数据：experiments/asm_exp/json_bench/results_seg60/bench.json 与 bench.csv（每格 3 个样本 ns 全记录）。

## 3. 正确性对拍

parse checksum（harness 同一固定字段读集，sa 与 Go 同定义）四语料逐一相同：
objarr_1m 336700958；objarr_10m 31497251390；deep_1m 802889824；strings_1m 10639211。每格 checksum_distinct=1（3 轮稳定）。
scan-scalar 与 scan-simd 的 token checksum 四语料逐一相同（差分一致）。
注：CB RESULT-SEG60 第 0 节给出的四语料 checksum（30609178 等）与本 harness 的 checksum 数值不同——应是 CB 临时测试代码用了另一求和定义；harness 内 sa==Go 的对拍口径成立，不影响判定，建议 CB 侧后续统一口径时注明。

## 4. 二进制溯源（全部实测核对）

- 旧 bin/ 预构建（baseline_/after_/rfbase_/rfafter_，mtime 04:38–06:44）与 zig-out/bin/sa（04:11）均早于 seg-60 提交（10:26），旧 libsa_std.a（06:10/06:31）同理——一律未用旧 bench 可执行文件跑数。
- 宿主 sa：zig-out/bin/sa，md5 c9a5d2bc2a01089dd4f5838c28920f8e，与任务 52 复现配方记录的 sa CLI md5 逐字一致；seg-60 只改 src/runtime/sa_std/*.zig（进 archive，不进宿主），故宿主沿用成立。
- libsa_std.a：本轮以 /tools/zig/zig 0.17.1（md5 94e185637d09ce5f9482be69590cf145）执行 zig build sa-std-static -Doptimize=ReleaseFast 重建，2026-12-05 11:35 落盘，zig-out/lib 与 artifacts/sa_std 两份 md5 同为 0ebb7c5ffdbf3e80dcb947320b558a90，35,402,420 B；归档内实测含 seg-60 符号 json_dom_fast / tryParseValue / reserveCapacities / sa_json_scan_simd / sa_json_bench_run。
- bench 可执行：bin/seg60_（objarr_1m/objarr_10m/deep_1m/strings_1m），以上述 sa + 新 archive 现场 build-exe --release-fast --no-incremental 生成，各 591,872 B，mtime 11:35。驱动 .sa 为 harness 既有 sa/*.sa（gen_bench_sa.py 生成，mode 0/1/2/3，iters=10）；mode 0 经 jsonDocumentFromSlice，json_config.fast_dom=true（提交缺省）即 fast DOM 路径。
- Go：go_std_bench 预构建（2026-12-05 03:56–03:58 本机生成，go1.27.2，任务 52 配方），Go 标准库未变，沿用。
- 运行器：run_bench_seg60.py（run_bench.py 仅把 rfafter_ 前缀换成 seg60_），reps=3，HOME=/home/ctyun/cb-perf-home，SLA_NO_FRESHNESS_CACHE=1。

## 5. 负载与口径说明

bench 期间盒负载（1 分钟均值）2.71 → 2.36（8 核机，其间 CB seg-61 与 Kit 的活在跑）。sa 与 Go 在同一运行器内逐 rep 交错同窗，比较口径公平；绝对值可能被背景负载轻微压低。
与 phase-5（25024）的跨机对照仅作量级参考：Go parse 本轮 17.27/17.73/11.86/87.09 vs phase-5 的 15.04/15.38/10.54/82.07，同量级、本机略快；验收判定只用本轮同窗数。
