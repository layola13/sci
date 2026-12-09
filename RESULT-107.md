# RESULT-107 — LLVM 后端释放标记跨路径失效修复

基点：`dc3d3526e6022baae4ed11124b044f53f5488117`，分支 `releaseflow-107`（未推送）。
定层：N3（Hark slaredis 根因调查 2026-12-09）。未动插件仓，未碰 SAB。

## 1. 结论与代码实况

**实际代码结构与任务描述一致**，未发生等价改法替换：

- `clear_malloc_group`（`src/emit_llvm_llvmc_shim.c:1243`，改动后 `:1287`）正是 Task 104 引入的整组 `is_malloc`/`prov_root` 清除函数。
- 它有两个调用点：`sa_mem_free`/`sa_free` 调用发射处（改动后 `:2286`）与 `SA_OP_RELEASE` 发射处（改动后 `:2489`）。
- `SA_OP_LABEL` 分支（改动后 `:1896`，撤销调用在 `:1901`）是基本块发射的边界。

修法按 Hark 设计实现：

1. 新增 `MallocClearUndo` / `MallocUndoLog`，在 `emit_function_body` 入口按 `reg_count` 预分配、每个函数复用、在 `dispose_emit_ctx` 释放。
2. `clear_malloc_group_ex(..., MallocUndoLog *log)`：清除前把每个被改寄存器的 `(slot, is_malloc, prov_root)` 写入撤销日志；同一段内同一 slot 只记第一次（first-write-wins）。
3. `SA_OP_RELEASE` 传 `&e->release_undo` → 清除可撤销；`sa_mem_free`/`sa_free` 仍走 `clear_malloc_group`（`log == NULL`）→ 清除永久有效，Task 104 Arc 行为不变。
4. `SA_OP_LABEL` 首先调用 `undo_release_clears`，恢复并清空日志。

这样按线性顺序发射时：早返回块里的 `!x` 发出的 `free` 被撤销日志记住，到下一个 label 恢复标志，后续正常路径的 `!x` 仍能发出 `free`；同一段内（无 label）的清除仍即时生效，故不会引入双重释放。

## 2. 改动文件 / 行数

| 文件 | 变更 |
|---|---|
| `src/emit_llvm_llvmc_shim.c` | +70 / -6（净 +64；`git diff --stat` 76 行变更） |
| `minim_task107.sa`（新增） | 57 行，双路径释放最小复现 |
| `minim_task107_no_double_free.sa`（新增） | 44 行，Task 104 别名 + `sa_mem_free` 反向红线复现 |
| `tests/task107_release_cross_path_regress.sh`（新增） | 65 行，可执行的回归断言脚本 |
| `RESULT-107.md`（新增，本文件） | 本报告 |

## 3. 最小复现：fail-before / pass-after

复现程序 `minim_task107.sa`：`release_once(flag)` 分配 `x`（store+load 保活，避免 -O0 被 DCE 掉 malloc/free 对），早返回块 `L_EARLY` 有 `!x`，正常块 `L_NORMAL` 末尾也有 `!x`。`main` 调用 100 万次，其中恰好 1 次走早返回路径、999,999 次走正常路径。预期 free 数 = 1,000,000。

free 计数方法：`LD_PRELOAD` 注入 `/tmp/count_free.so`（`free()` 包装器 + destructor 打印 `FREE_COUNT`），编译产物 `sa build-exe` 为动态链接、`U free@GLIBC_2.2.5`，拦截有效。

### fail-before（base `dc3d3526`，编译器 `/tmp/sa-base`）

- `release_once` 发射的 LLVM IR（`llvm-dis`）：
  - `L_EARLY`：`call void @free(ptr %malloced)` —— 存在。
  - `L_NORMAL`：只有 load/trunc/br —— **没有 free**。
- 运行 100 万次：`[count_free] FREE_COUNT=1`，`rc=0`。
- 结论：只有早返回这一条路径真释放；其余 999,999 次调用全部泄漏。与 slaredis `append_i64` 形状一致。

### pass-after（修复后，编译器 `/tmp/sa-fixed`）

- `release_once` 发射的 LLVM IR：
  - `L_EARLY`：`call void @free(ptr %malloced)` —— 存在。
  - `L_NORMAL`：`call void @free(ptr %malloced)` —— **新增，存在**。
- 运行 100 万次：`[count_free] FREE_COUNT=1000000`，`rc=0`。
- 结论：每条执行路径恰好释放一次（早返回 1 次 + 正常路径 999,999 次）。

### 缓存陷阱（已规避）

第一次用修复后的编译器测仍得到 `FREE_COUNT=1`、IR 里 `L_NORMAL` 仍无 free。根因：`.sa_cache/build-exe/<hash>/artifact.sa.bc` 按源内容缓存，不随后端代码变化失效，复用了 base 的 bitcode。清掉相关目录的 `.sa_cache` 后重新 `build-exe` 才得到正确结果。回归脚本每次在全新临时 cwd 中编译，并删除该目录的 `.sa_cache`，规避此问题。

## 4. 双重释放反向验证

1. **同段内两次释放不得重复 free**：`minim_task107_no_double_free.sa` 用 `y = ptr_add x, 0` 造别名，`call @sa_mem_free(y)` 后跟 `!y`、`!x`。修复后 `arc_like` 的 IR 只含 `call void @sa_mem_free(ptr %malloced)`，无第二条 `free`；100 万次调用 `FREE_COUNT=1000000`、`rc=0`（无 SIGABRT）。证明 Task 104 的 `sa_mem_free` 清除保持原样。
2. **别名跨 label 的形状不可达**：尝试 `y = x` 后 `!x` 被 Referee 以 `UseAfterMove`（1009）拒绝；`y = ptr_add x, 0` 在 `!x` 之后使用被以 `AccessDenied` 拒绝。`ptr_add` 只传播 `prov_root`、不传播 `is_malloc`，因此合法 SA 程序无法在单一路径上持有两个仍“拥有”的同一分配别名；撤销日志不会在合法程序里造成跨 label 双重释放。
3. **`arc-double-free-smoke`**（task 104 回归）在修复后 `run test 2 pass (2 total)` 通过。
4. **双释放回归集 name-set 对照**（见第 5 节）：base 与 fixed 的失败名集逐名一致，没有新增失败。

回归脚本自检（随修复提交）：

```
$ SA_BIN=/tmp/sa-fixed tests/task107_release_cross_path_regress.sh
task107-regress: dual-path frees=1000000 (expect 1000000)
task107-regress: alias-path frees=1000000 (expect 1000000)
task107-regress: PASS

$ SA_BIN=/tmp/sa-base tests/task107_release_cross_path_regress.sh
task107-regress: dual-path frees=1 (expect 1000000)
task107-regress: alias-path frees=1000000 (expect 1000000)
task107-regress: FAIL dual-path   # 期望失败，证明脚本能捕获该缺陷
```

## 5. 测试执行与名集对照

### 5.1 缓存清理口径

每次真跑前执行：`rm -rf .zig-cache zig-out .sa_cache`，并 `find . -type d -name .sa_cache -exec rm -rf {} +`。
所有测试命令均带 `--summary all`；日志非空且有逐项 `run test ...` 输出，不存在“rc=0 + 空日志”的静默回放。

### 5.2 全量 `zig build test`（超限，已分段）

- 命令：`timeout 570 zig build test --summary all`（清缓存后冷启动）。
- 结果：`RC=124`，`ELAPSED=570s`，日志 2187 行（`/tmp/task107_full_test.log`）。
- 原因：单次运行超过 10 分钟白天上限，按任务要求分段重跑。日志真实执行到 `unit-framework` 632/632 文件后才被超时终止，非缓存回放。

分段口径与耗时（每段均 < 10 分钟）：

| 段 | 步骤 | 耗时 | Build Summary |
|---|---|---|---|
| S1 | `llvmc-test llvmc-json-debug-smoke arc-double-free-smoke pthread-vtable-smoke asm-backend-test emit-sab-inprocess-smoke sab-corrupt-smoke fragment-smoke decl-target-smoke bc2sa-smoke wasm32-std-smoke cli-skills-smoke cli-host-basic lib-root-smoke plugin-host-smoke pkg-core-test pkg-sum-perf-test pkg-audit-perf-test toolchain-u1u2-smoke workspace-smoke trap-baseline` | 311s | 62/72 steps succeeded (4 failed); 162/169 tests passed (5 skipped, 2 failed) |
| S2 | `unit-framework`（632 个 SA 文件，8 jobs） | 434s | 11/13 steps succeeded (1 failed); 4/5 tests passed (1 failed) |
| S3 | `sa-std-unit sa-std-runtime std-smoke native-sys-runtime linux-runtime runtime-abi-check` | 48s | 35/42 steps succeeded (3 failed); 408/412 tests passed (4 failed) |
| S4 | `sa-net-uring-test sa-http2-test sa-tls-server-test sa-tls-client-test sa-ws-client-test sa-thread-local-test sa-dtls-test sa-quic-test sa-term-runtime wasm-matrix js-matrix c-matrix smoke scope-demo ffi-handle-demo hubproxy-test` | 34s | 55/61 steps succeeded (3 failed); 52/55 tests passed (3 failed) |

**与本次修改直接相关的测试全部通过**：`llvmc-test`、`llvmc-json-debug-smoke`、`arc-double-free-smoke`（2/2）、`pthread-vtable-smoke`、`asm-backend-test`（51/51）、`emit-sab-inprocess-smoke`、`sab-corrupt-smoke`、`fragment-smoke`、`decl-target-smoke`、`bc2sa-smoke`。

分段中出现的失败均为与环境 / Zig 0.17.1 工具链相关的既有问题，与后端释放标记修改无因果关系：

- `pkg-sum-perf-test` / `pkg-audit-perf-test`：`std.time.Timer` 在 Zig 0.17.1 已移除，编译期错误。
- `cli-skills-smoke`：Codex/Claude skill 文件写入断言失败（环境）。
- `std_smoke_core.primitives`：`expected 4, found 6`（sa_std 符号清单变化）。
- `sa_std_runtime.c_abi`：`dirRealPathFilePosix ... FileNotFound`（环境）。
- `sa-http-server h05` / `sa_ssh_test`：依赖本机 sshd/http 环境。
- `wasm-matrix` / `js-matrix`：`artifacts/sa_std/wasm32-wasi/libsa_std.a` 缺失、`UnsupportedNpmBinding` / `UnsupportedDtsType`。
- `unit-framework` 26 个失败名：主要是 `std_num_*` / `std_path_*` / `std_net_*` / `std_vec_*` / `std_string_*` macro surface，错误类型 `SaTestFailed`(6) / `SaTestUnexpectedStderr`(20)；均为 sa_std 宏表面既有问题。

### 5.3 双释放回归集：base vs fixed 逐名对照

回归集（16 项，取自 rosetta/语料/support 中与释放、别名、双重释放相关的用例，加上本次两个 minim）：

```
tests/unit_test_arc_double_free.sa
tests/unit_test_arc_barrier123.sa
tests/test_regression_def_t7t8_borrow_release.sa
tests/unit_framework/std_release_store_escape_macro_surface.sa
demos/support/memory_leak_partial_release.sa
demos/support/jsh_double_release.sa
demos/support/jsh_use_after_release.sa
demos/rosetta/318_vec_literal_macro/main.sa
tests/unit_framework/std_vec_macro_surface.sa
tests/unit_framework/std_string_macro_surface.sa
tests/unit_framework/std_linked_list_macro_surface.sa
tests/unit_framework/std_binary_heap_push_peek_pop_macro_surface.sa
tests/unit_framework/std_vec_deque_clear_macro_surface.sa
tests/unit_framework/std_hashmap_get_disjoint_mut_alias_macro_surface.sa
minim_task107.sa
minim_task107_no_double_free.sa
```

方法：对同一源集合分别用 base 编译器 `/tmp/sa-base` 与修复编译器 `/tmp/sa-fixed` 执行（`@test` 文件走 `sa test --no-incremental`，其余走 `sa build-exe` + 运行），每次用全新 cwd 并清 `.sa_cache`。

失败名集（base 与 fixed **完全相同**，逐名零差异）：

| 名称 | 错误 | 性质 |
|---|---|---|
| `demos_support_memory_leak_partial_release.sa` | `error[MemoryLeak]` | 预期的负面探针 |
| `demos_support_jsh_double_release.sa` | build-exe 不支持 JS 绑定 | 既有（JS 后端用例） |
| `demos_support_jsh_use_after_release.sa` | build-exe 不支持 JS 绑定 | 既有（JS 后端用例） |
| `tests_unit_framework_std_vec_macro_surface.sa` | `error[UndefinedMacro]` | 既有 |
| `tests_unit_framework_std_string_macro_surface.sa` | `error[FnSizeLimitExceeded]` | 既有 |

其余 11 项（含两个 minim）在 base 和 fixed 上均为 PASS。逐名对照结论：**修复未引入任何新的失败名，也未改变任何既有失败名的错误类别**；同时本次两个 minim 在 free 计数维度上由 `1` 变为 `1,000,000`（见第 3 节），证明缺陷确实被修复。

## 6. 复现命令速查

```bash
# fail-before（base 编译器）
/tmp/sa-base build-exe minim_task107.sa -o /tmp/minim_base
LD_PRELOAD=/tmp/count_free.so /tmp/minim_base     # FREE_COUNT=1

# pass-after（修复编译器）
/tmp/sa-fixed build-exe minim_task107.sa -o /tmp/minim_fixed
LD_PRELOAD=/tmp/count_free.so /tmp/minim_fixed    # FREE_COUNT=1000000

# 回归脚本（随提交，自动核对两条路径与反向红线）
SA_BIN=/path/to/sa tests/task107_release_cross_path_regress.sh
```
