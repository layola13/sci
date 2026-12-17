# RESULT contract-userinv-20261217

contract user-written invariant surface 段（muse 58790 派单，
用户 2026-12-17 10:57 exact-scope 放行，基线 d0bfaa8e
contract-nestloop-20261217）。判定：PASS（派单范围：用户书写
不变式最小面）。

## 提交链

分支 contract-userinv-20261217 叠 d0bfaa8e：checkpoint
ba183084fd01f7ae8a1fd97e92bf01ba0e222012（探针先推盒内
origin 回读）→ 实现
129868b518a6f35e173cf5a628ed93894a21443f → 本 RESULT
提交（含 CONTRACT-USERINV-20261217.md）。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-USERINV-20261217.md 落段树。派单未定语法，CB135
无不变式书写形态（只有同族 @requires/@ensures，§1.1）；
最小形态取同族属性行 @invariant(P) 挂被调用函数声明前，
拼写登记待 muse 裁定。绑定不变式原子并入 ensures（去
ret）作每条回边指令处归纳不变式：建立/保持段义务含
不变式，head/退出段入口事实含不变式假设，退出与零次
迭代义务仍全 ensures。强于 ensures 的不变式（每轮重建
本地量供退出 return）现可验，同 body 无 @invariant 仍
E2101 过拒。call 点不变（不变式内部命题，不签发调用
方）。不变式 subject 享 ensures subject 同等 const-credit
/taint（含退出/零次迭代段）。线性回退（回边超四条
/try/early_return/panic/超上限/目标不可解析）义务并入
不变式原子，过拒不误收。畸形响亮拒绝：析取/单 &|/ne/
畸形 E2103，ret 入不变式 E2100，未绑定名（非形参且
body 无赋值/改写）E2103，未被调用函数前或无后续函数
的 @invariant E2103（仅 callee 复验面，永不作入口
假设），程序化 contract_invariant 在 main 模式同 E2103。
flattener 对 @invariant 行分类前 raw passthrough（同
@requires/@ensures，body-retpanic 教训）。无 @invariant
行为不变；main 模式、strict 子集、暂定码不变；无属性
无摘要零变化。实现 reg_state_change.zig
ContractCalleeSummary.invariant + VerifyOptions.
contract_invariant，emitparsedline.zig passthrough 两处，
free_annotated_slice.zig 属性提取绑定、复验 bound 名
检查、checkContract 分段义务/事实与回退义务合并、
isEnsuresSubject/constFalsifiesEnsures 覆盖不变式
subject；+264/-18（含文档 129 行与探针修正）。

## 探针

12 例入 contract_probe_root（contract_userinv_probe.zig）：
强不变式诚实循环过、同 body 无不变式 E2101 过拒、
不变式未建立 E2101、保持破坏 E2101、退出推不出
ensures E2101、析取不变式 E2103、ret 入不变式 E2100、
未绑定名 E2103、入口函数不变式 E2103、嵌套循环强
不变式过、不变式合取 ensures subject 过、未建立且
有零次迭代出口仍拒 E2108（stale 精确）。fail-before
（基线 d0bfaa8e）：@invariant 行非属性行，被分类
assign 分配寄存器，body 层 panic index out of bounds
ABRT（首探针即崩）。pass-after 12/12；探针根全集
581/581（569 + 12）。配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与
  基线十二名一致（fs_watch x2、mysql、pty x3、net x4、
  mkdir_p、open_create_excl），无新名。日志 unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：rc=0，364/364。日志
  unit-allowall.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-userinv-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- @invariant 拼写待 muse 裁定（CB135 无形态，取同族
  最小面）；改拼写只动解析前缀。
- 回边超四条/try/early_return/panic/超上限/目标不可
  解析维持线性保守扫描，诚实用户不变式 callee 过拒。
- 不变式全 body 一条合取；每循环不同不变式（内层强于
  外层）不可表达，需要时过拒。
- head 趟入口事实含 @requires 与 ensures/不变式假设
  （承 loopinv/nestloop）；requires 谓词涉及 body 改写
  subject 时假设 loop 头保留，未复核。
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
  token。代推队列现十三分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  本段头。

磁盘：开工可用 23,488,872,448 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：用户书写不变式最小
面）。
