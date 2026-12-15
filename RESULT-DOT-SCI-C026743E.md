# RESULT-DOT-SCI-C026743E — 9 heads 串行复验首头 verdict

## Verdict：FAIL（冻结头 c026743e 无法构建）

冻结头 `c026743e52364b724cb142c76b66248b6cfe27f9`（sci 分支 `dot-sci-read-trajectory`）在 25027 以 zig 0.17.1 `zig build` 构建失败，基 `5e198ecd624e41aee57961b77875f244f952dca7` 同口径构建成功。头无 `sa` 二进制产出，三性质外部探针无法在头上执行——按冻结范围口径，本头判 FAIL（构建破裂），三性质逐条记「不可验（头无二进制）」，不记 PASS。

- 机器：25027（hostname 0bjhddea-RWzdJRUy7S，FRP VPS3，指纹 SHA256:YnltlL8F7pitqRYYYDKleZXVD+Cyl2UcmjjvWMaRRsY 已核）
- 复验时间：2026-12-15 10:26–10:52 CST
- 证据目录：`25027:/media/vdb/xiaomao/verify-dot-sci-c026743e/`（logs/、probe-out-base/、probes/、arm-base/、arm-head/）

## 核头

- 仓：layola13/sci，分支 `dot-sci-read-trajectory`。冻结头 c026743e 与基 5e198ecd 均在分支历史内，基为冻结头祖先。
- `5e198ecd..c026743e` 实测 2 提交（含基共 3 节点）：
  - `6a3cf9e6` verifier: keep read-formal early and success observations unconfirmed（+126/-5）
  - `c026743e` verifier: bind the typed read argument to the resolved leaf trajectory（+191/-21）
- 改动文件：`src/verifier/text_schedule.zig`、`src/verifier/verify_body.zig`、`src/verifier/verify_body_arms_call_return.zig`。
- 分支 tip 在复验期间持续推进（10:24 CST 核至 c79f135d，冻结头之后 +3）。本复验按 frozen scope 只验 c026743e，不跟 tip。tip 的 text_schedule.zig:478/484 区域与冻结头逐字相同（`ordinal: usize` 形参、`edge.ordinal != ordinal` 比较），疑似同破，未构建 tip 验证（保留项）。

## 双臂构建（独立克隆/独立 HOME/独立 zig 缓存）

命令（双臂同口径）：`zig build --summary all`（zig 0.17.1，SCI_ROOT/SA_STD_DIR 钉各自树）。

| 臂 | HEAD | rc | 产物 | sha256 |
|---|---|---|---|---|
| base | 5e198ecd624e41ae | 0 | zig-out/bin/sa（91480789 B，`sa 0.1.11-优化-5e198ecd`） | 5c40e2fecdecb5d5ca8101d9a22ca12920114e7a83f5841ab69c36aa011f9a64 |
| head | c026743e52364b72 | 1 | 无 sa（sa/sa-slim/sa-std-asm 三 exe 全败） | — |

头构建错误（build-head.log，sha256 436b2f0382cc43a1f5350645aae70d620c92f7183457515d64f94a23cd8d6186）：

```
src/verifier/text_schedule.zig:484:21: error: expected type '?usize', found '?u32'
                edge.caller != id or edge.ordinal != ordinal or edge.relay != null or ...
```

`git blame -L 480,488 c026743e` 显示 480–488 行全由 c026743e 引入（`Invocation.require` 新增，形参 `ordinal: usize` 与 `edge.ordinal: ?u32` 比较类型不符）。基同口径构建 rc=0（build-base.log sha256 c58c8244bd62661e789c2ed3a3127bd1b029b6eebcea4dfd8b516b8e924bae6a），错误为头独有。最小复现：`git checkout c026743e && zig build`。

## 三性质探针

探针设计见 `probes/`（12 个 .sa 探针 + run-probes.sh，设计文档 dot-sci-c026743e-probe-design.md）。头无二进制，头臂探针不可执行；基臂已全跑作校准/基线（probe-out-base/results.jsonl sha256 f71b5feefbdaad3feefbe3c710616f85459eed937b532a98370de016cc2c2254，runner rc=0）：

- (a) fallible borrow must not issue credential：基上 A1/A2/A3 普通 check rc=0、`--strict-text` rc=1 `MissingStrictTextPermit`（reason=fallible_contract）——守卫口径如设计预期。头：不可验（无二进制）。判定：FAIL（不可验）。
- (b) first-emission paths unchanged：基上 B1/B2/B3 strict rc=0（含 --jobs 2）、build-obj rc=0；B4 发射等价 build-exe rc=0、运行输出 `21`（sha256 6e2ae11d…）；demo 01_hello_world 输出 `hello, saasm`（sha256 fffc6e5b…）。（首跑 build-exe 因 PATH 缺 zig 失败，补 PATH 后全过，环境口径已记录。）头：不可验。判定：FAIL（不可验）；且头连发射器本体都构建不出，first-emission 在头上不存在。
- (c) early-exit records must not leak into success：基上 C1–C5/C5p 普通 check rc=0、strict rc=1 `MissingStrictTextPermit`。头：不可验。判定：FAIL（不可验）。

## 回归比对

`zig build test --summary all` 双臂：

- base：Build Summary 61/86 steps succeeded (20 failed)；495/567 tests passed (6 skipped, 64 failed, 2 crashed)（test-base.log sha256 b1787ef56a81b18e62c00496677965747ba28952c4f034f64456cbfb5398a0fc）。失败以环境类为主（`zig not found in PATH` 插件构建、sa_net_primitives/sa_ws_stream 模块缺失、wasm sa_std archive 缺失等）。
- head：Build Summary 34/86 steps succeeded (26 failed)；461/478 tests passed (16 failed, 1 crashed)（test-head.log sha256 97bba3d170941fd59bd42192d9124fb425da3ef05843714827a7c407cdb9d307）。失败名逐名比对：head 16 败全部 ⊆ base 64 败，head-only 新增失败 0（logs/head-only-fails.txt 为空）——但分母不同（478 vs 567），因 sa/sa-slim/sa-std-asm 编译步在头上失败、相关测试步未进入计数。回归结论：测试名面零新增，但构建面全破，整体 FAIL 不变。

## 修复提示（供 muse/作者参考，非本复验改动）

`Invocation.require` 的 `edge.ordinal != ordinal`：`edge.ordinal` 为 `?u32`，形参 `ordinal` 为 `usize`。改比较为同型（如 `edge.ordinal != @as(?usize, ordinal)` 或先解包再比）即可过编译；修后须重跑本 RESULT 的双臂探针矩阵再判三性质。

## 保留项

- tip（c79f135d）未构建验证；其 484 区域代码与冻结头相同，是否同破待作者/muse 定。
- 头三性质在修复构建后须全量重验，本 RESULT 不预判修复后结论。
- 基测试 64 败含环境类失败（PATH/模块/wasm archive），未逐名定层，与本头 verdict 无关（head-only 为 0）。

## 落地

- RESULT 提交：见分支 `verify-dot-sci-c026743e`（基点 c026743e，仅加本文件）。
- 推送与 ls-remote 读回：见完成报（sent id 以中继为准）。
