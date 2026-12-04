# RESULT-ASM-OPT-BASIC（CB 57 段）

## 改了什么

- 新增 `src/emit_x86/peephole.zig`：流式 GNU-as 文本过滤层（单行 lookahead，固定缓冲，无逐行堆分配）。
- `src/emit_x86/mod.zig`：新增 `emitSourceWithOpts`；`emitSource` / `emitSourceEx` 保持原签名并走全关路径。发射期在 `emitBinary` 加字面量折叠、字面量操作数直接进 ALU 指令、`mul` 正 2 的幂改 `shlq`。
- CLI：`--asm-opt=off|basic`（`--asm-opt off|basic` 同义），只接在 `build-asm`；缺值 `SA-CLI-023`、非法值 `SA-CLI-024`，不静默回退。缺省 `off`。
- 实现提交：`27aba71c` + `9e6a9628`（lookahead 双发修复）（分支 `asm-opt-basic`，基于 `c5041cb8`）。

## 提交号

- 实现：`27aba71c` — `asm: add opt-in block-local peephole layer (CB seg-57)`
- 修复：`9e6a9628` — `asm opt: fix lookahead double-emission in peephole filter`
- 本文档：`6968790f`（初次）与随后的同步更新提交。

## 设计要点

1. **冗余 mov 消除**：`movq %rax, %rax` 自移动删除；紧邻的同一字面量/寄存器→同一寄存器的重复 `mov` 删除第二条；`movq %reg,MEM` 紧跟 `movq MEM,%reg` 时转发（同 reg 删除 load，异 reg 改写成 `movq %src,%dst`）。`movl %eax,%eax` **不删**（它会零扩展高 32 位）。
   - 设计形态（未跑发射验证）：`movq $5,%rax; movq $5,%rax` → `movq $5,%rax`；`movq %rcx,-8(%rbp); movq -8(%rbp),%rax` → `movq %rcx,-8(%rbp); movq %rcx,%rax`。
2. **常量折叠/传播（块内，发射期）**：两字面量 `add/sub/mul/and/or/xor/neg/not/shl/lshr/ashr/shr/比较` 直接折成一条 `movq $res,%rax`（按 64 位回绕、`shl/lshr/ashr` 计数掩码 6 位，比较输出 0/1）。单字面量在 imm32/imm8 可编码范围内直接进 `addq/subq/andq/orq/xorq` 与 shift；`mul` 的正 2 的幂改成 `shlq $n,%rax`（左操作数情形先算右操作数进 `%rcx` 再左移并搬回 `%rax`）。**常量除法/取余不折叠**（登记：原 `idiv` 对除零/溢出会陷，折叠会抹掉该行为）。
3. **死发射消除**：`jmp L` 紧邻 `L:` → 删 jmp（落到下一条等价）；`jmp L`→`jmp M` 穿线仅当 L 来自源码级扫描、整个函数体内 `L:` 后只有一条 `jmp M`（映射在函数发射前建好，目标保留同函数前缀，循环链最多保留一跳）。
4. **冗余栈槽重载消除**：同一流内记住"某 MEM 的值当前仍在 `%rax`"，后面同一 MEM 再 load 到 `%rax` 且中间只有 `cmpq`/`testq` 时删除；其它一切指令（含标签、跳转、call、任意内存操作）都清空该事实。故意做得保守：宁可漏删，不可误删。
5. **开关与回归对照**：`off` 时完全不构造 Filter，`emitBinary` 的 `opt_config.const_fold` 也为假，发射路径与改动前逐字节同构（供主会话做关配置对照）。`basic` 时四项全开；暂不提供逐项 CLI 子开关，若某项编译耗时 >5% 由主会话在代码里关掉该项并登记。
6. **实现位置选择**：后端逐行写文本，没有 IR 指令对象；所以做文本过滤而不是改发射顺序——不碰寄存器分配器、不做全局数据流，且能在 `off` 时做到零开销、零字节变化。

## 已知风险

- **未验**：按主会话 2026-12-05 新规，本段只写代码，未跑测试套件、基准、长构建、语料四联判读、编译耗时对照与三栏微形对拍；这些数字必须由主会话在 25024 盒上补齐。RESULT 中不含任何测试结论。
- 缺省 `off` 是因为在等价性/耗时缺实测前，默认开会把所有既有 build-asm 基线一次性改掉；证据到位后可由主会话改默认值。
- `mul` → `shlq` 改变 CF/OF；后端生成的条件码消费总在 `cmpq`/`testq` 之后，但 `$...$` 内联 asm 若读上一条 ALU 的 OF/CF 会失真——语料若有此形状需回归。
- 常量除法/取余未做（已登记）；`shr` 在 u32 宽度且无符号分支后多一条 `movl %eax,%eax` 的路径不传播；字面量超出 imm32/imm8 时不传播。
- 重载消除只在 `cmpq`/`testq` 之间保留事实，收益可能很有限；超过 1024 字节的行跳过跨行规则（原样透传）。
- `opt_config` 为模块级可变状态；build-asm 发射是单线程路径，但若未来给 asm 后端引入并行发射需改成按调用传递。
- 跳穿线依赖源码扫描的 label→jmp 关系；若宏展开/内联 asm 在源标签与 `jmp` 之间插入了发射指令，映射可能不准（本后端当前不产生该形状，仍需语料确认）。

## 交付证据（未跑验证，仅仓库状态）

```text
$ git log --oneline -4
9e6a9628 asm opt: fix lookahead double-emission in peephole filter
6968790f docs: RESULT-ASM-OPT-BASIC (CB seg-57, implementation 27aba71c)
27aba71c asm: add opt-in block-local peephole layer (CB seg-57)
c5041cb8 REF-BACKEDGE: pre-scan loop headers so backedge phi checks survive snapshot eviction

$ ls -l src/emit_x86/peephole.zig src/emit_x86/mod.zig src/emit_options.zig \
        src/cli/types.zig src/cli/options.zig src/cli/errors.zig \
        src/cli/dispatch.zig src/cli/build_exe.zig src/cli/help.zig RESULT-ASM-OPT-BASIC.md
-rw-r--r-- 1 ctyun ctyun   5120 12月  5 07:31 RESULT-ASM-OPT-BASIC.md
-rw-r--r-- 1 ctyun ctyun  45998 12月  5 07:30 src/cli/build_exe.zig
-rw-r--r-- 1 ctyun ctyun  36973 12月  5 07:30 src/cli/dispatch.zig
-rw-r--r-- 1 ctyun ctyun  21255 12月  5 07:30 src/cli/errors.zig
-rw-r--r-- 1 ctyun ctyun  44073 12月  5 07:30 src/cli/help.zig
-rw-r--r-- 1 ctyun ctyun   8237 12月  5 07:30 src/cli/options.zig
-rw-r--r-- 1 ctyun ctyun  19237 12月  5 07:30 src/cli/types.zig
-rw-r--r-- 1 ctyun ctyun   2116 12月  5 07:29 src/emit_options.zig
-rw-r--r-- 1 ctyun ctyun 124614 12月  5 07:29 src/emit_x86/mod.zig
-rw-r--r-- 1 ctyun ctyun  13488 12月  5 07:31 src/emit_x86/peephole.zig

（未跟踪的 experiments/asm_exp/53b_*、experiments/sa2/ 非本段产出，未纳入提交。）
```
