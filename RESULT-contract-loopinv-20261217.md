# RESULT contract-loopinv-20261217

contract loop invariant 段（muse 58677 派单，用户 2026-12-17
10:21 exact-scope 放行，基线 9b08c6ae contract-cfgbody-20261217）。
判定：PASS（派单范围：回边 body 路径 + 循环不变式检查最小面）。

## 提交链

分支 contract-loopinv-20261217 叠 9b08c6ae：checkpoint
036950fe916b521560caf4e0b8f26ca4cd05fe27（探针先推盒内
origin 回读）→ 实现
c2c82dc0cb30b77dd140b2b995be9bf9044686a0 → 本 RESULT
提交。推盒内 origin /media/vdb/ruili/51062/sci-work，
ls-remote 回读一致。未推 GitHub，未提取盒上 token。

## 形态

CONTRACT-LOOPINV-20261217.md 落段树。body 模式恰一条回边时
以绑定 @ensures 为循环不变式归纳检查，不变式点在回边指令
处：零次迭代路径（入口→return 不穿越回边）按 cfgbody 路径
语义 discharge；建立段（入口→回边指令首达）义务 ensures
去 ret 原子；保持段（回边目标→回边指令）入口事实
requires+ensures（去 ret）义务 ensures 去 ret；退出路径
（loop 头→return 不穿越回边）入口事实 requires+ensures
（去 ret）义务全 ensures、ret 绑 return。任一段未 discharge
响亮拒绝（E2101/E2108/E2100/E2103 既有暂定码）。多回边
（嵌套循环）/try/early_return/panic/目标不可解析/路径超
64/指令超 4096 回退 reverify 线性保守扫描，过拒不误收。
无环 body 枚举与 cfgbody 一致。main 模式、strict 子集、
暂定码不变；无属性无摘要零变化。实现
free_annotated_slice.zig enumerateCfgPaths 回边预扫 +
CfgWalk entry/preserve/exit 三趟 + checkContract 按
CfgPath kind 调入口事实/义务，+290/-17（含文档与 cfgbody
探针 loop 例期望更新）。

## 探针

11 例入 contract_probe_root（contract_loopinv_probe.zig）：
建立/保持/退出过、loop 头 store br 回边过、不变式未建立
E2101、保持破坏 E2101、保持一臂破坏 E2101、退出证伪
E2101、requires 保留零次迭代过、嵌套循环保守 E2101、
ret+subject 混合 ensures 过、嵌套摘要保持过、第二
subject 保持破坏 E2101。cfgbody loop 例改期望过（归纳
discharge）。fail-before（基线 9b08c6ae）：5 FAIL（诚实
过拒），6 例回归 OK。pass-after 11/11；探针根全集
558/558（547 + 11）。配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与基线
  十二名一致（fs_watch x2、mysql、pty x3、net x4、
  mkdir_p、open_create_excl），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0，error 行 0。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-loopinv-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 嵌套循环（多回边）维持保守线性扫描，诚实嵌套循环
  callee 过拒；try/early_return/panic body、超路径/指令
  上限、目标不可解析同回退。
- 不变式即绑定 @ensures（建立/保持去 ret 原子）；循环需
  强于 ensures 的不变式（如每轮重建的本地量供退出
  return 依赖）过拒，用户书写不变式面需单独裁定。
- 循环体内 return 由入口趟（首轮同体段）检查，保持趟
  在该处截断；退出路径自 loop 头出发，可在不变式假设
  下重走回边指令前体指令。
- const-credit 只覆盖 offset +0 store/atomic_store 与
  ensures subject 平面 const assignment；memset/memcpy
  目标、非零 offset、算术重建、ret 经本地 const 过拒。
- 嵌套 ptr 委托 body 层 memory_leak 先于 contract
  检查；嵌套 credit 以标量 subject 探针覆盖。
- 无 body 的程序化摘要（外部 callee）E2103 拒绝；外部
  信任面需单独裁定。
- 同名重复摘要对流内第一个 body 复验，call 点亦用第一
  个摘要。
- 裸标量 subject 实参过失效、别名表全指令流一张、typed
  借用 body 层拒、多函数全局合并保守承前登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现十一分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、本段头。

磁盘：开工可用 27,576,668,160 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：循环不变式最小面）。
