# 任务 52 — asm 路末段组装/链接支持 zig cc（参数选择）

分支：`zigcc-asm`（自 `b160abb4` / memcpy-prim 开出）。实现提交：
`19cb1de06b53be91e685a1e44311810d2795db2c`（本 RESULT 由紧随其后的一次提交写入）。
按主会话 2026-12-05 新规，本段只写代码：未跑测试套件、基准、长构建与全量验证。

## 第 0 步：现行 asm 路定层（源码实证，非印象）

| 环节 | 负责任置 | 实际动作 |
| --- | --- | --- |
| `.sa` → `.s` | `src/cli/build_exe.zig:546` `executeBuildAsm()` | 直接读 SA 源文本交给 `src/emit_x86/mod.zig:1435` `emitSourceEx()`，输出 GNU as AT&T `.s`；**不调用 `compileSource`，不碰 LLVM**。仅写文件，不派生任何子进程。 |
| CLI 命令面 | `src/cli/types.zig:30` `Command.build_asm`、`src/cli/route.zig:45`、`src/cli/dispatch.zig:586` | `sa build-asm <file> [-o out.s] [--lib]`，默认输出 `<stem>.s`；`--lib` 省略 `_start`。 |
| `.s` → 可执行文件 | `experiments/asm_exp/link_model.py:795` `link_one()` / `:784` `do_link()` | **不在 `sa` 二进制里**。外部 Python 驱动：先 `as --64 -o x.o x.s`（`:808`），再 `ld -static -o exe entry_stub.o sa_std_runtime.o x.o libsa_std_asm.a -lc libgcc.a`（`:785-792`）。`--lib` 模块由 `ar rcs` 归档（`:747`），C 运行时对象由 `cc -O2 -ffreestanding -c` 编译（`:721,:730`）。工具常量在 `:45-47`：`AS_BIN=as`、`LD_BIN=ld`、`AR_BIN=ar`。nasm 未参与。 |
| `sa build-exe` 的 asm 路 | **不存在** | `src/cli/build_exe.zig:385-424` 的三条 build-exe 发射路径全部走 `emit_llvm_llvmc` + `driver.compileExe`；CLI 没有 `--backend=asm` 或 `--emit=asm`（`src/cli/options.zig` 仅 3 行）。asm 是可执行文件的两段式产品化路线：`build-asm` + 链接模型，见 `experiments/asm_exp/RESULT_T5_BUILD_ASM.md:5-9`。 |

结论：要选择的"末段工具"就是 link_model.py 里的 `as --64` + `ld -static` 这一段；`zig cc` 一行即可同时完成汇编与链接。

## 参数名与缺省

- `--asm-driver=system|zigcc`（sci 现有风格，仿 `--dce=` / `--target=`）。
- 不传该参数：`sa build-asm` 保持原行为，只发射 `.s`，不汇编、不链接（缺省不翻）。
- `--asm-driver=system`：逐项复刻现行链接模型（`as --64` → `ld -static`，入口桩 / 运行时桩 / 可选 sa_std 归档 / `-lc` / libgcc）。
- `--asm-driver=zigcc`：`zig cc` 一次性汇编发射出的 `.s`（加入口桩、运行时桩）并完成链接。
- 非法值（含空串、大小写变体、未知名）打印 `error: invalid --asm-driver '...'` 并返回 1，不静默回退（`src/cli/dispatch.zig` build-asm 分支）。

## 改了什么

| 文件 | 改动 |
| --- | --- |
| `src/driver/zigcc.zig` | 新增 `argvForAsmExe()`：复用本模块 `zigExe()` / `Argv` / `Optimization` 与 `argvForExe` 同一套 cc 前导参数，构造 `zig cc <.s...> [-extra] -o <exe>`；未新增第二套 driver。 |
| `src/cli/build_asm_link.zig`（新） | `AsmDriver` 枚举 + `parseAsmDriver()` + `linkAsmExe()`；`system` / `zigcc` 两条末段路径；入口桩与精简运行时桩（`sa_mem_copy/set/free/realloc`）；子进程统一走 `driver.runProcess()`；含两个单测（参数解析、zigcc argv 顺序）。 |
| `src/cli/build_exe.zig` | `executeBuildAsm()` 增加 `asm_driver: ?AsmDriver`；选中时先把 `.s` 落到 `<out>.s` 再链接并按 `makeExecutable()` 置可执行位；`--lib` 与 `--asm-driver` 组合响亮拒绝；未选中时输出路径与发射行为逐字不变。 |
| `src/cli/dispatch.zig` | build-asm 分支解析 `--asm-driver=`，非法值报错；选中驱动时缺省输出后缀由 `.s` 改为 `.exe`。 |
| `src/cli/help.zig` | build-asm 帮助块补该参数两模式说明。 |

## 设计要点

- 参数只在 asm 命令面生效，LLVM 路、C/JS 发射器、build-exe 的各条路径均未改。
- `system` 是行为基线，不是新实现：argv 顺序与 link_model.py `do_link()` 对齐（入口桩 → 运行时桩 → 程序对象 → 归档 → `-lc` → libgcc）。
- `zigcc` 的 argv 构造留在 `src/driver/zigcc.zig`，复用 `zigExe()` 的 PATH/缓存解析和 `runProcess()` 的 `ZIG_GLOBAL_CACHE_DIR` 处理，不在新模块里另起一套 `zig cc` 调用。
- 运行时桩默认内嵌精简版；需要逐字节复刻 link_model.py 的 600 行 `RUNTIME_STUB` / `ENTRY_STUB` 时，用 `SA_ASM_RUNTIME_STUB` / `SA_ASM_ENTRY_STUB` 指向其源文件。
- 可选 sa_std 归档用 `SA_ASM_STD_ARCHIVE` 注入；工具路径可用 `AS_BIN` / `LD_BIN` / `SA_ASM_LIBGCC` 覆盖，与链接模型同名环境变量保持一致。

## 已知风险 / 未验项（照实记录）

- **未跑任何验证**：按主会话新规，对拍表、耗时表、`zig build test` 失败名集、hello 端到端断言均未执行；这些项目由主会话在 25024 盒跟进。本段仅做了 5 个改动文件的 `zig ast-check`（单文件语法级，全部 rc=0），不构成类型检查或行为验证。
- 内嵌运行时桩是精简版：未含 link_model.py 中 `sa_mem_realloc` 的完整 bump 竞技场/归属校验逻辑，依赖该语义的程序两模式可能不等价；用 `SA_ASM_RUNTIME_STUB` 指向完整桩可消除此差异。
- `SA_ASM_STD_ARCHIVE` 未设置时两模式都不链接 sa_std 模块归档，调用 `@import` 模块符号的程序会 undefined；现行链接模型依赖 `--prep` 预生成 `libsa_std_asm.a`，本段未改变前置条件。
- `zig cc` 默认链接 libc，与 `ld -static` 的静态形状不同；两模式对程序语义应无影响，但二进制大小、动态依赖不同（若要求严格静态，可在 `argvForAsmExe` 追加 `-static`）。
- `--asm-driver` 与 `--lib` 同时给出会报错（模块对象无入口可链）；这是本段新增的显式约束。
- 提交留在本地 `zigcc-asm` 分支，未 push；等主会话复核推送。
