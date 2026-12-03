# SA2 第 25 段：string 字面量糖（R2219 复议 9-0 通过 `B_string_only`；Vec 仍拒）

分支 `sa2`，起点 `c9023dee`（第 24 段落地头），**只本地提交、不 push**。
本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增 §66–70、
新验收脚本 / 语料，并对两个旧 accept 脚本追加新形态排除项；
未动编译器与 SA 管线其他部分。既有未提交残留
`experiments/asm_exp/RESULT_ALL_DEMOS.md` 的改动与 `experiments/sa2/bloat_survey.py`
未碰、不纳入提交；Python 复跑产生的 `__pycache__` 已清除。

## 0. 结论摘要

1. 选定语法：`s = "abcd"` / `let s = "abcd"` 构造，`n = s.len` / `p = s.ptr`
   整条赋值右值取字段；传函数沿用既有 `call @f(s)`，无新调用语法。
   理由与拒绝台账见 `SA2-DESIGN.md` §66–70。
2. 下降为 c07 手写形状：`@const ... = utf8:"..."` + `stack_alloc Slice_SIZE`
   + `Slice_ptr` / `Slice_len` 两个 store，偏移取 `slice.sal` 现行布局
   （+0 / +8），转义按 `utf8:` 常量解码后的**字节数**发 `Slice_len`。
3. 验收全绿：`zig test` **108/108**（95 基线 + 13 新增）；八期
   7/11/8/8/6/7 + harden1 8/8 + harden2 9/9 + memaddr 14/14 + let 12/12
   + const 118/0 + struct 131/0 + 新 string **135/0** 均不退化。
4. 配对例 `c07_string.sugar.sa2` 作者行 **19 → 16**（SLA 11）：构造段
   5 → 1 行，整文件只降 3 行，**未达到「明显向 11 靠拢」**，如实登记为缺口（§4）。
5. 梯子复跑仍为 **13,406 / 41,998 = 31.92%**，增量 **0 行 / 0 pt**。
   第 22 段量得的 +2.34 pt 是天花板，不是承诺值（§5）。
6. Vec 糖**未实现**：R2219 维持拒绝，36–44% 操作点无同函数接收者声明，
   须类型追踪；本段零 Vec 形态进入糖层。

## 1. 选定语法、下降规则与转义口径

完整设计见 `SA2-DESIGN.md` §66–70。要点：

- 字面量只覆盖「构造 + len/ptr 取用 + 传函数」这一被量过的 c07 语义。
  `FORMAT_BEGIN` / `FORMAT_PUSH_BYTES` 是库协议，不进糖层，展开器不生成任何
  `FORMAT_*` 指令。
- `.len` / `.ptr` 的接收者必须**此前在本块或外层块由字面量构造绑定过**，
  否则 `StringNotLiteralBound` 响亮拒绝；这是 Vec 被拒的「同函数接收者声明」
  条件的等价约束，不引入类型追踪。函数参数（如 c07 的 `@take(sl: ptr)`）
  保持手写 `load sl+Slice_len`。
- 字量降低固定五行（`<indent>` 为原行缩进，N 为全文件确定性计数器）：

  ```
  @const __sa2_str_N = utf8:"abcd"
  s = stack_alloc Slice_SIZE
  __sa2_str_N_p = &__sa2_str_N
  store s+Slice_ptr, __sa2_str_N_p as ptr
  store s+Slice_len, 4 as u64
  ```

  与手写 c07 逐指令同形，唯一文本差异是生成名 `__sa2_str_N` /
  `__sa2_str_N_p`（手写侧为 `SLA_STR_0` / `p`）；不复用用户命名空间，
  `__sa2_` 保留前缀仍由既有 `ReservedPrefix` 挡在输入端。
- 转义集合与 `src/common/const_decl.zig:decodeQuotedBytes` 精确一致：
  `\\`、`\"`、`\n`、`\r`、`\t`、`\0`、`\xHH`。`Slice_len` 发**解码后字节数**，
  例如 `"a\n\0\x41\\\"\t\r"` → 8，`""` → 0。集合外转义 →
  `StringEscapeUnsupported`；解码后非合法 UTF-8（如 `\xFF`）→
  `StringLiteralInvalidUtf8`；两者均带源行号 rc=1，与 `sa check` 对 `utf8:`
  常量的 `InvalidLiteral` / `InvalidUtf8` 口径一致。
- 非字面量表达式（拼接、`call @f("x")`、`call @format("x")`、`if "x" == y`、
  `.len` 出现在混合表达式 / call 实参）一律响亮拒绝，**不静默降级为手工协议**。
  `utf8:"..."` 与 `@import "..."` 作为 SA 原生文本跳过扫描。

## 2. 实现落点（仅 `src/sa2/expand.zig`）

| 位置 | 内容 |
|---|---|
| `:116–118` | `Ctx.string_scopes` / `Ctx.string_counter` |
| `:1917–2151` | `StringBinding` / `StringScope`、作用域查找、字面量识别、转义解码、字段访问识别、五行下降、坏上下文扫描、具名错误 |
| `:2396–2399` | `parseBlock` 中块的 push/pop（与 const / struct 同规则） |
| `:2499–2533` | `parseBlock` 集成：先于 if/loop/store/表达式层消费糖，之后做坏上下文扫描 |
| `:2878` | `expander_version = "sa2-expand-v6"` |
| `:4495–4655` | 13 个 `segment25` 单元测试 |

`SA2-DESIGN.md` 新增 §66–70。未碰 `let` / `const` / struct / 表达式层既有规则；
`accept_const.sh:112–114` 与 `accept_struct.sh:125–127` 仅追加新形态排除项。

## 3. 逐项验收结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **108/108**（95 基线 + 13 `segment25` 用例：字节形状、let/裸赋值同形、len/ptr 精确下降、转义字节数、空串、多次取用、原生 `utf8:` 透传、坏转义、非字面量表达、format 不进糖、未绑定接收者、坏上下文、块作用域、确定性） |
| `bash experiments/sa2/accept_string.sh` | **135/0**：4 正例 + 1 c07 配对例 + 10 负例 + 114 份全量对照 + 6 份边界件状态一致 |
| 八期验收 | `accept.sh` 7/7、`accept_s2.sh` 11/11、`accept_ternary.sh` 8/8、`accept_expr.sh` 8/8、`accept_bitwise.sh` 6/6、`accept_unsigned.sh` 7/7 |
| harden | `harden1/check.sh` 8/8、`harden2/check.sh` 9/9（8 文件 check ok + runtime `(32, "")` 一致） |
| memaddr / let / const / struct | 14/14、12/12、**118/0**、131/0，均不退化 |
| 全量无新形态对照 | 以 `c9023dee` 的 v5 展开器为基准：114 份可展开既有 `.sa2` + 6 份边界件逐字节一致，零差异 |
| 三利用率文件复跑 | `util/account.py`：`hashmap` / `binary_heap` / `vec_deque` 均 `verify=true`、探针 `(32, "")`，台账逐字节未变 |
| `sa check` / `sa run` | `basic`=5、`escape`=9、`empty`=1、`multiuse`=6；c07 糖化例与手写例 check ok 且退出码同为 5 |

新正例（均在 `examples/string/`）：`basic`(5)、`escape`(9)、`empty`(1)、
`multiuse`(6)。配对例 `compare/c07_string.sugar.sa2` →
`.sugar.expanded.sa` 与提交产物逐字节一致，check ok，exit=5。
10 个负例：bad_escape、invalid_utf8、concat、call_arg、format_arg、
unbound_len、nonliteral_ptr、mixed_expr、if_condition、unterminated，
全部 rc=1 且带错误名与源行号。

## 4. c07 作者行数（题目指定的对照口径）

作者行 = 去空行 / 去纯注释行（与第 24 段同口径）：

| 形态 | 作者行 |
|---|---:|
| SLA 原版（`compare/c07_string.sla`） | **11** |
| SA2 手写原版（`compare/c07_string.sa2`） | **19** |
| SA2 新糖版（`compare/c07_string.sugar.sa2`） | **16** |

构造段本身由 **5 行**（`@const` + `stack_alloc` + `&const` + 2 `store`）降到
**1 行** `s = "abcd"`；整文件 19 → 16，**未达到「明显向 11 靠拢」**。
如实登记原因：配对例刻意保留一行 `n = s.len` 以展示 len 取用（c07 的取用发生在
`@take` 里），而 `@take` 的 `sl` 是函数参数、无字面量构造声明，本段不放行
参数上的 `.len`（否则就是 Vec 被拒时点名的接收者类型追踪）；不为凑行数偷偷加糖。
这是本段唯一未完全达标的用户期望项，留待后续单独裁决。

## 5. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / **25** | **13,406** | **31.92%** |

第 25 段 **0 行 / 0 pt 变化**：探底 `.sa2` 语料里没有用新糖改写的 string 行，
不把新形态倒算成既有语料解锁。第 22 段测得的 981 行 / +2.34 pt 是**上限**，
本段未据此承诺涨幅，也未为数字放宽任何既有边界。

## 6. 失败 / 缺口登记

1. **作者行数未明显向 11 靠拢**（整文件 19→16）：见 §4，构造段 5→1 是本糖的
   实际收益；参数接收者 `.len` 不在范围。
2. **展开产物非逐字节等于手写 c07**：指令序列同形，只有生成常量名 / 临时名
   不同（`__sa2_str_N` vs `SLA_STR_0` / `p`）。这是避免与用户标识符撞名的
   必要选择，已用配对例的 committed expansion + exit=5 证明语义一致。
3. **转义只覆盖七种**：集合外一律拒绝，与 `utf8:` 常量语义一致；`\xHH` 解码后
   若非合法 UTF-8 同样拒绝。
4. **只许整条赋值右值**：`.len` / `.ptr` 在条件、call 实参、混合表达式、函数
   参数上一律拒绝；拼接 / 运行时构造 / format 实参字面量一律拒绝。
5. **Vec 未实现**：R2219 9-0 维持拒绝（36–44% 操作点无同函数接收者声明），
   本段零 Vec 糖、零 Vec 覆盖率主张。
6. 既有边界（浮点、`EXPAND`、构造期 owned 值等）一概不放宽；本段没有已知失败用例。

## 7. 重活避让记录

动手前查了 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`：Sunny 的 prim_set 段
于 11:46 报 frozen 基线独占，11:55 报 frozen 169/169 完成并转 dr4 基线
（预计 15–30 分钟），本段作业期间 dr4 基线仍在跑。全程只做轻量操作：
单文件 `zig build-exe` 探针、单文件 `sa check` / `sa run`、`zig test` 单模块、
Python 源码扫描（`ladder.py`、`util/account.py`）。**未**启动全量 `zig build`、
`sa sla check` fresh check 或逐 mod 二分，未触碰 `HEAVY-RUN.lock`。
盒上另有他人短时 `sa build` 探针进程，均非本段启动。
