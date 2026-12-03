# SA2 第 42 段：trait 契约（checked，零足迹，功能编号 41）

分支 `sa2`，起点 `c5ef0a00`（第 41 段提交），**只本地提交、不 push**。
用户裁定：trait 只是一纸具名契约，全部核对发生在展开期，运行时不留下
任何痕迹。本段只改展开器 `src/sa2/expand.zig`、`SA2-DESIGN.md` 新增
§137–141、新验收脚本 / 语料，以及既有 accept 脚本的新形态排除项。
未动编译器与 SA 管线其他部分。既有未提交残留不碰、不纳入提交。

## 0. 结论摘要

1. **语法**：`trait NAME { fn sig... }` 声明一组方法签名（方法名、非 self
   参数类型、返回类型）；`impl TRAIT for TYPE` 把契约关联到已声明的
   struct / enum。两者都零字节输出。
2. **核对**：整份源文件解析后做一次全文件遍历，检查 impl 的 trait 与类型
   都已声明、无重复 impl、目标类型的方法（第 41 段 struct 块内方法 + 手写
   关联顶层函数 `sa_<Type>_<method>`）覆盖每条签名。缺失或不符都是具名、
   带行号、带方法名的响亮拒绝。
3. **零足迹**：`examples/trait/with.sa2`（trait+impl）与
   `without.sa2`（全部删掉）展开产物**逐字节一致**（29 行 / 29 行，
   `cmp -s` = 0）；两版 `sa check` ok、`sa run` 退出码同为 **47**。
4. **验收全绿**：`zig test` **275/275**（265 基线 + 10 新增 `segment42`）；
   25 个 accept 脚本全部 `fail=0`（新 `accept_trait.sh` **179/0**：
   1 对零足迹正例 + 2 次运行 + 5 负例 + 162 份全量对照 + 9 份同形拒绝）；
   harden1 / harden2 全绿、runtime `(32, "")`；全量无 trait 形态语料
   v18/v19 逐字节一致。
5. **梯子零变化**：13,406 / 41,998 = **31.92%**，0 行 / 0 pt。本段只改作者
   输入形态，不改生成 SA 的协议行，按 §44 纪律不计入分子。

## 1. 语法与拼写（用户要求：定下后写明）

完整设计见 `SA2-DESIGN.md` §137–141。定下的拼写如下：

```
trait Shape {
    fn area(self, k: i64) -> i64
    fn tag(self) -> i64
}
struct P {
    x: i64,
    fn area(self: P, k: i64) -> i64:
        v = self.x
        t = v * k
        !self
        return t
}
@sa_P_tag(self: ptr) -> i64:
L_ENTRY:
    r = load self+0 as i64
    !self
    return r
impl Shape for P
```

- **trait 声明行** `trait NAME {`，多行块，`}` 收尾。每条签名单行，写作
  `fn NAME(self[, param: type, ...]) -> RET`。
- **签名不写接收者类型**：第一参数必须是裸 `self`；类型由 impl 目标给出。
  契约只约束「非 self 参数类型 token 序列」和「返回类型 token」。签名
  **不带行尾 `:`**（那是实现头，会被文件级函数预扫描当成真函数）；写
  `self: P` → `TraitSigSelfTyped`。
- **impl 行** `impl TRAIT for TYPE`，单行，目标必须是已声明的 struct 或
  enum。trait 与 impl 都零字节输出；产生字节的只有类型自己的方法体。
- 本段**不实现**默认方法实现 / 泛型约束 / trait 对象 / vtable（见 §7）。

## 2. 核对规则（展开期，纯只读）

| 步骤 | 规则 | 拒绝名 |
|---|---|---|
| 1 | impl 的 trait 名必须已声明 | `TraitUndeclared` |
| 2 | impl 的目标必须是已声明 struct / enum | `ImplTypeUndeclared` |
| 3 | 同一类型对同一 trait 不得重复 impl | `ImplDuplicate` |
| 4 | 每条 trait 签名都要有同名方法覆盖 | `ImplMissingMethod` |
| 5 | 覆盖方法的参数 / 返回形态必须逐字相符 | `ImplSignatureMismatch` |

- 核对发生在整份源文件解析**之后**的一次全文件遍历（`checkTraitImpls`），
  所以契约可前置于其命名的类型 / 方法，且只读不写 `nodes`。
- 方法来源两类：(a) 第 41 段 struct 块内方法（`ctx.method_defs`，下降名
  `sa_<Type>_<method>`）；(b) 手写关联顶层函数 `sa_<Type>_<method>`
  （`prescanSaFuncs` 捕获签名）。二者已被 seg41 的
  `StructMethodNameCollision` 互斥，不会重复计数。Vec 的 `sa_vec_*`
  因不存在名为 `vec` 的声明类型，永不被当作关联方法。
- 比较时跳过实现侧第一个 `self` 参数；非 self 参数类型 token 序列与返回
  token 都逐字相等才算覆盖。缺 / 不符的方法名进入诊断的 `name '...'`
  （多个以 `, ` 连接），CLI 打印 `error: line N: ...: name '...' (ErrName)`。
- 声明期的拼写错误另有 `TraitMalformed` / `TraitDuplicate` /
  `TraitSigMalformed` / `TraitSigDuplicate` / `TraitSigSelfTyped` /
  `ImplMalformed` / `TraitNotDecl` / `ImplNotStatement`。

## 3. 零足迹证据

| 形态 | 展开 SA | 与对手版字节对照 | `sa check` | `sa run` |
|---|---|---|---|---|
| `with.sa2`（带 trait + impl） | 29 行 | 基准 | ok | 47 |
| `without.sa2`（trait 与 impl 全删） | 29 行 | **零差异**（`cmp -s` = 0） | ok | 47 |

两份源文件除了 trait 块与 impl 行之外逐字相同（含注释）。落盘的
`examples/trait/with.expanded.sa` 与 `without.expanded.sa` 也逐字节相同，
验收脚本同时核对它们没有过期。实现上 trait / impl 行不进 `Node` 流，不改
作用域 / 常量预扫描 / 自动 `!` 状态；`checkTraitImpls` 只读 ctx，故契约
**只能增加检查，绝不能改变生成的代码**。

另以 `zig test` 的 `segment42: trait+impl expands byte-identically to the
contract-free source` 用例在单进程内对拍；`segment42: expansion is
deterministic` 用例连展两次逐字节相同。

## 4. 五个负例（逐个备好、逐个响亮拒绝）

| 负例 | 错误名 | 诊断里的名字 |
|---|---|---|
| 给未声明的 trait 写 impl（`impl Ghost for P`） | `TraitUndeclared` | `Ghost` |
| 给未声明的类型写 impl（`impl T for Q`） | `ImplTypeUndeclared` | `Q` |
| impl 缺方法（trait 要 `f` + `g`，P 只有 `f`） | `ImplMissingMethod` | `g` |
| 方法签名不符（trait `k: i64`，实现 `k: ptr`） | `ImplSignatureMismatch` | `f` |
| 同类型对同 trait 重复 impl | `ImplDuplicate` | `P` |

五例均 rc=1，日志同时含错误名、源行号与 `name '...'`。实际输出见
`experiments/sa2/out/e42-neg-*.log`（验收脚本生成）。

## 5. 验收逐项结果

| 项 | 结果 |
|---|---|
| `zig test src/sa2/expand.zig` | **275/275**（265 基线 + 10 新增 `segment42`） |
| `bash experiments/sa2/accept_trait.sh` | **179/0**：1 对零足迹正例（逐字节 + 产物非过期）+ 2 次 `sa check`/`sa run`（47）+ 5 负例 + 162 全量对照 + 9 同形拒绝 |
| 其余 24 个 accept 脚本 | 全部 `fail=0`：`accept.sh` 7、`accept_s2.sh` 11、`accept_ternary.sh` 8、`accept_expr.sh` 8、`accept_bitwise.sh` 6、`accept_unsigned.sh` 7、`accept_let.sh` 12、`accept_memaddr.sh` 14、`accept_const.sh` 125、`accept_struct.sh` 138、`accept_string.sh` 142、`accept_vec.sh` 143、`accept_struct_field.sh` 137、`accept_call.sh` 155、`accept_sa_block.sh` 155、`accept_buffer_index.sh` 163、`accept_enum.sh` 171、`accept_match.sh` 178、`accept_result.sh` 171、`accept_string_receiver.sh` 136、`accept_entry_label.sh` 132、`accept_loop_cond.sh` 146、`accept_import_fnptr_call.sh` 157、`accept_struct_method.sh` 177 |
| harden | `harden1/check.sh`、`harden2/check.sh` 全绿；runtime `(32, "")` |
| 全量无 trait 形态对照 | 以 `c5ef0a00` 的 v18 展开器为基准：162 份可展开既有 `.sa2` + 9 份同形拒绝件逐字节一致，零差异 |
| `sa check` / native run | 两正例 check ok，`sa run` 均 47 |

**失败名字集合无新增**：既有语料与单测的失败名（若有）保持原样，新增的
错误名只来自本段 trait/impl 负例。

## 6. 梯子覆盖率复跑

命令：`python3 experiments/sa2/ladder.py --probes /home/ctyun/sa2-probe --srcs /home/ctyun/sa_all/sla`

| 状态 | 覆盖行（函数/@test 区，分母 41,678） | 按 41,998 口径 |
|---|---:|---:|
| segment15 | 8,144 | 19.39% |
| segment17 | 8,623 | 20.53% |
| segment19 / 23 / 24 / 25 / 26 / 27 / 28 / 40 / 41 / **42** | **13,406** | **31.92%** |

本段 **0 行 / 0 pt 变化**。trait / impl 只改作者输入形态，不改变生成 SA
的协议行；探底语料没有用 trait 契约改写的 `.sa2`，按 §44 纪律不计入分子。
未为数字放宽任何既有边界。

## 7. 缺口与提议登记

1. **默认方法实现：未做，仅提议**。若将来允许在 trait 块内写带 `self` 的
   方法体并纯下降为一份共享顶层函数（impl 侧同名方法优先、否则回退到契约
   自带实现），仍可保持零足迹——因为下降物只来自"写下的代码"。但那会让
   trait 从"契约"变成"装代码的容器"，与本段裁定冲突，本次**只登记不动手**。
2. **无泛型约束**：trait 不参数化，没有 `<T: Trait>` 一类写法。
3. **无 trait 对象 / vtable**：没有 `dyn Trait`、没有方法表指针；已有第 36 段
   provable fnptr 调用保持不变。
4. **比较是 token 逐字比对**，不做类型等价推断：`i64` 与 `i32`、`ptr` 与
   声明类型名即使底层宽度相同也不算相符。
5. **单文件可证性**：trait、类型、方法表都来自同一 `.sa2` 源文件，不跨
   导入推断归属。既有边界（浮点、构造期 owned 值、`EXPAND` 等）一概不放宽。

## 8. 重活避让记录

动手前查 `/home/ctyun/kit-relay-beacon/inbox/inbox.md`（末尾为最新）：
**小火车**正在跑带 `systemd-run --scope MemoryMax=3G` 护栏的 BISECT 探针，
持有自己的 cgroup scope，未见无护栏重活独占公告，未见 `HEAVY-RUN.lock`。
本段全程轻活：单文件 `zig build-exe` 探针、`zig test src/sa2/expand.zig`
单模块、单文件 expand / `sa check` / `sa run`、Python 源码扫描
（ladder / 对照脚本）。**未**启动无护栏的 `build-exe`、`sa sla check`
fresh check 或逐 mod 二分，未触碰 `HEAVY-RUN.lock`。

## 9. 落盘与提交

- 新增：`experiments/sa2/RESULT-SA2-SEG42.md`（本文件）、
  `experiments/sa2/accept_trait.sh`、
  `experiments/sa2/examples/trait/with.sa2`、
  `experiments/sa2/examples/trait/without.sa2`、
  `experiments/sa2/examples/trait/with.expanded.sa`、
  `experiments/sa2/examples/trait/without.expanded.sa`；
  `SA2-DESIGN.md` 新增 §137–141。
- 修改：`src/sa2/expand.zig`；16 个含全量语料对照的 accept 脚本各追加一条
  新形态排除项（`examples/trait/*`）；第 38/39/40/41 段四条版本断言随
  `expander_version` 更新为 v19（测试名不变）。
- 未碰：其他段原始对照产物与他人残留文件；`__pycache__` 已清除、不入仓。
- 本地提交到分支 `sa2`，提交信息
  `SA2 segment 42: trait contracts (checked, zero-footprint)`，**不 push**；
  完工即停，等主会话验收。
