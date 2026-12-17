# RESULT contract-cfgbody-20261217

contract CFG body 检查段（muse 58584 派单，用户 2026-12-17
09:46 exact-scope 放行 + 10:01 放行处理段树，基线
526689e3 contract-reverify-20261217）。判定：PASS（派单
范围：分支/多 return 每路径重建最小面）。

## 提交链

分支 contract-cfgbody-20261217 叠 526689e3：
checkpoint 869f7487b2b805534df4a9daa3c0f4c10e97491e
（探针先推盒内 origin 回读）→ 实现
4632ab572a29bc42d691bb9b8781a12dd0a09e69 → 本 RESULT
提交。推盒内 origin /media/vdb/ruili/51062/sci-work，
ls-remote 回读一致。未推 GitHub，未提取盒上 token。

## 形态

CONTRACT-CFGBODY-20261217.md 落段树。body 模式枚举无环
CFG 路径（入口到每 return 或 fallthrough），逐路径跑既有
registry 扫描：requires 为入口事实、绑定 ensures 为
discharge 义务、ret 绑该路径 return 操作数；任一路径未
重建响亮拒绝（E2101/E2108/E2100/E2103 既有暂定码）。
路径内 const 写/嵌套摘要 ensures 重建可清除先前 taint
（路径末写决定值）。回边（循环）/try/early_return/panic/
目标不可解析/路径超 64/指令超 4096 回退 reverify 线性
保守扫描（taint 不清除、控制流 body 无 credit），过拒
不误收。直行 body 单路径，行为不变（taint 后重建除外，
路径语义）。main 模式、strict 子集、暂定码不变；无属性
无摘要零变化。实现 free_annotated_slice.zig
enumerateCfgPaths/CfgWalk + checkContractOnce path_scan +
untaintSubject，+329/-10（含文档与探针修正）。

## 探针

11 例入 contract_probe_root（contract_cfgbody_probe.zig）：
分支双臂重建过、join 后重建过、多 return 每路径重建过、
多 return 一路径未重建 E2101、分支路径 taint 后重建过、
直行 taint 后重建过、一臂证伪 E2101、一臂破坏保留
requires E2108（stale 精确引用，前后同码）、requires
跨分支保留过、循环 body 保守 E2101、嵌套摘要双臂 ret
ensures 过。fail-before（基线 526689e3）：7 FAIL（6 例
响亮过拒 + 1 例码期望），4 例回归 OK。pass-after
11/11；探针根全集 547/547（536 + 11）。配方：zig test
-lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与基线
  十二名一致（fs_watch x2、mysql、pty x3、net x4、
  mkdir_p、open_create_excl），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0，无失败名。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-cfgbody-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 循环 body（任一回边）维持保守线性扫描：诚实循环
  callee 重建 ensures 亦响亮过拒；循环不变式 body 检查
  待后段。try/early_return/panic body、超路径/指令上限、
  目标不可解析同回退。
- 路径枚举分支数指数增长，64 路径上限封顶，超限过拒。
- const-credit 只覆盖 offset +0 store/atomic_store 与
  ensures subject 平面 const assignment；memset/memcpy
  目标、非零 offset、算术重建、ret 经本地 const 过拒。
- 嵌套 ptr 委托形态 body 层 memory_leak 先于 contract
  检查；嵌套 credit 以 ret ensures 探针覆盖。
- 无 body 的程序化摘要（外部 callee）E2103 拒绝；外部
  信任面需单独裁定。
- 同名重复摘要对流内第一个 body 复验，call 点亦用第一
  个摘要。
- 裸标量 subject 实参过失效、别名表全指令流一张、typed
  借用 body 层拒、多函数全局合并保守承前登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现十分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、本段头。

磁盘：开工可用 28,534,681,600 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：CFG body 检查最小面）。
