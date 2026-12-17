# RESULT contract-dominator-20261217

contract dominator interval determination 段（muse 58957
派单，用户 2026-12-17 11:50 exact-scope 放行，基线
f5b222a3 contract-otherloop-20261217）。判定：PASS（派单
范围：dominator 判定最小面）。

## 提交链

分支 contract-dominator-20261217 叠 f5b222a3：checkpoint
40e83e9c7efe1f4069e9adbf9ff282444562721c（探针先推盒内
origin 回读）→ 实现
783ab71d03649711a104edb6065fca374dee08b4 → 本 RESULT
提交（含 CONTRACT-DOMINATOR-20261217.md）。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-DOMINATOR-20261217.md 落段树。enclosing 判定改
为合取：head 区间严格包含 AND enclosing head 在 body CFG
支配 enclosed head（入口为 body 首指令，每条到 enclosed
head 的路径都过 enclosing head）。满足时 enclosing 原子
并入 enclosed 段两侧（入口假设+段尾义务配对），与
otherloop 一致。无支配依据既不假设也不欠：区间外跳转
直入 enclosed head、跳入 enclosed body 越过 head、兄弟
循环跳入 enclosed，均不假设不欠 enclosing 原子——退出
证明需 enclosing 原子现响亮 trap，不再靠无依据假设
通过；enclosed body 销毁 enclosing subject 不再因
enclosing 循环从未进入的义务 trap。不可达 enclosed head
不被支配（body 层先拒死代码形态 fallthrough_forbidden）。
body 内任一跳转/分支目标不可解析则全部 enclosing 配对
保守移除。区间包含仍必需：区间重叠、outer 支配 inner
但不包含其区间时无假设（登记的精度限制，不静默放宽）。
真嵌套、传递嵌套、兄弟循环、plain @invariant、call 点、
退出/零次迭代全 ensures 义务、线性回退（回边超四条/
try/early_return/panic/超上限/目标不可解析，义务仍并入
全部不变式原子）不变。无每循环不变式、main 模式、
strict 子集、暂定码不变；无属性无摘要零变化；dominators
仅在有每循环不变式时计算。实现 free_annotated_slice.zig
cfgSuccessors/bodyDominators（Cooper-Harvey-Kennedy 迭代
idom，不可达 idom -1）/dominatesHead，
appendLoopAtomsWithEnclosing 要求区间包含且支配；
checkContract 每 body 段集算一次。实现提交 +208/-11
（含探针修正）。

## 探针

9 例入 contract_probe_root（contract_dominator_probe.zig）：
bypass 跳入内层不欠外层原子过、bypass 跳入内层退出需
外层原子 trap E2101、跳入内层 body 越过 head 退出需外层
原子 trap E2101、兄弟跳入内层不欠外层原子过、真嵌套
退出需外层不变式过、真嵌套外层在内层销毁 trap E2101、
顶层兄弟循环互不假设 trap E2101、跳到外层 head 保留
enclosing 假设过、区间重叠 outer 支配 inner 仍无假设
trap E2101。fail-before（基线 f5b222a3）：2 例不欠原子
过拒、2 例假设静默通过，共 4 FAIL，608/612，基线 603
全过。pass-after 9/9；探针根全集 612/612（603 + 9）。
配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash），11
  失败名为基线十二名子集（fs_watch x2、mysql、pty x2、
  net x4、mkdir_p、open_create_excl；缺 pty echo 即 crash
  项），无新名。日志 unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：首轮 362/364（sa_pty winsize、
  exec failure 两名，pty flaky），第二轮 rc=0 364/364。
  日志 unit-allowall.log、unit-allowall2.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-dominator-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 区间包含仍与支配合取必需：区间重叠、outer 支配 inner
  但不包含其区间时无 enclosing 配对。以支配单独判定是
  精度放宽，待后段裁定。
- enclosing 不变式仅在 enclosed 循环后建立、或在
  enclosed 循环内销毁后重建，仍 trap：enclosing 不变式
  必须在 enclosed head 到达时成立。
- 回边超四条/try/early_return/panic/超上限/目标不可
  解析维持线性保守扫描，诚实每循环 callee 过拒。
- head 趟入口事实含 @requires 与 ensures/不变式假设
  （承 loopinv/nestloop/userinv/perloop/otherloop）；
  requires 谓词涉及 body 改写 subject 时假设 loop 头
  保留，未复核。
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
  token。代推队列现十六分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、6a62d0b0、f5b222a3、本段头。

磁盘：开工可用 23,727,710,208 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：dominator 判定最小面）。
