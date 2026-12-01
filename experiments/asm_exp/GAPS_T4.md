# GAPS T4 — 发射器尚未支持的 SA 构造清单

扫描基准：`asm-exp` 分支 HEAD `669317a4`（T3 收官，54/54 语料 OK）。
方法：对照 sci 权威语法面与 sa_std 全量语料，逐构造生成最小 `.sa`，只走 asm 路
（`asm_emit` → `as --64` → `ld -static` → 运行），以实测 EMIT/ASM/RC/WRONG 判定，
不靠推断。探针见会话内 `probe_t4_gaps`。

## 语法面出处

- `docs/ebnf_cn.md:20-40`：`inst` 产生式（40 个 InstKind）、`try_op`、`panic_op`、
  `AtomicOrd`、`rawcast`/`borrow`/`assume_*` 等。
- `src/common/instruction.zig:264-310`：`InstKind` 枚举全量（含 `transfer`、`va_*`、
  `gpu_decl`）。`:40-90`：`OpKind`（含 SIMD 最小集 `*_v128`/`*_lane`）。
- `src/common/signature.zig:11-27`：`PrimType` 15 值（`i1`/`f32`/`v128`/`ptr`/
  `blob_handle` 等）。
- `sa_std`（285 个 `.sa`）+ `tests` + `demos/rosetta` + `programs`：RHS 首词与
  裸行首词词频统计；`x = <立即数/变量>` 纯赋值出现 1109 次。

## A. 指令层缺口（InstKind）

| # | 构造 | 语法出处 | 探针实测 | 类别 |
| --- | --- | --- | --- | --- |
| 1 | `assign` `x = <operand>`（立即数/变量/浮点/`^`move） | InstKind.assign；sa_std 1109 处 | `assign_plain` EMIT `BadOp` | 可做 |
| 2 | `borrow` `x = &y` / `&mut y` | ebnf:37 `borrow` | `borrow_addr`/`borrow_mut` EMIT `BadOp` | 可做 |
| 3 | `raw_cast` `x = *y` | ebnf:36 `rawcast` | `raw_cast` EMIT `BadOp` | 可做 |
| 4 | `panic_msg(code, ptr, len)` | ebnf:32 `panic_op` | `panic_msg` `unsupported line` | 可做 |
| 5 | `early_return` | InstKind.early_return | `early_return` `unsupported line` | 可做 |
| 6 | `transfer container, value` | instruction.zig:305（runtime no-op） | `transfer` EMIT `BadOp` | 可做（跳过） |
| 7 | `native` 行 | InstKind.native | `native_line` EMIT `BadOp` | 可做 |
| 8 | `va_start` / `va_arg` / `va_end` | InstKind.va_* | EMIT `BadOp` / `unsupported line` | stub（真实变参 ABI 属宿主层） |
| 9 | `add_v128` / `sub_v128` / `mul_v128` | OpKind SIMD | 三个 EMIT `BadOp` | 可做（SSE2） |
| 10 | `extract_lane` / `insert_lane` / `shuffle_v128` | OpKind SIMD | 三个 EMIT `BadOp` | 可做（SSE2） |

## B. 顶层声明 / 预处理缺口

| # | 构造 | 语法出处 | 探针实测 | 类别 |
| --- | --- | --- | --- | --- |
| 11 | `#def NAME = LITERAL` | ebnf:18 `def` | `decl_def`：`K` 未替换，恒 0 | 可做 |
| 12 | `#loc "file":line:col` | ebnf:19 `loc` | `decl_loc`：`#loc` 未跳过 | 可做（跳过） |
| 13 | `@extern f(...) -> T` | ebnf:22 `extern_decl` | `decl_extern`：未识别 | 可做（跳过） |
| 14 | `@export` / `@ffi_wrapper` / `@test` / `@gpu` 函数头 | InstKind.*_decl | `decl_export` ASM `no such instruction: 'export foo:'` | 可做 |
| 15 | `@const` 整数 / `bytes:[...]` 数组 | ebnf `const_decl` | `const_int`/`const_bytes` EMIT `BadConst` | 可做 |

## C. 操作数与类型缺口

| # | 构造 | 语法出处 | 探针实测 | 类别 |
| --- | --- | --- | --- | --- |
| 16 | `call` 参数 CapPrefix `^` / `*` / `&` | ebnf:23 `param` | 三个 EMIT `BadOp` | 可做 |
| 17 | `f32` / `i1` / `v128` 宽度 store/load | PrimType 15 值 | 探针 OK 但一律 8 字节，宽度语义不准 | 可做 |
| 18 | `stack_alloc <变量>` | InstKind.stack_alloc | `stack_alloc_var` EMIT `BadOp` | 可做 |
| 19 | 多返回值 `a, b = call @f()` | — | `multi_return` WRONG（得 0） | 可做 |

## D. 已确认支持（不重做）

`alloc` / `stack_alloc <常量>` / `load` / `store` / `take`、`atomic_load`/`atomic_store`/
`cmpxchg`/`atomic_rmw_*`（含 `xchg`/`min`/`max`/`umin`/`umax`）/ `fence` + ordering、
`br`/`br_null`/`jmp`/`label`/`return`、`call`/`call_indirect`、`?`/`!`/`^`、
`panic(code)`、全部整数算术与比较别名、全部浮点算术与 `fcmp_*`、`sitofp`/`uitofp`/
`fptosi`/`fpext`/`fptrunc`/`bitcast`/`trunc`/`zext`/`sext`/`assume_*`/`inext`、
`@const` 字符串与 `vtable`、`EXPAND` 宏调用、`[MACRO]` 卫生宏展开、参数类型标注、
`@import` 行。

## E. 硬阻塞（非发射形态缺口）

- `@extern` 若引用真实宿主符号（`os_user_info`、`sa_js_value_release` 等），
  `ld -static` 必然 undefined —— 需宿主/运行时，见 T3 已排除的 rosetta 966/967。
- `va_*` 的真实变参 ABI 依赖 C 调用约定的 register save area；本后端只做可验证
  的 stub 形态，不做完整变参运行时。
- `@gpu` 无对应设备后端；本后端按普通函数发射。

## 执行口径

一个构造一笔本地提交（不 push）；每条语料立即验、记入 `RESULT_T4.md` 一行；
只走 asm 路，禁止 LLVM/对拍；单语料毫秒级，明显回退视为缺陷。
