# SA2 第 1 期结果（RESULT-SA2-S1）

## 交付摘要

- 本地分支：`sa2`，起点 `21a73e57`（= `origin/main`，sci main）。
- SA2 定位落实：**纯文本语法糖**，输入 `.sa2` → 输出 `.sa`；全管线零改动。
- 本期只实现 `if` / `else` 展开为 SA 标签 + `br` + `jmp`。
- 铁规遵守：无类型推导、无闭包、无字符串糖、无新语义；**未插入任何 `!`**；
  未实现 `for` / `while`（遇到即报错停下）；未跑全量扫描。

## 文件清单

| 文件 | 作用 |
|------|------|
| `SA2-DESIGN.md` | 展开规则、语法约束、边界清单 |
| `expand.zig` | Zig 展开器原型（0.17.1，单文件，5 个内联单测） |
| `accept.sh` | 本期验收脚本：展开 → `sa check` → 行为对拍 |
| `.gitignore` | 忽略 `out/` 构建产物 |
| `examples/if_else_return.{sa,sa2}` | 例 1：简单 if/else 双返回 |
| `examples/nested_max.{sa,sa2}` | 例 2：嵌套 if/else |
| `examples/no_else_slot.{sa,sa2}` | 例 3：单臂 if + 栈槽汇合 |
| `out/` | 运行产物（不提交） |

复现命令：

```bash
cd <repo>
zig test experiments/sa2/expand.zig
experiments/sa2/accept.sh
```

## 展开器行为

- 非结构化行逐字透传（含注释与缩进）。
- 生成标签：`L_SA2_then_N` / `L_SA2_else_N` / `L_SA2_end_N`，写在列 0。
- 臂末若为 `return` / `jmp` / `br` / `br_null` / `panic`，不再补 `jmp`；
  两臂都终止时不生成汇合标签（否则 SA 报 `FallthroughForbidden`）。
- `if` 条件必须是单个 SA 标识符；表达式条件直接边界报错。
- 花括号不配对、块内裸标签、`for`/`while`、保留前缀 `L_SA2_` 均报错退出（码 1）。

## 边界记录（撞到并停下报告）

1. **SA 标签词法边界**：初版用 `__sa2_then_0` 作生成标签，`sa check` 报
   `ForbiddenSyntax: InvalidSyntax`（line 6）。探测确认只有 `L...:` 形式的标签被接受。
   已将生成标签统一改为 `L_SA2_*` 并写入设计说明。这是词法规则，不涉及新语义，
   已在本次范围内修正。
2. **SA 无 phi**：跨分支值合并需要栈槽，属于新语义；本期不支持。
   例 3 的 `.sa2` 直接透传 `stack_alloc` / `store` / `load` 来汇合，未引入 phi。
3. **自动补 `!`**：明确属于下一期，本期不实现；三个展开产物中 `!` 数量均为 0。

## 验收结果（2026-12-02）

执行 `experiments/sa2/accept.sh`：

| 例子 | `sa check`（展开文本） | 原 `.sa` 退出码 | 展开 `.sa` 退出码 | stdout 对拍 | 结果 |
|------|------------------------|-----------------|-------------------|-------------|------|
| `if_else_return` | `check ok: instructions=9 compile_tokens=18` | 11 | 11 | 一致 | PASS |
| `nested_max` | `check ok: instructions=21 compile_tokens=43` | 9 | 9 | 一致 | PASS |
| `no_else_slot` | `check ok: instructions=12 compile_tokens=25` | 7 | 7 | 一致 | PASS |

`TOTAL: pass=3 fail=0`

补充证据：

- 三个原始 `.sa` 也分别通过 `sa check`（9 / 19 / 11 instructions）。
- 展开产物中 `!` 数量为 0；未做任何自动补叹号。
- 展开器单测 5/5 通过（双返回省略汇合、无 else 保留汇合、嵌套唯一标签、
  表达式条件拒绝、for/while 拒绝）。
- 边界用例实测：`for` → `error: line 2: for/while are out of scope in phase 1`；
  `if slt x, 6` → `error: line 2: condition must be a single identifier`，均退出码 1。

## 本期未做（遵守范围）

- `for` / `while` 展开（后续期次）。
- 自动补叹号（下一期）。
- 编译器 / 全管线集成（展开器为独立原型工具）。
- 全量扫描（未运行）。

## 仓库状态备注

开始前工作区已有他人未提交改动
`experiments/asm_exp/RESULT_ALL_DEMOS.md`（基准耗时数字变更）；本次未读取内容细节、
未修改、未加入提交。提交仅包含 `experiments/sa2/` 下的文件。
