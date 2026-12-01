# RESULT T5/E2 — `va_*` 完整 SysV ABI 专项探针：判定为 sci 侧语义缺失，停手

## 判定

**撞到 sci 侧语义缺失，按指令停在该项，不实现、不自拟语义。**

用户要求补齐 `va_start` / `va_arg` / `va_end` / `va_copy` 的完整 SysV 模型
（整数类与浮点类），但实证表明：

1. `va_copy` 在 sci 语言层**根本不存在**；
2. `va_start` / `va_arg` / `va_end` 在 sci 全部可执行后端均为 `UnsupportedVariadic`，
   verifier 明确其 va_list 对象是 **host-managed storage**（宿主管理，
   不由本后端定义内存布局）；
3. 全量真实语料（sa_std 285 + tests 693 + rosetta 1276）**零个** `va_*` 指令、
   **零个** `...` 变参函数签名（唯一命中是注释），**零个** `@extern ...`；
4. 唯一做了 variadic 解析的后端是 LLVM C 转换层，而本次口径禁止 LLVM / 对拍，
   因此**没有权威预期输出可对齐**。

在此条件下实现 register-save-area（gp_offset/fp_offset/overflow_arg_area/reg_save_area）
只能是自拟语义，并用自造语料自我验证——正是"猜"。按指令停手。

## 逐条证据（路径:行号 + 原文）

### A. `va_copy` 不存在

- `src/common/instruction.zig:301-305`：`InstKind` 变参批只有
  `va_start, va_arg, va_end` 三项，无 `va_copy`（注释：Extern variadic batch，
  追加在末尾因 SAB 把 kind 编成单字节，旧值不得移动）。
- `docs/ebnf_cn.md:28` / `docs/ebnf.md:27`：`inst` 产生式只列
  `va_start | va_arg | va_end`，无 `va_copy`。
- 全仓 grep `va_copy`（`src/` `docs/` `tests/` `sa_std/`）：**零命中**。
- `src/flattener/line_classifier.zig:303-320`、`emitparsedline.zig:176-192`、
  `src/verifier/*`、`src/emit_c/*`、`src/emit_js/*`、`src/interp/*`：无 `va_copy` 分支。

结论：`va_copy` 是 C 标准库概念，不是 SA InstKind。补它需要新增指令类型（语言层事项），
超出 asm 后端范围，且违反"不自拟语义"。

### B. `va_start`/`va_arg`/`va_end` 在 sci 无可执行语义

- `src/interp/interpreter_execfunction.zig:477-480`：
  `.va_start, .va_arg, .va_end => { /* the interpreter has no va_list model;
  fail loudly instead of skipping. */ return RunError.UnsupportedVariadic; }`
- `src/interp/interpreter_execfunction.zig:28`：
  `if (fsig.is_variadic) return RunError.UnsupportedVariadic;`（变参函数签名本身被拒）
- `src/interp/interpreter_execfunction.zig:399,430`：调用 variadic callee 同样拒绝。
- `src/emit_js/entry.zig:50`：`if (fs.is_variadic) return error.UnsupportedVariadic;`
- `src/emit_js/widths.zig:157-165`：
  `.va_start, .va_arg => { /* drop width knowledge for its destination (never guess) */ }`，
  `.va_end => {}`（只丢宽度，无语义）。
- `src/emit_c/emit_top.zig:38`：`if (fs.is_variadic) return error.UnsupportedVariadic;`
- `src/emit_c/prov.zig:95`：`va_start, va_arg` 仅做 `provCKillOp` provenance kill，
  无 va_list 内存布局发射。
- `src/emit_llvm_llvmc/emit_llvmc_internal.zig:52`：
  `if (fsig.is_variadic) return error.UnsupportedVariadic;`
  （唯一 variadic 解析在 `sa_llvmc_free.zig:191-206`，属被禁的 LLVM 路）。
- `src/verifier/verify_body_arms_call_return.zig:392-406`（`armVaStart`）：
  注释 "the destination receives a fresh raw pointer to this function's va_list
  object (**host-managed storage**, no ownership payload)"；`armVaArg` 只做
  类型/所有权标记（`regFlagRawPointer` / `regFlagEphemeralScalar`）。
  → verifier 只有静态状态检查，**不定义** register-save-area 布局或 overflow 区语义。

### C. 全量真实语料零实例

- `grep -rnE '\bva_(start|arg|end|copy)\b' sa_std/ tests/ demos/ --include='*.sa|*.sai|*.sal'`：**零命中**。
- `grep -rnE '@[A-Za-z_][A-Za-z0-9_.]*\([^)]*\.\.\.' ...`：唯一命中是注释
  `tests/task_spawn_vtable_entry_unit.sa:8`（`// ... call @sa_task_spawn(*entry, ...))`），
  非真实签名。
- `grep -rnE '@extern.*\.\.\.' ...`：**零命中**。
- `demos/rosetta/116_va_list_variadic/main.sa`（名为 va_list_variadic）：
  源码**没有任何 `va_*` 指令**，实际是 slice-based 变通——把 1/2/3 存进
  `values = alloc 12`，`EXPAND SLICE_NEW slice, values, 3`，`sum_slice` 按
  `load data+0/+4/+8` 求和得 6。`tests/js_matrix_smoke/rosetta_early.zig:123`
  的期望 `6\n` 对应的是这个 slice 求和，不是 va_arg 结果。
- `docs/std_missing.md:646`："Rust-style variadic `format!` and generic interpolation
  remain unsupported; callers compose fixed-arity pushes or scalar helpers explicitly."

### D. 现有 asm 后端的 T4 stub 状态

- `experiments/asm_exp/programs/t4_variadic.sa`：`ap = va_start()` /
  `v = va_arg ap, i64` / `va_end ap` 均被接受（不再 `UnsupportedLine`），
  但只作 explicit zero stub，输出 `0,0,`。该语料本身**不是变参函数**
  （`@main()` 无 `...`），`va_start` 拿不到 register save area，语义上无意义，
  不能作为完整 ABI 的验证语料。

## 结论与后续

按用户第 2 项指令「撞到 sci 侧语义缺失就写清证据、停在该项报告，不要猜」，
T5/E2 停手。若将来要支撑完整变参，需先在 sci 语言层补齐：
(1) `va_copy` InstKind + flattener/verifier/SAB/各后端分支；
(2) va_list 的可执行内存模型与 host register-save 契约（当前 verifier 明示 host-managed）；
(3) 至少一个可被解释器或 LLVM 路执行、可产出权威预期的真实变参语料。
上述均属语言层 / 宿主层事项，不在 asm 发射器范围内。

本判定不产生实现提交（无自造语义代码），仅落本证据文档一笔本地提交。
