# 51d2 — 函数尺寸守卫默认报错档 5000 → 10000

承接 51d（`RESULT-FNSIZE-GUARD.md`，提交 `2bee0038` + `79fde179`）。本段在同一独立 clone `asm-exp-work/sci-fnsize`、同一 `fn-size-guard` 分支上执行，基线仍为 `origin/main` `112842a6`；未触碰 SAB（封存中），未触碰 `sci-memext` 树。

## 1. 裁定与结论

- 用户 2026-12-04 17:47 令 / 主会话裁定：普查证实 5000 档过低（220015 个合法函数中有 26 个单函数超 5000，最大 44030），默认 error 档由 **5000 放宽到 10000**；info 2000、warning 3000 不动。
- 实现仅改默认常量及其文案：`DEFAULT_ERROR = 10000`。CLI 覆盖参数（`--fn-size-info|warn|error N` 与 `=` 形式）、`SA-CLI-024/025/026` 非法值响亮报错、诊断/JSON 留痕形态、TrapReport（`FnSizeLimitExceeded`, code 1063, SA-FLAT-008）全部保持不变。
- 未引入任何测试 runner 后门、白名单豁免、按文件/按函数名放行机制。8 个仍超限的函数按 §8 走源码侧改写建议。

## 2. 改动清单

| 文件 | 改动 |
|---|---|
| `src/fn_size_guard.zig` | `DEFAULT_ERROR: u32 = 5000` → `10000` |
| `src/cli/options.zig` | 选项注释中的默认值 `2000/3000/5000` → `2000/3000/10000` |
| `src/cli/help.zig` | 两处 `--fn-size-*` 帮助文案的默认值同步 |
| `src/cli_util.zig` | `SA-CLI-026` hint 的默认值文案同步 |
| `experiments/asm_exp/fnsize/accept_fn_size_guard.sh` | 验收点位改为 9999 通过 / 10001 拒绝；新增 `minim_pass.sa`，保留自定义阈值 minim |
| `experiments/asm_exp/fnsize/minim_*.sa` | 按新点位重新生成 |
| `experiments/asm_exp/RESULT-FNSIZE-GUARD-10K.md` | 本文件 |
| `experiments/asm_exp/RESULT-FNSIZE-GUARD.md` | 追加指向本文件的历史衔接节 |

`PATH=/tools/zig:$PATH zig build` rc 0；`zig-out/bin/sa --help` 实测输出 `default 2000/3000/10000`。

## 3. minim 验收（9/9 PASS）

脚本：`experiments/asm_exp/fnsize/accept_fn_size_guard.sh`（串行，无并行语料扫）。控制台输出存 `/tmp/fnsize_10k_accept.log`。

| # | 检查 | 结果 |
|---:|---|---|
| 0 | pre-guard 基线二进制接受 10001 指令函数（fail-before） | PASS |
| 1 | 2104 → info 诊断（含名字/规模/2000 档）且编过 | PASS |
| 2 | 3104 → warning 诊断（含名字/规模/3000 档）且编过 | PASS |
| 3 | **9999 编过**（warning 档，无 `FnSizeLimitExceeded`）＋ **10001 响亮拒绝**（`fnsize_huge`/10001/`limit 10000`/修复提示） | PASS |
| 4 | 自定义 10/50/100 下 154 指令被拒，打出生效三阈值 | PASS |
| 5a | `--fn-size-error=0` → `SA-CLI-02x` | PASS |
| 5b | `--fn-size-error=100 --fn-size-warn=200` → `SA-CLI-02x` | PASS |
| 5c | `--fn-size-error`（缺值）→ `SA-CLI-02x` | PASS |
| 6 | `FN_SIZE_*` 环境变量不能绕过（154 < 10000 编过） | PASS |

实测诊断（新档留痕形态未变）：

```
fn-size-guard: warning: function 'fnsize_pass' has 9999 instructions (limit 3000; effective thresholds info=2000/warn=3000/error=10000); split the function ...
error[FnSizeLimitExceeded]: fn-size-guard: error: function 'fnsize_huge' has 10001 instructions (limit 10000; effective thresholds info=2000/warn=3000/error=10000); split the function ...
```

生成器口径不变：展开后规模 = `EXPAND` 次数 + 4；9999 = 9995+4，10001 = 9997+4。`experiments/asm_exp/fnsize/minim_pass.log`、`minim_error.log` 留有原始输出。

## 4. 单元名集对照（基线 vs 10000 改后）

命令与 51d 同口径：`SA_STD_DIR=<tree>/sa_std SA_BIN=<tree>/zig-out/bin/sa SA_UNIT_FILE_JOBS=8 PATH=/tools/zig:$PATH zig build test`。

- 基线日志：`/tmp/fnsize_baseline_test.log`（pre-guard 二进制，51d 留存，基线不变故复用）。
- 5000 档日志：`/tmp/fnsize_after_test.log`（51d 留存，作为中间对照）。
- 10000 档日志：`/tmp/fnsize_after_10k_test.log`（本段重跑）。

提取方式与原 RESULT §8.3 一致：`error: '...' failed` 顶层失败名 + `[FAIL] ...` 内层用例名。结论：**零新增**。

### 4.1 顶层失败名：基线 9 → 5000 档 6 → 10000 档 6（改后全部是基线已有名）

| 顶层失败名（10000 档） | 基线 | 逐名定性 |
|---|:---:|---|
| `cli_smoke.demos.test.wasm32 ptr slot convention: MAP_FAILED sentinel checks fire (DEF-WASM32-PTR-REPR)` | 有 | 缺 `wasm32-wasi` 的 `libsa_std.a`（日志：`no sa_std archive for target 'wasm32-wasi'`），构建产物未预warm；与守卫无关 |
| `wasm_matrix_smoke.test.llvmc wasm rosetta and support demos match expected output with native sanity subset` | 有 | 同上，缺 wasm32-wasi archive；与守卫无关 |
| `js_matrix_smoke.rosetta.test.js backend rosetta demos match expected output under node` | 有 | JS 后端既有能力缺口：`UnsupportedDtsType in id_v128: v128 parameter has no JS representation (--emit-dts)`；与守卫无关 |
| `sa_ssh_test.test.ssh client vs system sshd: key auth, exec, sftp round trip` | 有 | 依赖外部 sshd：`expected 0, found 255`；环境性失败，与守卫无关 |
| `std_smoke_core.primitives.test.sa_std core primitives are concrete and verifiable` | 有 | `expected 4, found 6`（`owned.function_sigs.len` 漂移）；既有断言失配，与守卫无关 |
| `runner.macro_suite.test.native unit framework covers sa_std macro surface suites` | 有 | 由下表 4 个内层 `[FAIL]` 触发；10000 档与 5000 档、基线同名 |

基线另有 3 名（`plugin_host_smoke.installer_core...`、`sa_pty.test...`、`sa_std_runtime.c_abi...`）在两次改后运行中均未出现；属于消失而非新增。

### 4.2 内层 `[FAIL]` 用例名：基线 5 → 5000 档 6 → 10000 档 4（改后全部是基线已有名）

| 内层用例名（10000 档） | 基线 | 逐名定性 |
|---|:---:|---|
| `queued fail` | 有 | 测试框架故意注入的失败用例（验证 worker 失败返回路径），非真实回归 |
| `sa_std net unix socket AsFd aliases` | 有 | Unix domain socket 环境性 panic（code 10698）；基线、5000 档同名 |
| `sa_std net unix domain socket roundtrip` | 有 | 同族 panic（code 10123）；基线、5000 档同名 |
| `sa_std net unix datagram pathname address macros` | 有 | 同族失败（exit 177）；基线、5000 档同名 |

51d 已裁定的偶发名 `sa_std process group signal macros` 本次未复现；相关进程信号名 `sa_std process kill process group macro`（基线及 5000 档曾出现）本次也未复现。两者属同一进程信号家族，即便复现也已在 51d 裁定为偶发、非守卫引入。

10000 档构建摘要：`77/84 steps succeeded (6 failed)`，`398/408 tests passed (4 skipped, 6 failed)`；失败步骤分项与 5000 档逐项一致（wasm-matrix 1、js-matrix 1、5 个 `run test` 各 1）。名集口径以名字而非测试总数为判据。

## 5. 覆盖变化与实测拒绝

- 51d 在 5000 档下被拒的 26 个函数，放宽到 10000 后 **18 个通过、8 个仍被拒**（§8）。
- 实测：对 44030 指令的 `deep_add_chain_sums_1000_terms`（`/tmp/fnsize_census/sla-plugin/00521.sa`）跑 `sa check`，输出 `FnSizeLimitExceeded ... has 44030 instructions (limit 10000 ...)`，新默认档确实生效。
- 单元框架宏表面套件在两个档位下均为 `file_jobs=8 files=632 mode=process`，未因本段改动出现 runner 侧跳过/豁免。

## 6. 避让记录

开工前（2026-12-04 18:48–18:50）查 beacon relay inbox：`HEAVY-RUN.lock` 不存在；`ps` 无 `zig build`/`asm_emit_*`/`sa sla check` 重活进程（仅一条无关的 node tssla 翻译与本机 agent）；load 约 1.0–1.8，可用内存充足。全程串行：一次 `zig build`、一次 minim、一次全量 `zig build test`、一次单文件 `sa check`；未并行扫语料，未对大语料启动多发射器。未触碰 SAB。

## 7. 与 51d §9 的衔接

51d §9 请求主会话裁定 26 个合法函数被 5000 档拒绝的问题。本段按裁定把默认 error 提到 10000，消除了其中 18 个；余下 8 个按 §8 逐名定性并给出源码侧处置建议。51d §1/§5/§7/§9 的文字保留为 5000 档时的历史记录，以本文件为准。

## 8. 仍超 10000 的 8 个函数：逐名定性与处置建议

数据来源：`experiments/asm_exp/fnsize/census_summary.json` 的 `tier_hits.over_5000`（220015 函数普查，口径为 flattener 展开后单函数指令数）。下表函数均为合法语料形状，不是编译器缺陷；建议均为源码侧改写，不通过守卫豁免解决。

| # | 规模 | 函数 | 来源 | 定性 | 处置建议 |
|---:|---:|---|---|---|---|
| 1 | 44030 | `"deep_add_chain_sums_1000_terms"` | SLA 生成：`sa_plugin_sla/tests/test_unit_deep_add_chain.sla` | 生成型应力语料（DEF-ADDSEG 左倾 1000 项加法链回归，1000 次 `format()` 绑定） | 分块改写：在 `.sla` 源侧把 1000 项累加拆成若干 helper 函数分段累加，保留对左倾链与 genExpr 栈深的覆盖断言 |
| 2 | 30090 | `"sab lit format cache dedups repeated format calls"` | SLA 生成：`sa_plugin_sla/tests/test_unit_sab_lit_format_cache.sla` | 生成型应力语料（B-lit SAB 模板缓存回归，K=1000 次重复 `format("{}", f)`） | 分块改写：按 K 分组拆成多个测试函数（如 10×100），保持重复调用次数以维持缓存去重压力 |
| 3 | 28004 | `sla____push_n` | `sci/tests/test_regression_def_buildexe_mem_push1000.sa` | 回归测试（push1000 内存/编译回归夹具，单函数 1000 次 Vec push） | 拆函数：把 1000 次 push 拆为 10 个 100 次的 helper 函数由主函数调用，压测总量不变 |
| 4 | 20896 | `"sa_std string splitn char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` | 宏表面测试（char 别名 × splitn 全组合，宏展开后单函数超大） | 拆函数：按别名族/参数组合拆成多个 `@test` 函数，每组保持原有别名覆盖 |
| 5 | 15253 | `"sa_std string split terminator char aliases"` | 同上 | 宏表面测试（terminator char 别名族） | 拆函数：同 #4，按别名拆组 |
| 6 | 13332 | `"sa_std string split and matches char aliases"` | 同上 | 宏表面测试（split/matches char 别名族） | 拆函数：同 #4，按别名拆组 |
| 7 | 11868 | `"sa_std string prefix suffix char aliases"` | 同上 | 宏表面测试（prefix/suffix char 别名族） | 拆函数：同 #4，按别名拆组 |
| 8 | 10083 | `"sa_std net rust parity address macros"` | `sci/tests/unit_framework/std_net_addr_macro_surface.sa` | 宏表面测试（地址宏 Rust parity 表面） | 拆函数：按地址族（IPv4/IPv6/Unix）拆成多个 `@test` 函数 |

共同说明：

- 四个 `std_string_macro_surface.sa` 函数与一个 `std_net_addr_macro_surface.sa` 函数同为宏表面测试，源端每个 `@test` 内含大量 `EXPAND` 别名宏；拆函数不改变被测宏集合，只改变函数边界。
- #1/#2 是 SLA 生成物，改写应落在 `.sla` 源而非生成后的 `.sa`；#3 是回归夹具，改写后需复跑对应回归以保持原始压测意图。
- 这些是本段给出的处置建议，**本段不实施改写**（用户裁定只要求定性 + 建议，基线不变）；任何后续改写都须由对应语料 owner 在各自源树上完成并回归，不得通过守卫白名单或 runner 后门绕过。

## 9. 提交与推送

- 本文件与 §2 所列改动一并提交到 `fn-size-guard` 分支（同一 `sci-fnsize` clone）；提交 sha 见主会话回执。
- 按既有约定，本地提交、不自行 push；由主会话统一推送到共享远端。
