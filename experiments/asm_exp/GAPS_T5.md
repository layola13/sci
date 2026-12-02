# GAPS T5 — 真实程序全扫：普查与分类终态

## 状态：扫完，缺口全清；撞到语言层硬阻塞后收口

- 起点：`asm-exp` 分支 `dee75e9d`（T4 收官，71/71 语料 OK）。
- 收官 HEAD：`74cac1a3`（T5 construct 9 borrow 语义）；本文件是该 HEAD 的终态快照。
- 方法：`scan_t5.py` 串行遍历 `sa_std` / `demos/rosetta` / `tests` 全部 `.sa`，
  每个文件独立走 `asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
  单次墙钟计时；链接成功再以 2s timeout 试运行，**仅记录 run_rc，不参与 PASS 判定**
  （真实语料无预期输出）。只走 asm 路，禁止 LLVM / 对拍。
- 全量重扫：`experiments/asm_exp/out_t5/scan_t5.json`（2254 行逐文件明细）。
- 交付：`RESULT_T5.md`（逐文件分类 + 每程序 asm 编译耗时）、
  `RESULT_T5_FIXES.md`（带预期输出的定点语料）。
- 全部提交本地 commit，**未 push**（推送由维护者办理）。

## 一、语料规模与分类计数

| 集合 | `.sa` 总数 | PASS | HOST | GAP | GAP_ASM | GAP_LD | BLOCK_E1 | BLOCK_E2 | BLOCK_E3 | BLOCK_E5 | BLOCK_E6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| sa_std | 285 | 0 | 285 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| rosetta | 1276 | 813 | 463 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| tests | 693 | 17 | 676 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| **合计** | **2254** | **830** | **1424** | **0** | **0** | **0** | **0** | **0** | **0** | **0** | **0** |

判定口径：
- **PASS**：emit + as + ld 三段全通（生成可执行文件）。
- **HOST**：ld 阶段 `undefined reference`，分 `entry-only`（仅缺 `main` 入口）、
  `host-symbol`（仅宿主/运行时符号）、`mixed`（两者兼有）；细分 1078 / 167 / 179。
- **GAP / GAP_ASM / GAP_LD**：发射器缺陷（emit 错误名 / as 语法错误 / ld 非 undefined 错误）；
  初始全扫 41 + 31 = 72 个，本轮全部修复归零。
- **BLOCK_E\***：GAPS_T4 E 节硬阻塞特征命中；本轮 E3 已实现，故 E3 计数归零。

## 二、发射器缺口与修复（逐构造，一笔一提交）

初始全扫（修复前）：GAP 41（`BadBranch` 26 / `UnsupportedLine` 8 / `TooManyArgs` 4 /
`BadConst` 2 / `BadFunctionHeader` 1），GAP_ASM 31（宏标签 `%` 14 / quoted test 标签 17），
BLOCK_E3 8。终态全部归零。

| # | 构造 / 根因 | 影响文件 | 修复 | 提交 | 验证 |
| --- | --- | --- | --- | --- | --- |
| 1 | `br` 用 `startsWith` 宽匹配，`break_*` / `bravo` / `brk` / `broadcast_ok` 等被误判为分支 | 26 | 词边界判定（`br` / `br_null` 后须空白/箭头） | `9e22a9ed` | 26 文件脱 GAP |
| 2 | `@const_foo` 函数名被 `@const` 前缀误吞为常量声明 | 2 | 常量声明按 `@const` + 空白/符号边界识别 | `9e5a0a52` | 2 文件脱 GAP，43.772–48.366 ms |
| 3 | `[IF 0]` / `[ELSE]` / `[END_IF]` 宏时条件块未跳过 | 6 | 按 sci 语义（`line_classifier.zig:525-542`、`docs/progress.md:107`）跳过假分支 | `13596164` | 6 文件脱 GAP，40.020–48.313 ms |
| 4 | `ret` 为 `return` 别名（`line_classifier_direct.zig:184`）未识别 | 1 | 别名等价发射 | `a2885f5a` | `ts_array.sa` 脱 GAP |
| 5 | `expandMacros()` 只跳过 `[MACRO]`/`[END_MACRO]` 两行，宏体原样进汇编，`%out_len` 参数名泄漏 | 14 | 完整跳过宏定义体（含标签卫生） | `e62286a9` | 14 文件脱 GAP，46.119–88.604 ms；71/71 无回归 |
| 6 | `@test should_panic "..."` / `ignored` 修饰符未消毒为合法标签 | 17 | `declLabel()` 按「含非标识符字符」触发消毒 | `4f22a372` | 17 文件脱 GAP |
| 7 | SysV 前 6 寄存器限制，7/8 参数函数在 caller/callee 双向 `TooManyArgs` | 4 | caller 压栈 + 16B 对齐，callee 从 `16(%rbp)` 起取栈参数 | `1a62cf0e` | 4 文件脱 GAP，41.016–51.943 ms；`t5_many_args` 输出 28/36 对预期 |
| — | **E3** 动态 `stack_alloc elem_size` 固定 8B 槽 + 隐式帧地址 | 8（特征） | 真动态帧：`subq %rax,%rsp` + 指针槽 + 间接寻址（`Func.dyn_stack`）；语句执行点分配（顺序语义） | `f2958db7` | `t5_dyn_stack` 输出 11/22/33 对预期；71/71 无回归 |
| 8 | `stripComment()` 在字符串字面量内部截断 `//`（`utf8:"foo//./bar"`、`utf8:"http://..."`） | 4 | 只在字符串外识别 `//`，支持 `\"` 转义 | `f5e6a7e7` | 2 文件脱 `BadFunctionHeader` + 2 文件脱 SIGSEGV；单测 32/32 |
| 9 | `borrow`（`&x`）对 heap_var 错误发射 `leaq slot(%rbp)` 帧地址；解释器权威语义为 `coerce(readValue(x),.ptr)` 值拷贝 | rosetta 02/04 等 | heap_var / dyn_stack 源改取值 `movq slot(%rbp)`；标量仍取帧地址，全局 const 仍 RIP-relative | `74cac1a3` | `02_mutability` 输出 20 rc=0、`04_loop` 输出 `[0,0,0,0]` rc=0；71/71 无回归 |

## 三、运行时退出码分布（PASS 内，信息性）

830 个 PASS 中 run_rc=0 共 725、非零 105：`1`×72、`-11`×24、`48`×2、`56`×2、
`106`/`7`/`-7`/`63`/`209` 各 1。真实语料大多是无预期输出的库/测试模块或需命令行实参的程序，
run_rc 非 0 不等于缺陷；但基础 rosetta demo 的 SIGSEGV 已由 #9 修复并用输出对预期验证。
剩余非零 rc 的逐个语义判定属第 3 项「真实程序链接模型」范围。

## 四、E 节硬阻塞状态（对齐 GAPS_T4 E 节）

| E 类 | 状态 | 依据 |
| --- | --- | --- |
| E1 SIMD v128 + 6 lane/vector op | 仍硬阻塞 | `docs/design.md:1435` 明确 SA-ASM ISA 不新增向量算子；`interpreter_opbinary.zig:236` 与 `interpreter_execfunction.zig:268-275` 返回 `UnsupportedInstruction`；`emit_js/dts.zig:37` 拒绝 `v128`；全量零实例。 |
| E2 `va_*` 完整 SysV 变参 ABI | **sci 侧语义缺失，停手**（见 `RESULT_T5_E2.md`） | `va_copy` 全仓零命中、非 SA InstKind；`va_start/arg/end` 在解释器/emit_c/emit_js/emit_llvm 全部 `UnsupportedVariadic`，verifier 明示 va_list 为 host-managed storage、无 register-save 布局；全量真实语料零 `va_*` 指令 / 零 `...` 签名；唯一 variadic 实现在被禁的 LLVM 路，无权威预期可对齐。 |
| E3 动态 `stack_alloc elem_size` | **已解除**（`f2958db7`） | 真动态帧实现，`t5_dyn_stack` 输出对预期；`sort.sa:7` 语料已不命中 BLOCK_E3。 |
| E4 真实 `@extern` 宿主符号 | 仍属宿主/运行时层 | `ld -static` 必然 undefined；T3 已排除 rosetta 966/967；第 3 项处理可运行时补齐的符号。 |
| E5 `@gpu` 设备后端 | 仍硬阻塞（不在范围内） | 无设备后端，按普通函数发射。 |
| E6 多返回值 `a,b = call @f()` | 不适用 | 全量零实例，非真实构造；真实双目标仅 `cmpxchg`（D 节已支持）。 |

## 五、HOST 桶符号全景（第 3 项输入）

1424 个 HOST 文件中 `main` 缺失 1257 次（多为库模块，无程序入口）；
运行时/宿主符号 415 种，高频项：`sa_mem_set/copy/free/realloc/copy_nonoverlapping`、
`sa_time_sleep_ns/instant_ns`、`sa_fs_read_buffer_len`、`sa_assert_eq_i64`、
`sa_vec_with_capacity/push`、`mmap/munmap`、`sa_js_value_release` 等。
完整清单与逐文件归属见 `RESULT_T5.md` 的 HOST 行「证据」列；第 3 项据此接正式链接形态。

## 六、验收

- 全量重扫 `2254/2254`：PASS 830 / HOST 1424 / **GAP 0 / GAP_ASM 0 / GAP_LD 0 / 全 BLOCK 0**。
- `RESULT_T5.md` 2254 行逐文件分类 + 每程序 asm 编译耗时；sa_std 单文件 10.873–24.857 ms。
- 单测 `emit_x86/mod.zig` 32/32、`encoder.zig` 1/1。
- T2/T3/T4 71/71 语料无回归；T5 定点语料 `t5_many_args`、`t5_dyn_stack` 输出对预期。
- 速度：T4 语料 36–53 ms 基线不变，T5 修复语料 40–63 ms，无回退。
