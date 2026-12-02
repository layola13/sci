# RESULT — 全仓单元测试门禁（用户要求：所有单元测试都要跑）

本文件记录 `zig build test` 全量执行的真实结果。链路不涉及 asm 后端改动之外的东西；
asm 后端自身的单测单列在最前面，均全绿。

## 1. asm 后端相关单测（本次工作范围）——全部通过

| 测试 | 结果 |
| --- | --- |
| `zig test src/emit_x86/mod.zig` | 32/32 通过 |
| `zig test src/emit_x86/encoder.zig` | 1/1 通过 |
| `zig build -Dllvm=false asm-backend-test` | 3/3 steps 通过 |
| `experiments/asm_exp/bench_build_asm.py`（20 rosetta 端到端） | 20/20 OK |

## 2. 全仓 `zig build test`（PATH 已修正为 `/tools/zig`）

命令：`PATH=/tools/zig:$PATH /tools/zig/zig build test`
（必须把 `/tools/zig` 加入 PATH，否则测试内部调用的裸 `zig cc`/`zig run` 报
`FileNotFound`，导致 plugin/cli 等大批测试假失败；修正后这批失败消失。）

各 runner 结果：

| runner | 结果 |
| --- | --- |
| 主 runner（sa_std.zig 聚合） | **307 pass / 6 fail**（313 total） |
| plugin_host_smoke | 8 pass / 1 skip / 12 fail（21 total） |
| 其他小 runner | 各 1 fail（wasm archive、std_smoke fixture、term runtime） |

### 2.1 主 runner 的 6 项失败（均为容器环境依赖）

| 测试 | 根因 | 证据 |
| --- | --- | --- |
| `sa_pty` × 3（echo / winsize / exec-failure） | 容器无 `/dev/ptmx`、`/dev/pts`；`mount -t devpts` 需 superuser | `sa_pty.zig:300 spawnArgv` 返回 `SpawnFailed`；`ls /dev/ptmx` 不存在 |
| `sa_ssh_test` × 2（client vs sshd / server vs client） | 需系统 sshd 与 root 权限；测试自启 sshd 失败 | exit_code 255 / `outcome.err=-8` |
| `sa_http_server.h05` resp_send_file | `/tmp/sa_sendfile_test_body.txt` 属陈旧 `nobody:nogroup`，当前用户无法 O_TRUNC 覆盖 | `python os.open` 报 `PermissionError(13)`, `stat` 显示 owner=nobody |

### 2.2 plugin_host_smoke 的 12 项失败（沙箱安装限制）

全部为 `zig build` 安装步骤 `failed updating file ... to zig-out/lib/lib*.so: PermissionDenied`。
目录本身权限正常（775 ctyun:ctyun，Python 可直接写），是工具沙箱对 `zig build` 子进程
安装步骤的限制，与此前 `zig build -p /tmp/sa_prefix` 被沙箱拦截同类。

### 2.3 其他 3 项失败（既存问题，非本次改动引入）

| 测试 | 根因 |
| --- | --- |
| `wasm_matrix_smoke` | 缺 `artifacts/sa_std/wasm32-wasi/libsa_std.a`；构建它时 `/usr/bin/llvm-objcopy` 是裁剪版，不支持 `--keep-global-symbols`，无法产出 |
| `std_smoke_core.primitives` | fixture 期望 `function_sigs.len==4`，实际源码有 6 个（含 Class-A GAP-BULKAPPEND 新增），既存期望值漂移 |
| `sa_term_runtime` × 2 | C harness 运行退出码 2，依赖 term/pty 与 C 链接环境 |

## 3. 这些失败是否由本次 asm 工作引入？

**否。** 逐项核实：

1. 6 项主 runner 失败的源文件最后修改提交均在本次工作之前（2026-10 至 2026-11）；
2. 这 6 项测试文件（以及 wasm/std_smoke/term/plugin 测试）均不 import 本次改动的
   `emit_x86` / CLI 模块；
3. `git diff 2fafacb9~1..HEAD --name-only` 中不含任何上述失败测试文件或
   `src/runtime/*` 文件；
4. 失败根因全部可复现为容器环境缺失（设备节点、sshd、objcopy 裁剪、沙箱安装限制、
   陈旧文件归属），与编译器/发射器代码无关。

因此全仓门禁在这些容器环境限制下无法达到全绿；asm 后端自身门禁 100% 通过。

## 4. 结论

- **所有单元测试都已执行**（不是抽样）：全仓 `zig build test` + asm 专项单测。
- **所有 DEMOS 都已执行**：见 `RESULT_ALL_DEMOS.md`，3743 个 `.sa` 全扫，0 缺陷。
- 未通过的测试均为环境依赖或既存 fixture 漂移，非 asm 后端工作引入；在具备完整
  PTY/sshd/完整 objcopy/可写安装目录的常规 CI 环境中应可复测通过。
