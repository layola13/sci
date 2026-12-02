# SA2 — SA 结构化控制流语法糖（第 1 期 · 含 for/while 收尾）

## 0. 定位与铁规

SA2 **不是新语言**。它只是 SA 文本之上的一层纯文本语法糖：

- 输入：`.sa2` 文本（SA 文本 + 若干结构化块）。
- 输出：`.sa` 文本。
- 展开后交给**现有** `sa check` / `sa run` / `sa build` 全管线，**编译器零改动**。

第 1 期铁规（不可越界）：

| 允许 | 禁止 |
|------|------|
| `if` / `else` 展开为 SA 标签 + `br` + `jmp` | 类型推导 |
| `while` / `for` 展开为 SA 标签 + `br` + `jmp` | 闭包 |
| `break` / `continue` 展开为最近循环的 `jmp` | 字符串糖 |
| 嵌套 `if` / 嵌套循环各自独立标签 | 任何新语义 |
| 原样透传所有 SA 行 | 条件表达式（只接受单个标识符） |
| 机械生成唯一标签名 | 自动补 `!` |

“自动补叹号（`!`）”属于下一期，本期展开器**从不插入或删除 `!`**。
`for` / `while` 的初始化与步进**不生成**：它们是普通 SA 行，由源程序写在循环体内。
展开器只搬运标签与跳转。

## 1. SA2 语法

### 1.1 if / else

```
if <cond> {
    <SA 语句 / 嵌套的 if / 嵌套循环>
} else {
    <SA 语句 / 嵌套的 if / 嵌套循环>
}
```

```
if <cond> {
    <SA 语句 / 嵌套的 if / 嵌套循环>
}
```

### 1.2 while / for

```
while <cond> {
    <SA 语句 / 嵌套的 if / 嵌套循环 / break / continue>
}
```

```
for <cond> {
    <SA 语句 / 嵌套的 if / 嵌套循环 / break / continue>
}
```

`while` 与 `for` 共享**完全相同**的展开：都是“条件寄存器为真的循环”，区别只在源关键字。
展开器不生成初始化、比较或步进指令；`for` 的“三段”由普通 SA 行写在循环外/循环体内。
（因此“for 求和”例子里的 `add` / `store` 都是逐字透传的 SA 行。）

### 1.3 break / continue

```
break
continue
```

只能出现在循环体内（包括循环体内的嵌套 `if` 与嵌套循环）。
`break` 跳出**最内层**循环，`continue` 回到**最内层**循环的条件测试点。

### 1.4 通用约束

1. `<cond>`（if / while / for）**必须是单个 SA 标识符**（一个由普通 SA 指令算出的布尔寄存器）。
   展开器只做 `br <cond> -> ...` 的机械搬运，**不求值、不推导类型、不生成条件临时量**。
   `while slt i, 5 { ... }` 这类表达式会被拒绝（边界：新语义）。
2. `{` 必须与关键字在同一行；`}` 独占一行；`else` 只能写作 `} else {`。
3. 块内只允许普通 SA 语句、嵌套 `if`、嵌套循环、`break` / `continue`。块内**不得**出现
   用户手写的裸标签（列 0 的 `NAME:`）或跨块跳转——那会破坏结构化不变量，属于边界。
4. 以 `L_SA2_` 开头的标识符为展开器保留前缀，输入中出现即拒绝（含注释）。
5. **条件寄存器的更新是源程序的责任**：必须在循环体内用普通 SA 行更新 `cond`，并保证
   在 `continue` 之前完成更新。否则 `continue` 跳回测试点时读到旧值，可能死循环。
   这是 SA2 的书写约定，不是展开器新增的语义；展开器既不检查也不修复这一点。

## 2. 展开规则

记第 N 个结构化块（`if` 与循环**共享**一个从 0 开始、按源码顺序递增的计数器）。

### 2.1 if 有 else

```
L_SA2_then_N    then 入口
L_SA2_else_N    else 入口
L_SA2_end_N     汇合点（仅当至少一个臂落空时生成）
```

```
<indent>br C -> L_SA2_then_N, L_SA2_else_N
L_SA2_then_N:
<then 体原文>
[<indent>jmp L_SA2_end_N]        ; then 体末尾不是终止指令时才生成
L_SA2_else_N:
<else 体原文>
[<indent>jmp L_SA2_end_N]        ; else 体末尾不是终止指令时才生成
L_SA2_end_N:                     ; 仅当至少一个臂生成了 jmp（即存在落空路径）时才生成
```

### 2.2 if 无 else

```
<indent>br C -> L_SA2_then_N, L_SA2_end_N
L_SA2_then_N:
<then 体原文>
[<indent>jmp L_SA2_end_N]        ; then 体末尾不是终止指令时才生成
L_SA2_end_N:                     ; 总是生成：它同时是 false 分支目标
```

### 2.3 while / for

每个循环生成三个标签：

```
L_SA2_loop_N_cond    测试点 / 循环头，也是 continue 目标
L_SA2_loop_N_body    循环体入口
L_SA2_loop_N_end     出口，也是 break 目标
```

展开模板（`while` 与 `for` 完全一致）：

```
L_SA2_loop_N_cond:
<indent>br C -> L_SA2_loop_N_body, L_SA2_loop_N_end
L_SA2_loop_N_body:
<循环体原文，其中 break/continue 已按下述规则改写>
[<indent>jmp L_SA2_loop_N_cond]  ; 循环体末尾不是终止指令时才生成
L_SA2_loop_N_end:
```

- 执行流自然落入 `L_SA2_loop_N_cond`（无需额外的入口 `jmp`）；假分支直接到 `L_SA2_loop_N_end`；
  真分支进入 `L_SA2_loop_N_body`，末尾无条件跳回测试点。
- **嵌套循环各自独立**：进入循环体前把该循环的编号 N 压栈，退出时出栈；
  发放标签时用全局计数器，因此外层与内层拿到不同的 N，互不冲突。

### 2.4 break / continue

- `break` → `<indent>jmp L_SA2_loop_<栈顶 N>_end`
- `continue` → `<indent>jmp L_SA2_loop_<栈顶 N>_cond`

`栈顶 N` 是展开时所在循环栈的最内层循环编号，因此嵌套循环里的 `break` / `continue`
只作用于最内层；嵌套 `if` 不改变栈顶。

### 2.5 终止指令判定（if 与循环共用）

取臂/循环体最后一条“有效行”（跳过空行与 `//` 注释），其首 token 属于
`return` / `jmp` / `br` / `br_null` / `panic` 时视为已终止，不再补 `jmp`。
这是纯词法判断，不做控制流分析、不插入任何值。
注意 `break` / `continue` 本身展开为 `jmp`，因此循环体以它们结尾时不会再补回边。

### 2.6 标签与缩进

生成标签一律写在**列 0**且以大写 `L` 开头（实测 SA 词法只接受 `L...:` 形式的标签，
`__sa2_then_0:` 会被 `sa check` 判为 `ForbiddenSyntax`）；生成的 `br` / `jmp` 继承对应
结构化行的缩进；块内原始行**逐字透传**（含其原缩进与注释）。

### 2.7 为什么这样展开

- `br` 是 SA 已有的条件跳转，`jmp` 是 SA 已有的无条件跳转，标签是 SA 已有的标签；
  因此展开结果就是普通 SA 文本，可过 `sa check`。
- 不生成 phi 或合并值：SA 没有 phi，跨臂的值合并需要栈槽，属于新语义，本期明确不支持。
  需要跨臂/跨迭代传值的程序请手写栈槽（`stack_alloc`/`store`/`load`），这些 SA 行会被原样透传。
- 展开器不判断分支是否可达、不补 `return`、不补 `!`。若汇合标签后没有任何语句或终止指令，
  SA 会报 `FallthroughForbidden`——这是 SA2 源程序的结构错误，不是展开器错误。

## 3. 边界（撞到即停下报告，不猜测、不降级）

展开器遇到以下任一情况立即以非零码退出并打印 `error: ...`，不产出半成品：

- `while` / `for` 缺 `{`、写成 `while(` / `for(`、条件不是单个标识符；
- `break` / `continue` 不在任何循环内（含循环外的嵌套 `if` 内），或带多余 token；
- `if` 后缺 `{`、孤立 `}`、孤立 `else`、`} else` 不是 `} else {`；
- 块内出现列 0 裸标签；
- 输入包含保留前缀 `L_SA2_`（注释也算）；
- 花括号不配对 / 文件结束前块未闭合。

## 4. 本期不做

- 自动补 `!`（下一期）。
- C 风格 `for (init; cond; step)` 糖（本期 `for` 只是 `while` 的同义关键字，
  init/step 由普通 SA 行书写）。
- 表达式条件、类型推导、闭包、字符串糖（永久铁规）。
- 编译器 / 全管线集成（展开器是独立原型工具）。
