# ASM 队列 38c 段：3 处 rosetta 领先修复同步到 js 与 c（丑小鸭第四段考古的执行半段）

分支 `asm-host`，基点 `81449e73`（38b 完成提交）。依据主会话已验收的 REPORT4：demos 三版仅有 3 处 `main.sa` 分叉，全部是 rosetta 领先、js 与 c 落后未同步。本段以当前 rosetta 版为源，把 09 / 184 / 402 三个 demo 的 `main.sa` 同步到 `demos/js/` 与 `demos/c/` 同名目录，并按 36 段同一普接口径复跑 6 份（三 demo × js/c 两版）。

## 0. 前置卫生与边界

- 拷贝前 `git status --short` 为空（树干净），分支 `asm-host`，HEAD `81449e73`。
- 改动范围仅 `demos/js/<demo>/main.sa` 与 `demos/c/<demo>/main.sa` 共 **6 个文件**；**rosetta 一侧一个字节未动**（不在 `git status` 中）。
- 未改发射器、链接脚本、`@import` 指向、support 目录或任何其它文件；未 push（本地提交，主会话统一推）。
- 并发纪律：本段为 6 次单 demo 的 emit/as/ld/run（单次 11–14 ms）与 12 次 `sa build-exe`，属轻量复核；开工前查过 beacon 收件箱、`HEAVY-RUN.lock`（不存在）与 `ps`，未见与 #28844 全盒单重活冲突的并行重型作业。

## 1. 三处分叉与同步内容

| # | demo | 源提交 | 分叉性质 | 本段同步到 js/c 的实际差异 |
| --- | --- | --- | --- | --- |
| 1 | `09_async_await` | `a504300a`（2026-11-17） | rosetta 真泄漏修复：3 处边界补 `!state` 释放 | `@poll_step` 的 `return ready` 前、`@take_step` 的 `return` 前、`@poll_run`/`L_STATE_0` 的 `return 0` 前各补 `!state`；两版各 +3 行 |
| 2 | `184_pthread_spawn_join` | `c4617f07`（2026-11-21） | rosetta 删掉 `spawn_worker` 里对 vtable 函数指针的虚假解引用（bogus vtable deref，MemoryLeak trap 1012） | `worker_raw = *worker_fn` / `worker_safe = assume_safe worker_raw` 两行合并为 `worker_safe = assume_safe worker_fn`；两版各 -2/+1 行。`extern`/调用处的 `sa_pthread_join` js/c 早先已同步，本段无差异 |
| 3 | `402_bitcast_i32_f32` | `c0d9cacd` | 仅注释差异，代码逐字节同 | 头部注释块由 `KNOWN LLVM-BACKEND BUG ...` 改为 `DEF-12 (fixed) ...`；两版各 -4/+5 行，代码体零改动 |

`git diff --stat`：`6 files changed, 16 insertions(+), 10 deletions(-)`，即上表三处 × js/c 两版，无额外改动。

### 1.1 184 的 support 文件核对（以 c4617f07 改过的 rosetta 侧文件为准）

`c4617f07` 同时改动了三份文件：184 的 `main.sa`、其 `readme.md`、以及共享 support 文件 `demos/support/pthread_vtable_store/main.sa`。逐项核对：

- `demos/support/pthread_vtable_store/main.sa`（rosetta 侧共享 support，**一个字节未动**）：当前已处于 `c4617f07` 后的状态——`@extern sa_pthread_join(...)`、`joined = call @sa_pthread_join(...)`、`spawn_worker` 为 `worker_safe = assume_safe worker_fn`，无 `worker_raw = *worker_fn` 虚假解引用。与同步后的 184 `main.sa` 修复形态一致，**无需再改**。
- **`demos/js/` 与 `demos/c/` 下均不存在 `pthread_vtable_store` 目录或该 support 文件**（`find demos/js demos/c -type d -name pthread_vtable_store` 为空；js 侧只有 5 个 `support_*_probe` 目录，c 侧无 support 目录）。故无 js/c 副本需要同步，本段不存在 support 文件的拷贝动作。
- `readme.md` 仅 rosetta 侧 184 目录有（js/c 184 目录无该文件），且用户交代的同步面为 `main.sa` + support 文件，故未新增 `readme.md` 到 js/c。

## 2. 同步后逐字节断言（sha256）

对三个 demo 的 rosetta/js/c 三份 `main.sa` 取 sha256 并用 `cmp -s` 逐字节比对，**9 份文件归为 3 个完全相同的哈希**，断言全部 PASS：

| demo | sha256（rosetta = js = c，三份全同） | 字节 | cmp 断言 |
| --- | --- | ---: | --- |
| `09_async_await` | `c6a5b9ffbc59096cb4323e9238ffc381ea1d51980a4535e62ed06971a9d66e36` | 1753 | PASS |
| `184_pthread_spawn_join` | `099a130a0bdd98dec21e29302bfbb00e61ae31810338ca3f6b41b27836f84850` | 1622 | PASS |
| `402_bitcast_i32_f32` | `d43b157b6e1198a85740f50dca59f97ae90c55f92205481f6b6ff6a6f2ec95a6` | 704 | PASS |

新 blob 哈希与 rosetta 侧历史提交的对象哈希一致（`09`: `fb7e6c0b`、`184`: `c66fc2b1`、`402`: `da30cd27`），即三版逐字节同源。

## 3. 36 段同一口径复跑（6 项：三 demo × js/c）

口径完全沿用 36 段（`RESULT-ASM-HOST.md` §7，38b 同款）：`census_host814.verify_same_dir(rel, mode="all")` —— 取该 demo 目录下全部 `.sa`/`.sal`（`main.sa` 在前、`@import` 行去掉、每份定义只含一次），走同一条 asm-only emit → `as --64` → `ld -static` → run 链；缺失 `@import` 先于发射判 `INCOMPLETE_SOURCE`；出现 GAP/`SOURCE_DUP_DEF` 回退 `mode="entry"`（本段 6 项均未触发回退）。发射器为 `asm-host` 分支 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建的 `/tmp/asm_emit_host`（无 `.zig`/`.c` 源文件新于该二进制，未用 LLVM）。逐项脚本 `/tmp/38c_rerun.py`，原始记录 `/tmp/38c_rerun.json`（均不入库）。

### 3.1 主口径 S2（同目录联链）新判定

| 文件 | 新判定 | files | ms | rc/stdout |
| --- | --- | ---: | ---: | --- |
| `demos/js/09_async_await/main.sa` | **PASS** | 1 | 13.886 | run_rc=1 stdout='error\n' |
| `demos/c/09_async_await/main.sa` | **PASS** | 1 | 14.119 | run_rc=1 stdout='error\n' |
| `demos/js/184_pthread_spawn_join/main.sa` | **PASS** | 1 | 12.914 | run_rc=1 stdout='error\n' |
| `demos/c/184_pthread_spawn_join/main.sa` | **PASS** | 1 | 13.079 | run_rc=1 stdout='error\n' |
| `demos/js/402_bitcast_i32_f32/main.sa` | **PASS** | 1 | 13.313 | run_rc=0 stdout='402\n' |
| `demos/c/402_bitcast_i32_f32/main.sa` | **PASS** | 1 | 11.326 | run_rc=0 stdout='402\n' |

分布：**PASS 6 / STILL_HOST 0 / INCOMPLETE_SOURCE 0 / GAP 0**。按 36 段口径「链接并执行成功即 PASS」，`run_rc` 不影响 PASS 判定（38b §4 同口径：该段 8 项 rc=1、3 项 rc=-11 仍记 PASS）。

### 3.2 原判定对照与补充 S1（单文件 `link_one`）

从 `experiments/asm_exp/out_t5_link/scan_all_demos.json` 取同步前 S1 原判定；同步后重跑 S1 作为补充证据：

| 文件 | 同步前 S1 | 同步后 S1 | 同步前 S2（36 段 §7） |
| --- | --- | --- | --- |
| `js/09` | PASS_LINK | GAP_ASM（见下） | 不在 814 HOST 集 |
| `c/09` | PASS_LINK | GAP_ASM（见下） | 不在 814 HOST 集 |
| `js/184` | HOST（`pthread_spawn,sa_pthread_join,pthread_drop`） | PASS_LINK（rc=1 stdout='error\n'） | STILL_HOST（§7 行 326） |
| `c/184` | HOST（同上三符号） | PASS_LINK（rc=1 stdout='error\n'） | STILL_HOST（§7 行 4） |
| `js/402` | PASS_LINK | PASS_LINK（rc=0 stdout='402\n'） | 不在 814 HOST 集 |
| `c/402` | PASS_LINK | PASS_LINK（rc=0 stdout='402\n'） | 不在 814 HOST 集 |

184 的 S1 由 HOST 转 PASS_LINK：符号已在 asm 宿主运行时补齐（见 `RESULT-ASM-SYMBOLS.md` 的 `pthread_spawn/drop`、`sa_pthread_join` 簇），与 sync 后的源码一起链接通过；这与 36 段普查当时记录的 STILL_HOST 已不是同一时点。

**09 的 S1 GAP_ASM 是既有发射器缺陷，非本段同步引入**：同步后 js/c 的 09 在单文件口径下 `as` 报错，例如
`no such instruction: 'poll_run_async_await_point_1_l_async_await_pending_%state_id_Run_state:'`、
`invalid operands (*UND* and *UND* sections) for '%'`（源自 `EXPAND ASYNC_AWAIT_POINT` 展开出的含 `%` 标签）。
对**未改动的 rosetta 09 原文件**手工重跑同一 emit→as 链，得到**完全相同的 as 报错**，故该缺陷随 rosetta 领先形态本来就存在，不是把修复同步到 js/c 造成的。S2 口径下 `combined_source` 去掉 `@import` 行（含 `sa_std/libsa_async.sa`），该 demo 目录生成的 `.c814.s` 中不含 `ASYNC_AWAIT_POINT` 标签（`grep` 实测为空），因而 S2 的 emit/as/ld/run 走通并记 PASS —— 这是口径差异，已如实记录，不作推断性解释。

## 4. 09 泄漏形态是否随同步消失（实际读数，不推断）

以 `zig-out/bin/sa build-exe <src> -o /tmp/...`（输出全部落 `/tmp`，不污染树）实测，源文件为同步前后的 js/c 版 `09_async_await/main.sa`：

| 时点 | 版本 | build-exe rc | 实测读数 |
| --- | --- | ---: | --- |
| 同步前 | js/09 | 1 | `error[MemoryLeak]: live registers remain at function exit`，`trap_code=1012`，函数 `@poll_step(state: ptr) -> i32`，`register: state`、`state: Active`，源行 `return ready` |
| 同步前 | c/09 | 1 | 同上（同一 `MemoryLeak 1012` / `register: state` 形态） |
| 同步后 | js/09 | **0** | 二进制执行 `run rc=0 stdout=[2]` |
| 同步后 | c/09 | **0** | 二进制执行 `run rc=0 stdout=[2]` |
| 参考（未动） | rosetta/09 | 0 | `run rc=0 stdout=[2]` |

**结论（基于读数）**：09 的 js/c 两版泄漏形态 **随同步消失** —— 同步前 `build-exe` 因 `MemoryLeak 1012`（`state` 寄存器在函数出口仍 Active）拒收，同步后 `build-exe` rc=0、运行输出 `2`，与未改动的 rosetta 参考一致。普查口径（§3.1）本身不跑 verifier 的出口泄漏检查，故泄漏形态以 `build-exe` 实测为准；未作任何推断。

顺带记录 184 的实际读数（同一判定方式）：同步前 js/c 均 rc=1、`MemoryLeak 1012`、`@ffi_wrapper spawn_worker` 中 `register: worker_safe` Active；同步后 js/c 均 rc=0、`run rc=0 stdout=[5]`（rosetta 参考同为 `5`）。402 同步前后 js/c 均 rc=0、`stdout=[402]`（仅注释差异，行为不变）。

## 5. 提交范围

- 仅以下 6 个 `main.sa` 同步文件：`demos/{js,c}/{09_async_await,184_pthread_spawn_join,402_bitcast_i32_f32}/main.sa`。
- 本文件 `RESULT-ASM-ROSETTA-SYNC.md`。
- 临时复跑脚本/JSON（`/tmp/38c_rerun.py`、`/tmp/38c_rerun.json`）与 census 产物（`experiments/asm_exp/out_t5_link/`，被忽略）均不入库。
- 本地提交到 `asm-host`，不 push。
