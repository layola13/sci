# SA2 第 23 段：SLA vs SA2 同语义代码量对比（纯测量段，禁止改展开器 / 禁止实现新糖）

分支 `sa2`，起点 `33bf1195`（第 22 段本地提交），本地提交、不 push。
本段是 **R2185 复议的第二个前置实测**：第 22 段量了 string/Vec 的覆盖上限，
本段量「同一语义分别用 SLA 与 SA2 写，作者行差多少」。
**展开器 `src/sa2/expand.zig` 与 `SA2-DESIGN.md` 语法面一律不动**，未实现任何新糖，
未改覆盖率梯子，未交 `accept_*.sh` / examples。
既有未提交残留 `experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与
`experiments/sa2/bloat_survey.py` 未碰、不纳入提交。

## 0. 结论摘要

12 个配对案例 **全部成立**：SLA 侧真编译出 SA、SA2 侧经现行展开器展开并过
`sa check`、两边构建成二进制后跑出的退出码逐例一致。

| 口径 | 作者行合计 | 相对 SLA 作者行 |
|---|---:|---:|
| SLA 作者行 | **115** | 1.00x |
| SA2 作者行 | **194** | **1.69x** |
| SLA 生成 SA 行 | **1,003** | **8.72x** |
| SA2 展开 SA 行（附列） | **266** | 2.31x |

- SLA 作者行比 SA2 作者行少 **79 行（-40.7%）**；换言之 SA2 作者行是 SLA 的 **1.69 倍**。
- 从「作者 → SA」的放大倍数看：SLA 是 **8.72x**，SA2 是 **2.31x**；SA2 展开产物本身比
  SLA 生成 SA 少 **737 行（-73.5%）**，但这是**展开后的机器文本差**，不是作者负担——
  用户实际要写的是作者行，那一项 SLA 更省。
- 倍数最高的是 `c06_vec`（SA2/SLA = 3.00x）：SA2 侧 Vec 协议按用户要求「照 SA 写」
  （`call @sa_vec_new` / `@sa_vec_push` / `Vec_ptr` / `ptr_add` / `!p`），这些协议行
  不能糖化，把 SA2 作者行顶上去了；剔除协议行后该例 SA2 作者只剩 10 行左右。

## 1. 计数口径（先写清，再统计）

- **作者行** = 去空行、去纯注释行后的行数；纯注释行 = 去掉行首空白后以 `//` 开头的行。
- **生成 / 展开 SA 同口径**：`*.gen.sa`（SLA 真编译产物）与 `*.expanded.sa`（现行展开器
  产物）都按同一规则数。
- 每个案例四件落盘：`cNN_x.sla` / `cNN_x.sa2` / `cNN_x.gen.sa` / `cNN_x.expanded.sa`，
  全在 `experiments/sa2/compare/`。
- 表格由脚本重出：`experiments/sa2/compare/COMPARE_TABLE.md`。

## 2. 复跑方法（一键）

```sh
cd /home/ctyun/sa_all/asm-exp-work/sci
python3 experiments/sa2/compare/run_compare.py
```

脚本做完了这七件事，无需手工准备：

1. 建隔离插件 HOME `compare/.home`（从 `SLA_PLUGIN_SRC` 默认
   `/home/ctyun/g16-home/.local/share/sa_plugins/installed/sla/current` 拷贝一次，
   可用环境变量覆盖），使六个缓存面都属本用户、真能清掉；
2. 从 `src/sa2/expand.zig` 现编展开器（不改源文件）；
3. 每例清六个缓存面后，用现行工具链真编译 SLA：
   `sa sla build <case>.sla --out <case>.gen.sa`；
4. 用现行展开器展开 `<case>.sa2` → `<case>.expanded.sa`，并过 `sa check --no-incremental`；
5. 两边各 `sa build ... -o <bin> --no-incremental` 后运行，比较退出码；
6. 按上述口径数四方行数、算比例；
7. 重写 `COMPARE_TABLE.md`，任何编译/展开/校验/运行失败即登记为缺口并让进程返回非零。

**机器腿环境口径（与既往段一致）**：`SA_STD_DIR=<repo>/sa_std`、
`SLA_STD_DIR=/home/ctyun/sa_all/sla/sla_std` 钉死，`SA_PLUGIN_DEV=1`、
`SLA_NO_FRESHNESS_CACHE=1`（新鲜度门关闭）；每个 SLA 编译前清六个缓存面：

| # | 缓存面 |
|---:|---|
| 1 | `<工作目录>/.sla-cache/expand` |
| 2 | `<工作目录>/.sla-cache/macros` |
| 3 | `<工作目录>/.sla-cache/imports` |
| 4 | `<工作目录>/.sla-cache/reachable` |
| 5 | `<工作目录>/.sla-cache/sab` |
| 6 | `$HOME/.cache/sa/frontend`（隔离 HOME 下） |

宿主构建缓存 `<工作目录>/.sa_cache` 同时删除并加 `--no-incremental`，确保不是缓存短路。

## 3. 等价验证口径

- 每个案例都是**真跑**：SLA 侧 `@main() -> i32` 与 SA2 侧 `@main() -> i32` 各算一个数，
  由进程退出码携带；两边 `build + run` 的退出码必须一致，且等于案例设计值。
- 12/12 退出码一致（见下表 `rc` 列）；没有案例退化为「只能静态比」。
- SLA 侧编译不过先修 SLA 写法，本段修了 4 处（见 §6），没有拿假案例充数。

## 4. 逐案例三方行数 + 比例

| # | case | SLA 作者 | SA2 作者 | SLA 生成 SA | SA2 展开 SA | SA2/SLA | gen/SLA | rc | 语法点 |
|---:|---|---:|---:|---:|---:|---:|---:|:---:|---|
| 1 | `c01_arith` | 9 | 10 | 83 | 15 | 1.11x | 9.22x | 13/13 | arith/const/let/multi-arg call/return reuse |
| 2 | `c02_branch_ternary` | 6 | 11 | 68 | 28 | 1.83x | 11.33x | 15/15 | if-else/ternary/conditional value |
| 3 | `c03_for_sum` | 8 | 20 | 77 | 28 | 2.50x | 9.62x | 15/15 | for loop/array sum/memory_addr |
| 4 | `c04_while_gcd` | 13 | 14 | 86 | 20 | 1.08x | 6.62x | 6/6 | while loop/modulo/loop-carried state |
| 5 | `c05_struct_field` | 6 | 11 | 55 | 12 | 1.83x | 9.17x | 7/7 | struct construction/field read+write |
| 6 | `c06_vec` | 8 | 24 | 161 | 27 | 3.00x | 20.12x | 9/9 | Vec protocol/new+push+index/raw-SA calls |
| 7 | `c07_string` | 11 | 19 | 62 | 20 | 1.73x | 5.64x | 5/5 | string literal/ptr+len/pass-to-function/raw-SA |
| 8 | `c08_early_return` | 15 | 16 | 91 | 22 | 1.07x | 6.07x | 3/3 | nested control flow/early return/multi-exit |
| 9 | `c09_memaddr` | 8 | 18 | 72 | 25 | 2.25x | 9.00x | 10/10 | memory_addr/stack_alloc/ptr_add/load |
| 10 | `c10_bitwise` | 5 | 6 | 34 | 10 | 1.20x | 6.80x | 23/23 | bitwise and/shift combination |
| 11 | `c11_fib` | 9 | 15 | 75 | 22 | 1.67x | 8.33x | 55/55 | recursion |
| 12 | `c12_result_tag` | 17 | 30 | 139 | 37 | 1.76x | 8.18x | 21/21 | multi-function/tag branch/manual Result |
| | **total** | **115** | **194** | **1,003** | **266** | **1.69x** | **8.72x** | | |

`gen/SLA` 列恒等于「SLA 生成 SA 行 / SLA 作者行」；`SA2/SLA` 列恒等于
「SA2 作者行 / SLA 作者行」。两列的差异就是作者负担差异。

## 5. 覆盖到的语法点清单

| 案例 | 覆盖点 |
|---|---|
| c01 | SLA 文件级类型化 `const`、多参数函数、返回值再运算；SA2 `const` 整词替换、`let`、表达式层算术、`call @f()` as primary |
| c02 | SLA `if/else` 值分支；SA2 `if/else` 控制流 + `?:` 三元 + 比较作右值 |
| c03 | SLA 数组 + `for i in 0..n` + 下标读；SA2 `for` 循环（标签/br/jmp 展开）+ `stack_alloc`/`store`/`load`/`ptr_add` memory_addr |
| c04 | SLA `while` + `%` + 循环携带状态；SA2 `while` + `%`→`srem` + 循环体内条件寄存器更新 |
| c05 | SLA `struct` 构造 + 字段读 + 字段写回；SA2 栈记录 + 字段偏移 load/store |
| c06 | SLA `Vec::new` + 3× `push` + `v[i]` 读回；SA2 侧 Vec 协议照 SA 写（`@sa_vec_new`/`@sa_vec_push`/`Vec_ptr`/`ptr_add`/`load`/auto-!） |
| c07 | SLA `format("abcd")` 字面量 + `len` + `as_ptr` + 传函数；SA2 侧 `@const ... = utf8:"..."` + `Slice_ptr`/`Slice_len` + `call @take(^s)` 协议照 SA 写 |
| c08 | SLA 嵌套 `if` + 提前 `return` 多出口；SA2 嵌套 `if` + 多出口 `return`（auto-! 在每个出口补释放） |
| c09 | SLA `[u8;4]` + `as_ptr().add(i)` + `unsafe` 解引用；SA2 `stack_alloc`/`store`/`ptr_add`/`load` 逐元素处理 |
| c10 | SLA `<<` / `&` / `>>` / `|` 组合；SA2 位运算表达式层（`shl`/`and`/`shr`/`or`）与括号优先级 |
| c11 | SLA 递归函数；SA2 递归 `call @fib()` + `if` 基线分支 + `return` 先行算值 |
| c12 | SLA 双函数协作 + 手写 tag 结构 + 判别分支；SA2 双函数 + 栈槽 tag + `if tag == 0` + 显式 `!slot` |

## 6. 失败 / 缺口登记

**无未解决缺口**：12/12 配对成立（编译、展开、`sa check`、build、run、退出码全过）。
以下为跑通过程中修掉的 SLA 写法问题与口径边界，如实登记：

1. `c08` / `c11` / `c12`：SLA 把 `if { ... }` 当语句时，右花括号后必须有 `;`
   （`error.SyntaxError: found 'if'/'return', expected semicolon`）。已补分号后通过。
2. `c07`：字符串字面量直接传给 `fn(s: &str)` 触发 `error.TypeMismatch`；SLA 惯用写法是
   `fn(s: String)` + `format("abcd")` + `len(s)`。已改用该写法后通过。
3. `c09`：首版 `let p = data.as_ptr(); ... *p.add(i)` 能编译出 SA，但 `sa build` 报
   `UseAfterMove`（`!data` 重复释放，SLA 后端的已知边界），不是配对问题；改成
   `unsafe { *data.as_ptr().add(i) }` 内联写法后编译、运行均通过。
4. `c06` / `c07`：按用户约束，SA2 侧协议调用照 SA 写，因此用的是
   `call @sa_vec_*` / `slice` 字段直接 load/store，**未走 `EXPAND` 宏、未用 string/Vec 糖**；
   c07 的 SA2 侧用 `utf8:` 常量 + `Slice_*` 字段构造字符串视图，没有复刻 SLA 侧
   `format` 的 `FORMAT_BEGIN/FORMAT_PUSH_BYTES` 全链——两者「字面量构造 + len/ptr 取用 +
   传函数」的语义与输出一致，但底层协议行不同，这一点按口径明说，不冒充逐字等价。
5. 计数只覆盖作者写的行；SLA 生成 SA 里含 `@import` 内联展开（Vec/string 两例占大头），
   这是放大倍数的真实来源，未做「自有行 / 内联导入行」二次拆分——那属于第 16 段口径，
   本段不重复做。

## 7. 避让记录（#28844 单重活）

- 10:42:33 小火车报备 splice88 fresh `gosla check` 独跑、锁占用（约 15–20 分钟）；
  10:51:14 其报备结束、rc=0、锁释放。
- 本段 10:49 只跑了一个**单文件小探针**（`/tmp/sla-compile-probe/t.sla`，轻活），
  12 案例全量编译从 10:53 之后才开始，重活已结束、锁已释放，未并行撞车。
- 11:03 复查 `ps` 无 `gosla check` / `zig build` 残留；全程未占用盒上重活锁。

## 8. 落盘与提交

- 新增：`experiments/sa2/compare/` 下 12×4 = 48 个案例文件、`run_compare.py`、
  `COMPARE_TABLE.md`、`.gitignore`；`experiments/sa2/RESULT-SA2-SEG23.md`（本文件）。
- 未碰：`src/sa2/expand.zig`、`SA2-DESIGN.md`、任何 `accept_*.sh` / examples、
  `experiments/asm_exp/RESULT_ALL_DEMOS.md` 的既有改动、`experiments/sa2/bloat_survey.py`。
- `.home/`（隔离插件 HOME，含拷贝的 libsla.so）、`.work/`（scratch）、`__pycache__/`
  由 `compare/.gitignore` 排除，不入仓。
- 本地提交到分支 `sa2`，**不 push**。
