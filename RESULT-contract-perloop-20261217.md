# RESULT contract-perloop-20261217

contract per-loop distinct invariants 段（muse 58825 派单，
用户 2026-12-17 11:12 exact-scope 放行 + 11:21 放行处理
段树，基线 d55e5e1d contract-userinv-20261217）。判定：
PASS（派单范围：每循环不同不变式最小面）。

## 提交链

分支 contract-perloop-20261217 叠 d55e5e1d：checkpoint
d5adb01dd488f6282af75e19433ac64a3a437f70（探针先推盒内
origin 回读）→ 实现
f17613a3ae6290f49722a4693565ea9c2d15b0fc → 本 RESULT
提交（含 CONTRACT-PERLOOP-20261217.md）。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-PERLOOP-20261217.md 落段树。@invariant 拼写已
批准（muse 58825），派单未定每循环绑定语法；最小形态取
@invariant(LABEL, P) 挂被调用函数声明前，绑定到 callee
body 内以 LABEL 为 head 的循环（比较式无逗号，标识符加
逗号无歧义），绑定形态登记待 muse 裁定。plain
@invariant(P) 仍适用于每条回边（userinv 不变）。复验时
段义务 = ensures 去 ret + plain 不变式 + 段尾回边 head
绑定的原子（双目标皆回边则两 head 原子并入）；head 趟
段入口事实 = requires + ensures 去 ret + plain 不变式 +
段首 head 绑定的原子；退出与零次迭代义务仍全 ensures。
其他循环原子在段内既不欠也不假设（保守：退出证明需外层
不变式、内层建立需外层假设时响亮过拒）。同 label 多行
合取合并。call 点不变（内部命题，不签发调用方）。每循环
subject 享 plain 不变式 subject 同等 const-credit/taint。
线性回退（回边超四条/try/early_return/panic/超上限/
目标不可解析）义务并入全部不变式原子，过拒不误收。
畸形响亮拒绝：label 非 callee body 内 loop head（未知
label 或无回边指向）E2103，析取/单 &|/ne/畸形 E2103，
ret 入不变式 E2100，未绑定名 E2103，未被调用函数前或
无后续函数的每循环不变式 E2103，程序化
contract_loop_invariants 在 main 模式同 E2103。无每循环
不变式行为不变；main 模式、strict 子集、暂定码不变；
无属性无摘要零变化。实现 reg_state_change.zig
ContractLoopInvariant + ContractCalleeSummary.
loop_invariants + VerifyOptions.contract_loop_invariants，
free_annotated_slice.zig parseAttrLine label 前缀、属性
提取绑定、复验 head label 与 bound 名检查、CfgPath
head/back 标签、checkContract 分段原子选择与回退合并、
isEnsuresSubject/constFalsifiesEnsures 覆盖每循环
subject；+397/-65（含文档 121 行）。

## 探针

14 例入 contract_probe_root（contract_perloop_probe.zig）：
嵌套不同不变式诚实过（内层 local 在外层段销毁）、内层
保持破坏 E2101、外层保持破坏 E2101、内层未建立 E2101、
未知 label E2103、label 非 loop head E2103、ret 入每
循环不变式 E2100、未绑定名 E2103、未被调用函数 E2103、
plain 与每循环混合过、退出推不出 ensures E2101、析取
每循环不变式 E2103、同 label 两行合并过、仅内层不变式
外层 ensures-only 过。fail-before（基线 d55e5e1d）：
label 形态不可解析（原子含逗号），4 例诚实 E2103 过拒、
5 例 trap 码不符（实得 E2103），共 9 FAIL，586/595，
基线 581 全过。pass-after 14/14；探针根全集 595/595
（581 + 14）。配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与
  userinv 基线 unit-noenv.log 逐名 diff 空
  （FAILSET_IDENTICAL：fs_watch x2、mysql、pty x3、
  net x4、mkdir_p、open_create_excl），无新名。日志
  unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：rc=0，364/364。日志
  unit-allowall.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-perloop-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- @invariant(LABEL, P) 绑定形态待 muse 裁定（@invariant
  拼写已批准，muse 58825）；改形态只动解析前缀与提取
  绑定。
- 段内其他循环原子既不欠也不假设：退出需外层不变式、
  内层建立需外层假设时过拒。
- 回边超四条/try/early_return/panic/超上限/目标不可
  解析维持线性保守扫描，诚实每循环 callee 过拒。
- head 趟入口事实含 @requires 与 ensures/不变式假设
  （承 loopinv/nestloop/userinv）；requires 谓词涉及
  body 改写 subject 时假设 loop 头保留，未复核。
- const-credit 只覆盖 offset +0 store/atomic_store 与
  平面 const assignment；memset/memcpy 目标、非零
  offset、算术重建、ret 经本地 const 过拒。
- 嵌套 ptr 委托 body 层 memory_leak 先于 contract
  检查。
- 无 body 程序化摘要（外部 callee）E2103 拒绝（带不
  带不变式原子同）；外部信任面需单独裁定。
- 同名重复摘要对流内第一个 body 复验，call 点亦用
  第一个摘要。
- 裸标量 subject 实参过失效、别名表全指令流一张、
  typed 借用 body 层拒、多函数全局合并保守承前登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现十四分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、本段头。

磁盘：开工可用 22,060,482,560 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：每循环不同不变式最小
面）。
