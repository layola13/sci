# RESULT-SEG60-BENCH-ASM — CB seg-60 JSON 基准验收（ASM 路）

日期：2026-12-05 11:43–11:48 CST。场地：25027（0bjhddea-RWzdJRUy7S），树 /media/vdb/sa_all/sci-jsonbench @ 14792dc1（代码 2fb296d5 + 一行注释修复）。
任务：与 RESULT-SEG60-BENCH.md（LLVM 路）同一口径（四语料、reps=3 中位数、iters=10、同窗交错），把 bench 驱动改走 ASM 后端（sa build-asm 发射 + zig cc 组装/链接）重测 parse-dom 对 Go parse。

## 1. 结论

四语料 asm 路 parse-dom 全部超过 Go parse，倍率与 LLVM 路同量级（2.19–2.51x vs LLVM 路 2.35–2.51x）；四语料 parse checksum 与 Go 逐一相同。

| 语料 | asm parse-dom (MB/s) | asm-opt=basic (MB/s) | Go parse (MB/s) | 倍率 | checksum 一致 |
|---|---|---|---|---|---|
| objarr_1m | 39.76 | n/a（见第 4 节） | 17.26 | 2.30x | 是（336700958） |
| objarr_10m | 39.43 | n/a | 17.98 | 2.19x | 是（31497251390） |
| deep_1m | 29.01 | n/a | 11.99 | 2.42x | 是（802889824） |
| strings_1m | 205.97 | n/a | 82.15 | 2.51x | 是（10639211） |

对照 LLVM 路（同日上一轮）：asm 39.76/39.43/29.01/205.97 vs LLVM 40.97/42.54/29.80/204.99——两路基本同速（asm 低 1–7%，strings 反高 0.5%）。原因见第 5 节口径说明：本 harness 的计时主体是 libsa_std.a 内的 sa_json_bench_run（Zig 运行时导出），驱动 .sa 只是四次调用的薄壳，后端差异只落在壳上，故两路接近是预期结果；本轮证明的是「整程序经 asm 路构建/链接/运行无缺口且速度不打折」。

扫描模式（asm 路，参考）：scan-std 237.23/236.42/221.66/348.64；scan-scalar 230.58/268.55/208.60/870.04；scan-simd 221.65/229.12/195.41/1138.30。与 LLVM 路同序：SIMD 仅 strings 胜 scalar，缺省 scalar 口径不变。

原始数据：experiments/asm_exp/json_bench/results_seg60_asm/bench.json 与 bench.csv（每格 3 个样本 ns 全记录；每格 checksum_distinct=1）。

## 2. 构建命令（逐字）

宿主与归档（与 LLVM 路同一批，未重建）：sa = /media/vdb/sa_all/sci-jsonbench/zig-out/bin/sa（md5 c9a5d2bc2a01089dd4f5838c28920f8e）；libsa_std.a = /media/vdb/sa_all/sci-jsonbench/zig-out/lib/libsa_std.a（md5 0ebb7c5ffdbf3e80dcb947320b558a90，2026-12-05 11:35 重建）。环境：HOME=/home/ctyun/cb-perf-home，SLA_NO_FRESHNESS_CACHE=1。zig cc 为 /tools/zig/zig 0.17.1。

发射（每语料一条，驱动为 harness 既有 sa/*.sa，mode 0/1/2/3，iters=10）：
    sa build-asm --lib experiments/asm_exp/json_bench/sa/<corpus>.sa -o experiments/asm_exp/json_bench/bin/seg60asm_<corpus>.s
链接：
    /tools/zig/zig cc bin/seg60asm_<corpus>.s /media/vdb/sa_all/sci-jsonbench/zig-out/lib/libsa_std.a -licui18n -licuuc -licudata -o bin/seg60asm_<corpus>
运行：
    python3 run_bench_seg60_asm.py results_seg60_asm 3
（run_bench_seg60_asm.py = run_bench_seg60.py 仅把二进制前缀 seg60_ 换成 seg60asm_；Go 在同一运行器内逐 rep 交错重测，故上表 Go 列为本窗实测。）

产物：bin/seg60asm_{objarr_1m,objarr_10m,deep_1m,strings_1m}（各 22,322,176 B）与对应 .s 发射文本（同目录）。

## 3. 链接路线定层（失败尝试如实记录）

- build-asm 缺省发射带自有 _start 桩；--lib 形省略 _start（模块对象形）。本轮用 --lib 形 + zig cc 的 C 运行时入口（crt 调 main），与 T5 链接模型的入口桩设计一致。
- 裸 ld 直链 libsa_std.a 失败：先缺 libc 符号（sched_yield / __errno_location / munmap），补 -lc 后再缺 compiler-rt 的 __divti3 与 ICU 的 unorm2_*_74——即 T5 已登记的现象（native 归档是单一巨型对象，会拖入 ICU 与 compiler-rt）。改用 zig cc（自带 builtins 与 libc）并显式 -licui18n -licuuc -licudata 后一次通过。四语料发射、组装、链接、运行全程无其它缺口。

## 4. asm-opt=basic 列为何缺席

本树（sci-jsonbench @ 14792dc1）的 build-asm 只有 -o 与 --lib 两个选项（sa build-asm --help 实测），源码内 grep asm_opt / asm-opt / peephole 零命中——seg-57 的窥孔层在另一棵树（asm-exp-work 的 asm-opt-basic 分支），不在本树工具链内。故 basic 列无法以本任务钉死的宿主/归档产出，记 n/a，不跨树拼凑。

## 5. 负载与口径说明

bench 期间盒负载（1 分钟均值）2.30 → 2.37（8 核机；其间 CB seg-61 与 Kit 的活在跑，与 LLVM 路一轮的 2.71 → 2.36 同量级）。sa 与 Go 在同一运行器内逐 rep 交错同窗，比较口径公平；绝对值可能被背景负载轻微压低。

口径边界（重要）：本轮与 LLVM 路测的是同一个 libsa_std.a——parse-dom 的计时主体（融合扫描 + json_dom_fast 建 DOM）是归档内的 Zig 导出函数，两路相同；asm 后端只编译了驱动 .sa（@main 四次 call）。因此本结论的准确表述是：**seg-60 的 JSON 速度在 asm 路端到端构建下完整保住、对 Go 的优势不变**；它不构成「asm 后端生成的 DOM 代码与 LLVM 同速」的证据——那需要 sa_std 的 JSON 部分本身经 asm 路发射，不在本 harness 范围内。
