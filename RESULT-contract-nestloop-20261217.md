# RESULT contract-nestloop-20261217

contract nested loop multi-back-edge invariant 段（muse 58742
派单，用户 2026-12-17 10:37 exact-scope 放行，基线 dad28c47
contract-loopinv-20261217）。判定：PASS（派单范围：嵌套循环
多回边不变式最小面）。

## 提交链

分支 contract-nestloop-20261217 叠 dad28c47：checkpoint
621ff802d0aef3127bc2c68e21c4d85d17a7d9a4（探针先推盒内
origin 回读）→ 实现
4a37f8c95ba70978a800f7be01fc0327f41ecbff → 本 RESULT
提交（含 CONTRACT-NESTLOOP-20261217.md）。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-NESTLOOP-20261217.md 落段树。body 模式至多四条回边
时以绑定 @ensures 为每条回边指令处的不变式归纳检查：入口趟
到达回边记录建立段（requires 入口事实、义务 ensures 去
ret）、到达 return 记录零次迭代 acyclic 路径；每 distinct
回边目标一趟 head 趟，到达回边记录保持段（requires+ensures
入口事实、义务 ensures 去 ret）、到达 return 记录退出路径
（义务全 ensures、ret 绑 return）。穿越回边指令只沿非回边
前向目标继续，段可穿越内层回边到达外层；每段义务即
ensures 本身，内层多轮后到达外层回边由内层 head 趟段
（保持+退出）覆盖。任一段未 discharge 响亮拒绝
（E2101/E2108/E2100/E2103 既有暂定码）。回边超四条
/try/early_return/panic/目标不可解析/路径超 64/指令超
4096 回退 reverify 线性保守扫描，过拒不误收。无环与单回边
枚举与 cfgbody/loopinv 一致（loopinv preserve/exit 两趟合并
为 head 趟，段集相同）。main 模式、strict 子集、暂定码不
变；无属性无摘要零变化。实现 free_annotated_slice.zig
enumerateCfgPaths 回边/头预扫（max_back_edges=4）+ CfgWalk
entry/head 两模式，+77/-54（实现提交）+ 文档 116 行 +
loopinv nested 探针期望更新为过。

## 探针

11 例入 contract_probe_root（contract_nestloop_probe.zig）：
双层嵌套诚实过、内层破坏 E2101、外层保持破坏 E2101、内层
零次迭代过、退出证伪 E2101、同 head 双回边过、三层嵌套诚
实过、内层一臂破坏 E2101、ret+subject 混合过、超回边上限
（五条）保守 E2101、requires 保留零次迭代过。loopinv
nested 例改期望过（多回边归纳 discharge）。fail-before
（基线 dad28c47）：6 FAIL（诚实过拒），5 例回归 OK。
pass-after 11/11；探针根全集 569/569（558 + 11）。配方：
zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash pty ABRT），
  12 失败名与基线十二名一致（fs_watch x2、mysql、pty x3、
  net x4、mkdir_p、open_create_excl），无新名。首跑 SSH
  断线，远端进程续跑完成，日志 unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：首轮 363/364，唯一失败 sa_ssh_test
  （ssh flaky 家族，与本段 verifier 改动无关）；第二轮
  rc=0，364/364。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-nestloop-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 回边超四条维持保守线性扫描，诚实 callee 过拒；
  try/early_return/panic body、超路径/指令上限、目标不可
  解析同回退。
- 不变式即绑定 @ensures（建立/保持去 ret 原子）；循环需
  强于 ensures 的不变式（如每轮重建的本地量供退出
  return 依赖）过拒，用户书写不变式面需单独裁定。
- head 趟入口事实含 @requires 与 ensures 假设（承 loopinv
  段）；requires 谓词涉及 body 改写的 subject 时假设其在
  loop 头保留，本段未复核。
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
  token。代推队列现十二分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、本段头。

磁盘：开工可用 25,845,571,584 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：嵌套循环多回边不变式
最小面）。
