# GAPS T4 — 发射器未支持 SA 构造清单（实测终态）

## 状态：已扫完，撞到硬阻塞后收口

- 扫描基准：`asm-exp` 分支 `669317a4`（T3 收官，54/54 语料 OK）。
- 收官 HEAD：`ec9c68a2`（T4 construct 20）；本文件是该 HEAD 的终态快照。
- 方法：对照 sci 权威语法面与 `sa_std` 全量语料，逐构造生成最小 `.sa`，只走 asm 路
  （`asm_emit` → `as --64` → `ld -static` → 运行），以实测 EMIT / ASM / RC / WRONG 判定，
  不靠推断。构造探针见会话内 `probe_t4_gaps`；正式语料见 `programs/t4_*.sa`。
- 收官验收：
  - `RESULT_T4.md` 17 行 `t4_*` 全 `OK`；
  - `bench_t4.py --all` 全量回归 **71/71 OK**（T2 25 + T3 29 + T4 17），退出码 0；
  - 单测 `zig test src/emit_x86/mod.zig` 31/31、`encoder.zig` 1/1；
  - T4 单语料 36.108–52.484 ms（均值 42.109 ms），T2/T3 基线 34–100 ms，**无速度回退**。
- 交付：17 笔构造提交全部本地 commit，**未 push**（推送由维护者办理）。

## 语法面出处

- `docs/ebnf_cn.md:20-40`：`inst` 产生式（40 个 InstKind）、`try_op`、`panic_op`、
  `AtomicOrd`、`rawcast` / `borrow` / `assume_*` 等。
- `src/common/instruction.zig:264-310`：`InstKind` 枚举全量（含 `transfer`、`va_*`、
  `gpu_decl`）；`:40-90`：`OpKind`（含 SIMD 最小集 `*_v128` / `*_lane`）。
- `src/common/signature.zig:11-27`：`PrimType` 15 值（`i1` / `f32` / `v128` / `ptr` /
  `blob_handle` 等）。
- `sa_std`（285 个 `.sa`）+ `tests` + `demos/rosetta` + `programs`：RHS 首词与
  裸行首词词频统计；`x = <立即数/变量>` 纯赋值出现 1109 次。

## A. 指令层（InstKind）— 终态

| # | 构造 | 初始探针 | 终态 | 提交 | 语料 / 结果 |
| --- | --- | --- | --- | --- | --- |
| 1 | `assign` `x = <operand>`（立即数/变量/浮点/`^`move） | `assign_plain` EMIT `BadOp` | 已补：单操作数拷贝，剥离 `^` 前缀 | `7eb4b749` | `t4_assign` OK，42,42,42,-7,-1,3 |
| 2 | `borrow` `x = &y` / `&mut y` | `borrow_addr` / `borrow_mut` EMIT `BadOp` | 已补：local 取 `%rbp` 帧地址，global 取 RIP-relative；结果入 `heap_vars`，顺带修正 `call &arg` 寻址 | `1bee1208` | `t4_borrow` OK，42,7,42 |
| 3 | `raw_cast` `x = *y` | `raw_cast` EMIT `BadOp` | 已补：位保持拷贝进 raw pointer 域 | `c12e89fa` | `t4_rawcast` OK，37 |
| 4 | `panic_msg(code, ptr, len)` | `unsupported line` | 已补：`write(1,ptr,len)` 后 `exit(code)` | `ac991f69` | `t4_panic_msg` OK，rc=73 / `T4PANIC` |
| 5 | `early_return` | `unsupported line` | 已补：扁平化 `try_` 拼写与 `?` 共用 `movq 8(%rax), %rax` | `efb36f0a` | `t4_early_return` OK，9,6 |
| 6 | `transfer container, value` | `transfer` EMIT `BadOp` | 已补：verifier-visible runtime no-op（跳过发射） | `c616101a` | `t4_transfer` OK，11 |
| 7 | `native` `$...$` 行 | `native_line` EMIT `BadOp` | 已补：空 `asm sideeffect ""` 为 no-op；非空按 `\0A` 切分写入 GNU as 指令 | `20d42d72` | `t4_native` OK，1,42 |
| 8 | `va_start` / `va_arg` / `va_end` | EMIT `BadOp` / `unsupported line` | 已补**可验证 stub**：explicit zero；完整 SysV register-save ABI 属硬阻塞（E 节） | `b42b4b40` | `t4_variadic` OK，0,0 |
| 9 | `add_v128` / `sub_v128` / `mul_v128` | 三个 EMIT `BadOp` | **硬阻塞，不实现**：sci 全后端零语义、零语料、设计文档禁止新增向量算子；不自拟语义 | — | 无语料（见 E 节） |
| 10 | `extract_lane` / `insert_lane` / `shuffle_v128` | 三个 EMIT `BadOp` | **硬阻塞，不实现**：同 #9 | — | 无语料（见 E 节） |

## B. 顶层声明 / 预处理 — 终态

| # | 构造 | 初始探针 | 终态 | 提交 | 语料 / 结果 |
| --- | --- | --- | --- | --- | --- |
| 11 | `#def NAME = LITERAL` | `decl_def`：`K` 未替换，恒 0 | 已补：`collectDefs()` / `expandDefs()`，顶层与函数体内均展开 | `f876a9b3` | `t4_def` OK，7,35,10 |
| 12 | `#loc "file":line:col` | `decl_loc`：`#loc` 未跳过 | 已补：位置标记在 body 内跳过 | `151b1dc9` | `t4_loc` OK，5 |
| 13 | `@extern f(...) -> T` | `decl_extern`：未识别 | **由 #14 覆盖**：声明类前缀统一剥离；真实宿主符号解析仍属硬阻塞（E 节），不单列提交 | `c512d458` | 并入 `t4_decl_heads` |
| 14 | `@export` / `@ffi_wrapper` / `@test` / `@gpu` 函数头 | `decl_export` ASM `no such instruction: 'export foo:'` | 已补：前缀剥离 + quoted `@test` 标签经 `declLabel()` 消毒为 `sa_test_{seq}_{sanitized}` | `c512d458` | `t4_decl_heads` OK，7,9 |
| 15 | `@const` 整数 / `bytes:[...]` / `struct` / `hex:` / `repeat:` / `vtable` | `const_int` / `const_bytes` EMIT `BadConst` | 已补：`ConstLiteralKind` 全形态发射（`.quad` / `.byte` / `.ascii`）；`hex:\xNN` 经 `emitHexBytes()` | `b36c392d` | `t4_const` OK，6,0,42 |

## C. 操作数与类型 — 终态

| # | 构造 | 初始探针 | 终态 | 提交 | 语料 / 结果 |
| --- | --- | --- | --- | --- | --- |
| 16 | `call` 参数 CapPrefix `^` / `*` / `&` | 三个 EMIT `BadOp` | 已补：`parseOperand()` 剥离 `^`/`*`；`&local` 帧地址 / `&global` RIP-relative；`!tmp`、裸 `^tmp` 所有权标记跳过 | `51ae8593` | `t4_cap_prefix` OK，5,5,5,5 |
| 17 | `f32` / `i1` / `v128` 宽度 store/load | 探针 OK 但一律 8 字节，宽度语义不准 | 已补：`storeReg()` / `loadReg()` 宽度映射，`i1` 1B、`f32` 4B 位模式，邻接槽不污染；`v128` 随 #9/#10 硬阻塞 | `f1f6d55b` | `t4_widths` OK，0,777,286331153,1 |
| 18 | `stack_alloc <变量/SIZE>` | `stack_alloc_var` EMIT `BadOp` | **部分已补**：`stackAllocSize()` 解析数值与已知 SIZE 符号（`Slice_SIZE=16`、`DefaultHasher_SIZE=8`）+ 保守 8B 回退，按 `alignForward(size,8)` 预留且返回底部地址；真动态 `elem_size` 帧仍属硬阻塞（E 节） | `0e9f535f` | `t4_stack_size` OK，33,999,7 |
| 19 | 数值 `@const` 符号替换、`bytes:[]` 回退 | — | 已补：`emitSource()` 数值常量符号替换 + `bytes:[]` 字面量回退 | `e63365df` | `t4_const_value` OK，10,3 |
| 19' | 多返回值 `a, b = call @f()` | `multi_return` WRONG（得 0） | **不适用，非真实构造**：`sa_std` / `tests` / `rosetta` 零实例；真实双目标仅 `cmpxchg`，D 节已支持。旧探针预期作废 | — | 无语料 |
| 20 | 语句形态 `early_return` / `native` 不被拒 | — | 已补：语句形态与赋值形态统一收口，不再 `unsupported line` | `ec9c68a2` | `t4_stmt_forms` OK，4 |

> 编号说明：原清单 C 节 #19 为「多返回值」，经全量查证判定为不适用；构造提交复用了
> #19 编号承载「数值 `@const` 符号 / `bytes:[]`」，另加 #20 收口语句形态。原 #19 在
> 上表记为 `19'` 以保留审计轨迹。

## D. 已确认支持（不重做）

`alloc` / `stack_alloc <常量>` / `load` / `store` / `take`、`atomic_load` / `atomic_store` /
`cmpxchg` / `atomic_rmw_*`（含 `xchg` / `min` / `max` / `umin` / `umax`）/ `fence` + ordering、
`br` / `br_null` / `jmp` / `label` / `return`、`call` / `call_indirect`、`?` / `!` / `^`、
`panic(code)`、全部整数算术与比较别名、全部浮点算术与 `fcmp_*`、`sitofp` / `uitofp` /
`fptosi` / `fpext` / `fptrunc` / `bitcast` / `trunc` / `zext` / `sext` / `assume_*` / `inext`、
`@const` 字符串与 `vtable`、`EXPAND` 宏调用、`[MACRO]` 卫生宏展开、参数类型标注、
`@import` 行。

## E. 硬阻塞 / 不适用（非发射形态缺口，均不自拟语义）

1. **SIMD 最小集（#9 / #10）**——`v128` 与 6 个 lane/vector op 在 sci 侧无可执行语义：
   - `src/interp/interpreter_opbinary.zig:236`：全部 SIMD op 返回 `UnsupportedInstruction`；
   - `src/interp/interpreter_execfunction.zig:268-275`：SIMD 多数返回 `UnsupportedInstruction`；
   - `src/emit_js/dts.zig:37`：`void` / `v128` 拒绝 `--emit-dts`；
   - `docs/design.md:1435`：「SA-ASM ISA 不新增向量算子」；
   - `sa_std` / `tests` / `demos/rosetta` 全量零实例。
   结论：无权威语义可对齐，硬阻塞。
2. **`va_*` 完整 SysV 变参 ABI**——需 register save area 与 host/libc 运行时；当前仅
   explicit zero stub（#8）可验证，不做完整变参运行时。
3. **动态 `stack_alloc elem_size`**——真实动态帧无法由固定帧发射器表达；实例
   `sa_std/core/slice/sort.sa:7` `tmp = stack_alloc elem_size`。#18 仅覆盖已知 SIZE 常量表
   与保守 8B 回退，真动态帧硬阻塞。
4. **真实 `@extern` 宿主符号**（`os_user_info`、`ui_username`、`sa_js_value_release` 等）——
   `ld -static` 必然 undefined，属宿主/运行时层；T3 已排除 rosetta 966/967。
5. **`@gpu` 设备后端**——无对应设备后端，本后端按普通函数发射（#14 仅处理声明头）。
6. **多返回值 `a, b = call @f()`**——全量零实例，非真实 SA 构造；真实双目标仅
   `cmpxchg`（D 节已支持）。旧探针 `WRONG b'0\n'` 预期作废。

## F. 逐构造提交清单（本地，未 push）

| 构造 | 提交 | 提交标题 |
| --- | --- | --- |
| 清单 + #1 assign | `7eb4b749` | T4 gap inventory + construct 1 assign (InstKind.assign single operand) |
| #2 borrow | `1bee1208` | T4 construct 2 borrow (&local / &mut / &global vtable), fixes call &arg addressing |
| #3 raw_cast | `c12e89fa` | T4 construct 3 raw_cast (*y bit-preserving copy into raw pointer domain) |
| #4 panic_msg | `ac991f69` | T4 construct 4 panic_msg(code,ptr,len) writes message then exits |
| #5 early_return | `efb36f0a` | T4 construct 5 early_return (flattened try_ spelling shares ? unwrap) |
| #6 transfer | `c616101a` | T4 construct 6 transfer (referee-visible runtime no-op) |
| #7 native | `20d42d72` | T4 construct 7 native ($...$ inline asm, empty sideeffect no-op, body spliced) |
| #8 va_* stub | `b42b4b40` | T4 construct 8 va_start/va_arg/va_end forms (explicit zero stub, full ABI hard-blocked) |
| #11 #def | `f876a9b3` | T4 construct 11 #def preprocessor constants (toplevel + in-body) |
| #12 #loc | `151b1dc9` | T4 construct 12 #loc location markers skipped in bodies |
| #13/#14 声明头 | `c512d458` | T4 construct 14 @export/@ffi_wrapper/@test/@gpu headers, quoted test labels sanitized |
| #15 @const 字面量 | `b36c392d` | T4 construct 15 @const struct/hex/repeat/numeric literal kinds |
| #16 CapPrefix | `51ae8593` | T4 construct 16 CapPrefix call operands (^move, *raw, &borrow) |
| #17 宽度 | `f1f6d55b` | T4 construct 17 PrimType widths (i1 1B, f32 4B, no neighbour clobber) |
| #18 stack_alloc SIZE | `0e9f535f` | T4 construct 18 stack_alloc symbolic sizes (known SIZE table, no neighbour clobber) |
| #19 数值 @const | `e63365df` | T4 construct 19 numeric @const symbol substitution + bytes:[] literal fallback |
| #20 语句形态 | `ec9c68a2` | T4 construct 20 statement-form early_return/native not rejected |

共 17 笔构造提交；#9 / #10（SIMD）与 #19'（多返回值）无实现提交，理由见 E 节。
收官另有一笔 refresh 提交，纳入 `bench_t4.py` 的 T4-only 结果累积修正、
`RESULT_T4.md` 最终 17 行与本文档终态。

## G. 执行口径

一个构造一笔本地提交（不 push）；每条语料立即验、记入 `RESULT_T4.md` 一行；
只走 asm 路，禁止 LLVM / 对拍；单语料毫秒级，明显回退视为缺陷。
`bench_t4.py` 的 `write_result()` 仅累积 `t4_*` 行，T2/T3 回归只校验、不写入 T4 结果表。
