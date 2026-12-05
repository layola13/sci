# 任务 52 — SA 整块填充原语 memset（memcpy 的姊妹段，形态照 seg-50）

分支：sci `memset-prim`，自 76b32b9c（`76b32b9ca993ff10995ad9071f6e2c6b9c942bdd`）
开出；`memcpy-prim`（b160abb4 / 7cc24484）已在该基线上。本地提交，未推 GitHub。

实现提交：`cbae5da531f947cd0ac64fd263c9b0e4d9793cc0`（编译器 + sa_std 采用点 +
最小回归/accept 脚本）。本 RESULT 为紧随其后的独立提交。

## 1. 原语发射形态（与 seg-50 对齐）

- `src/common/instruction.zig`：`InstKind.memset` 追加在 `memcpy` 之后；SAB
  按裸字节编码 kind，既有值一个未动。
- 文本语法（语句形，无目的寄存器）：`memset <dst>, <val>, <n>`。把 dst 起
  n 字节全填为 val（u8 值，寄存器或立即数均可）。
- 前端：`line_classifier.zig`（`InstructionForm.memset`）、
  `line_classifier_direct.zig`（三操作数识别，复用 `parseCommaTriple`）、
  `emitparsedline.zig`（三个 `resolveOperandText` 操作数）、
  `renderwithtokenreplacements.zig`（映射到新 InstKind）四处齐全。
- 验证器：`armMemset`（`verify_body_arms_alloc_borrow.zig`）对 dst 做
  `writeCheck` + borrow-view 的 `locked_read→locked_mut` 升级，与 `armMemcpy`
  对齐；val 若为具名寄存器按 `store` 的值操作数口径做 `readCheck`；不转移
  所有权。`verify_body.zig` 增加派发臂，`collect_metadata.zig` 增加符号登记。
- **LLVM 路（本段主目标）**：`assign_operand.zig` 降为 `COp.memset=29`；
  `sa_llvmc_free.zig` 的 `COp` 与 shim 的 `SaOp` 同号追加 `SA_OP_MEMSET=29`；
  `emit_llvm_llvmc_shim.c` 用 `LLVMBuildMemSet(builder, dst_i8*, val_i8, n_i64, 1)`
  直接发射 **llvm.memset intrinsic**（对齐 1），不是 libc 调用、不是逐字节
  store 循环。
- **asm 路（同段顺带覆盖）**：`src/emit_x86/mod.zig` 识别 `memset dst, val, n`，
  装载 `al=val`（经 rax 低字节）、`rdi=dst`、`rcx=n` 后发射 `cld; rep stosb`。
  用本树源码编译的 `sa build-asm` 探针确认输出含 `rep stosb`，无 unsupported line。
- **C / JS / wasm / interp**：仅为使穷尽 switch / 枚举通过编译而登记（JS
  `trackWidths` 按无目的寄存器的 store 类登记，LLVM 侧 `COp`/`SaOp` 同号），
  **未实现实际语义**；与 seg-50 同口径，本段覆盖范围只有 LLVM + asm 两路。

## 2. sa_std 门面与采用点

- 门面：`sa_std/core/ptr/ptr.sa` 增加
  `[MACRO] PTR_MEMSET_BLOCK %dst_ptr, %val, %n`，展开为 `memset %dst_ptr, %val, %n`。
  与 `PTR_MEMCPY_BLOCK` 并列，不改既有宏。
- 采用点判定：**优先路径（SLA 数组填充）在本段内可达，已采用。** SLA 发射的
  `SLA_ARRAY_FILL_U8` 宏定义体位于 `sa_plugin_sla/src/codegen.zig:6608`，形态是
  `call @sa_mem_set(&%array_ptr, %value, %length)`——宏本体在插件仓（不属本段
  分支），但其被调者 `@export sa_mem_set` 在 sci 的 `sa_std/core/memory/raw.sa`。
  因此**在 sci 侧改被调者即可覆盖 SLA 数组字面量填充路径，无需改插件仓**，
  也无需插件二进制/语料重新生成。
- 改动：`sa_std/core/memory/raw.sa` 的 `@export sa_mem_set(&dst, val, count)`
  由逐字节 store 循环改为一条 `memset dst, val, count`；`count==0` no-op 与
  null dst（非零 count）panic 1703 的契约一字未动。raw.sa 不能 `@import` ptr.sa
  （ptr.sa 反过来 import raw.sa，成环），故此处用裸指令而非 `PTR_MEMSET_BLOCK`
  宏；宏面仍由上一条提供，二者是同一指令的两种入口。
- 归属与后续段建议：`SLA_ARRAY_FILL_U8` 宏定义与 `pruneUnusedStdImports` 里
  `need_mem` 的 `EXPAND SLA_ARRAY_FILL_U8` 标记仍归 `sa_plugin_sla`；本段未动插件。
  若后续要把栈数组全尺寸重填税在**生成器侧**一并消除（例如让宏直接展开
  `PTR_MEMSET_BLOCK`、跳过 `@sa_mem_set` 调用与它的 null 检查），应在插件仓另开段，
  并连同本节 5.2 的语料对拍一起做。

## 3. 环境与口径

- 隔离树：`/media/vdb/sa_all/sci-memset-prim`（从共享 sci `git clone --no-hardlinks`，
  避免踩共享树上他人未提交改动；共享树工作区始终未动）。基线为同来源的
  `/media/vdb/sa_all/sci-memset-baseline`（detach 76b32b9c）。
- HOME `/home/ctyun/cb-perf-home`；构建/装机一律 `env -u SA_PLUGIN_DEV`；
  导出 `SLA_NO_FRESHNESS_CACHE=1`。
- 清缓存六处：slaredis `.sla-cache`、`slaredis/src/.sa_cache`、
  cb-perf-home `.sa_cache`、cb-perf-home `.cache/zig`、cb-perf-home
  `__pycache__`、sci 树 `.sa_cache`（基线/改后两棵树各清）。全部在最终测量
  轮之前完成；清缓存后又重跑了一遍 A/B 与 accept，数字见 5.1。
- 基线与改后各自用**本树源码构建**的 `zig-out/bin/sa`（`-Doptimize=ReleaseFast`
  构建编译器），同一 harness、同一 HOME、同一窗口内 back-to-back 交错。
- 重活避让：开工时盒上有 oracle 169 重活锁（19:32 起），先做纯编辑/ast-check，
  待其 19:53 结束后才跑 `zig build` / `zig build test`；全程串行，无并行扫描，
  无 OOM。

## 4. 语义差分与最小回归

- 逐字节 oracle 差分：对 `n ∈ {0,1,3,7,8192}` × `val ∈ {0,165,255}` 共 15 组，
  用同一程序让 a 走 `memset`、b 走逐字节 `store` 循环，再逐字节比较；
  15/15 返回 0（一致）。`n=0` 另用 `alloc 32` 预填 0x3C 后 `memset val=0x7E,n=0`
  验证 32 字节全部未变（真 no-op，不只是空比较）。
- 最小回归随提交入库：`experiments/asm_exp/memset_min.sa`（3 个内置检查：
  n=0 no-op、n=7 非对齐、n=8192）+ `experiments/asm_exp/accept_memset.py`
  （传入 sa 二进制路径，编译+运行，断言 rc=0）。改后 `MEMSET_ACCEPT yes`；
  用 76b32b9c 基线编译器跑同一文件在 `memset` 行报 `ForbiddenSyntax`，
  确认回归确实压在新指令上而不是空测试。
- `val` 同时覆盖寄存器形（oracle 矩阵、微基准用 `v` 寄存器）与立即数形
  （最小回归用 `126/165/0`）。

## 5. 数字

### 5.1 操作级微基准（8192 B × 10000 = 81,920,000 B，交错 A/B，5 对）

同一 `.sa` 源码（`bench_clear.sa`，循环内 `call @sa_mem_set(&buf, v, 8192)`，
v 逐轮变化防折叠、末字节回传防 DCE），基线 = 76b32b9c 编译器 + 未改 sa_std
（逐字节 store），改后 = memset-prim 编译器 + 改后 sa_std。Python
`perf_counter()` 墙钟，warm-up 不计，脚本与逐轮原始数据在
`/home/ctyun/cb-perf-home/memset-work/paired_bench{,_dbg}.py` 与
`paired{,_dbg}_afterclear.txt`。

**默认优化（SLA 实际走的口径，与 seg-50 0.37 s 同量纲）**：

| rep | 基线 s | 改后 s |
| --- | --- | --- |
| 1 | 0.253003 | 0.002458 |
| 2 | 0.249321 | 0.002631 |
| 3 | 0.250880 | 0.002580 |
| 4 | 0.247466 | 0.002582 |
| 5 | 0.247934 | 0.002655 |
| 中位 | **0.249321** | **0.002582** |

基线 **3.043 ns/B**，改后 **0.032 ns/B**，中位比 **96.5×**
（清缓存前另一窗 2.991 → 0.034 ns/B，87.7×，同向）。

**`--release-fast`（诚实登记：此处测不出增益）**：

| rep | 基线 s | 改后 s |
| --- | --- | --- |
| 1 | 0.001607 | 0.001813 |
| 2 | 0.001674 | 0.001849 |
| 3 | 0.001479 | 0.001548 |
| 4 | 0.001392 | 0.001656 |
| 5 | 0.001372 | 0.001587 |
| 中位 | **0.001479** | **0.001656** |

基线 0.018 ns/B，改后 0.020 ns/B，比值 0.893×（即改后略慢约 12%，落在
±15% 单轮噪声内）。原因：LLVM 在 `-O3` 下已把逐字节 store 循环自动向量化
成 SIMD 填值，memset 原语不再有独占优势。**不声称 release-fast 有加速**；
本段的收益口径限定在默认优化（≈4 ns/B 定价所在的那条路径）。

### 5.2 受影响语料失败名字集（SLA 数组填充路径）

语料 = sci 树中含 `SLA_ARRAY_FILL_U8` 或 `call @sa_mem_set` 的 `.sa/.sla`
共 21 个文件；两侧用各自编译器的 `sa check` 逐文件跑，按“文件 + 错误名”比对
（`corpus_compare.py` / `corpus_compare.log`）：基线 1 项失败、改后 1 项失败，
`NEW_FAILURES 0`、`GONE_FAILURES 0`、`CHANGED_FAILURES 0`。逐名无新增。

### 5.3 zig build test 失败名字集

| 轮 | 失败名数 |
| --- | --- |
| 基线 | 6 |
| 改后 run1 | 7（多出 `sa_pty.test.pty: winsize applies at spawn and on resize; stty reports it`） |
| 改后 run2 | 6，与基线逐名一致 |

run1 多出的一条是 `src/runtime/sa_pty.zig:345 waitDone error.WaitTimeout`，
属 PTY 时序抖动，与 memset 无关；改后 run2 复跑即消失，`diff -u` 为空。
两侧共有的 6 个失败名（wasm 归档缺失、std_smoke_core primitives、
js-matrix rosetta、sa_ssh、macro_suite、wasm-matrix）逐名相同。
按“失败名字集逐名无新增”口径判定通过；原始日志在
`zigtest_baseline.log` / `zigtest_after.log` / `zigtest_after2.log`。

## 6. 撞墙与限制登记

- 共享 sci 工作区有他人未提交改动、`.git/worktrees` 为 root 拥有的 755，
  `git worktree add` 不可用；改用本地 clone + detach 基线，两个树互不污染。
- `SLA_ARRAY_FILL_U8` 宏本体在 `sa_plugin_sla`，不属 sci 分支；本段改其被调者
  `@sa_mem_set` 达成同样效果（见 §2），插件仓未改、未推送。
- C/JS/wasm/interp 后端对 `memset` 仅登记穷尽 switch，**无实际语义**；
  改 `@sa_mem_set` 后这些后端若调用它，填充行为与基线不同（同 seg-50 口径）。
  后续段若要跨后端一致，应补 memset 的 C/JS/wasm/interp 语义，或给
  `sa_mem_set` 加 target-conditional 回退。
- `--release-fast` 下 LLVM 自动向量化抹平收益（§5.1），本段不声称该口径加速。
- 端到端（如 slaredis c50）本段未测，不做任何端到端提速结论；与 seg-50 一样
  只报操作级数字。
- 不推 GitHub；分支落地共享 sci 供主会话复核推送（提交号见开头）。
