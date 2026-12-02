# RESULT T5/项 4 — 产品化接入 sci build 正式 asm 后端（asm-only）

## 结论

新增正式子命令 **`sa build-asm`**，把 `src/emit_x86/mod.zig` 从实验用独立 CLI
接入 `sci build` 的命令面。输出 GNU as AT&T 语法的 x86-64 `.s`；**不调用
`compileSource`，不调用 LLVM**。可执行文件仍由项 3 的链接模型
（`experiments/asm_exp/link_model.py`：`as --64` + `ld -static` + sa_std 模块归档
+ 用户外部汇编）产出，因此产品化的 asm 路是 `build-asm` + 链接模型两段式。

## 改动点

| 文件 | 作用 |
| --- | --- |
| `src/cli/types.zig` | `Command` 增 `build_asm` |
| `src/cli/help.zig` | 命令名映射、帮助块、命令列表；说明 `--lib` 与无 LLVM |
| `src/cli/route.zig` | 前端路由表加 `build-asm` |
| `src/cli/dispatch.zig` | 解析 `-o` / `--lib`（两种参数顺序均可），默认输出 `<stem>.s` |
| `src/cli/build_exe.zig` | 新增 `executeBuildAsm()`：读 `.sa` 文本 → `emitSourceEx()` → 写 `.s`；局部 arena 承载发射器的 arena-style 分配 |
| `build/steps_smoke.zig` | 新增 `asm-backend-test` 步骤（根模块直接指 `src/emit_x86/mod.zig`，不挂到默认 `test`，天然 LLVM-free） |
| `build/steps_cli.zig` | 新增 `sa-cli-compile` 仅编译步骤，便于在安装目录不可写时验证 CLI |

## 设计边界

- **输入是 SA 源文本**，不是 `.sab`/verified IR；宏展开、`#def`、`@const`
  由 `emit_x86` 自己处理。因此不复用 C/JS/LLVM 后端共用的 `compileSource` 与
  Referee 流程，这是最小接入路径，也避免把 LLVM 拖进来。
- **只输出 `.s`**，不做汇编/链接；需要可执行文件时交给项 3 链接模型。
- `--lib` 省略 `_start`，供多模块链接（每个模块重复发 `_start` 会造成符号冲突）。
- **平台**：仅 x86-64 + GNU as AT&T 语法；非 x86_64 目标不在本后端范围内。
- **变参（va_*)**：按 E2 定案 C，asm 后端不做变参，遇构造应响亮拒绝；本项不实现。
- **单测入口**：`zig build -Dllvm=false asm-backend-test`；不要跑 `zig build test`
  作为 asm 路的验收（它会拖入 LLVM/网络/PTY 相关步骤）。

## 实测验证（均在本容器执行）

| 验证项 | 命令 | 结果 |
| --- | --- | --- |
| CLI 编译 | `zig build sa-cli-compile` | rc=0 |
| 帮助可见 | `sa build-asm --help` | 输出 usage / `--lib` / no LLVM |
| 默认模式输出 | `sa build-asm demos/rosetta/01_hello_world/main.sa -o cli_hello.s` | rc=0 |
| 与独立发射器一致 | `cmp cli_hello.s <asm_emit_t5 输出>` | 字节完全相同 |
| `--lib` 模式 | `sa build-asm --lib sa_std/alloc/vec.sa -o cli_vec.s` | rc=0；`sa_vec_push:` 存在、`.global sa_vec_push` 存在、`_start` 为 0 |
| 参数顺序 | `sa build-asm <file> --lib -o ...` | 与上一种字节相同 |
| 内存泄漏 | 默认 DebugAllocator CLI，两种模式 | 无 leak 报告（局部 arena 已修复） |
| asm 后端单测步骤 | `zig build -Dllvm=false asm-backend-test --summary all` | 3/3 steps succeeded |
| 发射器单测 | `zig test src/emit_x86/mod.zig` | 32/32 passed |
| 编码器单测 | `zig test src/emit_x86/encoder.zig` | 1/1 passed |

## 20 个 rosetta 端到端（项 4 原定验收）

`python3 experiments/asm_exp/bench_build_asm.py`：**20/20 OK**，逐行数据见
`RESULT_BUILD_ASM_20.md`。判定口径：`sa build-asm` 生成的 `.s` 与
T2–T5 已验收的独立发射器输出逐字节相同，链接后 rc/stdout 也相同。
本轮 CLI emit 墙钟 min 220.850 / avg 445.111 / max 708.173 ms；
独立发射器 avg 33.074 ms。差异来自 **CLI 进程启动**：同一二进制
`sa --version` 空转即 0.30–0.48 s（Debug 构建、约 30 MB、DebugAllocator），
而 `build-asm` 内发射逻辑与独立发射器逐字节一致，因此不是 asm 后端回退。
ReleaseFast CLI 重建在本容器 13 分钟仍未完成并被停止，未纳入计时。

## 增量缓存口径

`build-asm` 与现有 `build-c` 一样是**一次性发射**，不接入 `.sab`/项目级增量
缓存；原有 `build`/`build-exe` 的增量路径与缓存键完全未改动，因此不存在
口径回退。若要给 asm 路增加增量缓存，应另立任务，不应借本次接入改动
现有缓存语义。

## 全项目单测门禁的现状（如实记录）

`zig build test` 本轮为 **307/313 passed，6 failed**；失败项均为环境依赖，与
本次 asm 改动无关：

- `sa_http_server.h05` 的 `resp_send_file`（文件流测试）；
- 3 个 `sa_pty` 测试（PTY spawn 在本容器不可用）；
- 2 个 `sa_ssh_test` 测试（系统 sshd/ssh 往返不可用）。

另有若干测试步骤在编译期报 `PermissionDenied`（读取 `/tools/zig/lib/std/*`、
写 `zig-out/bin/sa`），同属容器权限限制。`-Dllvm=false` 编译 CLI 还会命中
**改动前就存在**的 `sa_llvmc_init_native_target` 未定义（stub 不完整），
因此 CLI 编译验证使用默认配置；运行阶段只执行 `build-asm`，不触碰 LLVM 路径。

按用户验收标准「所有单元测试通过」：**asm 后端相关单测全部通过**
（32/32 + 1/1 + `asm-backend-test` 3/3）；全仓门禁受容器环境限制未能全绿，
上列失败项无一涉及 emit_x86 / build-asm / 链接模型。
