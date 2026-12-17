# RESULT contract-reverify-20261217

段：contract callee body reverify（muse 58544 派单，用户
2026-12-17 09:28 exact-scope 放行，基线 ea1dea8e）。分支
contract-reverify-20261217 叠 ea1dea8e，段树
/media/vdb/ruili/contract-reverify-20261217/sci。

## 提交链

- checkpoint 49ec25ef891e3b6e2aaba81bf3732f24784beefd
  （探针，先推盒内 origin 回读）
- 探针修正 2f3e56eca42afe690d168b9d7b573ffb20c27f91
  （nested 形态改 ret，ptr 委托 body 层 memory_leak）
- 实现 3b8b04872d077cbe12838e46dd9c5af68b41c5bc
- 本 RESULT 提交（头，见回报）
推盒内 origin /media/vdb/ruili/51062/sci-work，ls-remote
回读一致。未推 GitHub，未提取盒上 token。

## 形态

CONTRACT-REVERIFY-20261217.md 落段树。主扫描前每个 callee
摘要对同流 body 复验一次：@requires 为入口事实、绑定
@ensures 原子（形参/ret）为 discharge 义务，body 不能证明
自身 @ensures 响亮拒绝（未证 E2101、stale 精确 E2108、
矛盾 E2100），不再在 call 点恢复被破坏的调用方事实；无
body 的摘要 E2103 不静默信任；未绑定 ensures 原子与 call
点一致跳过。body 模式 ensures subject 为 contract
subject：直行 body（无 br/br_null/jmp/early_return/try、
至多一个 return）内 const store/assignment 重建
subject == const，嵌套已复验摘要 ensures 提及 subject
亦重建；其余 mutation（非 const 写、非零 offset、控制流
body、无重建 call/call_indirect）taint 至扫描结束，义务
不可 discharge；const 写证伪可求值 ensures 原子亦 taint，
后续好写不重建。body 模式 move/release 消费不是值
mutation（主扫描失效不变）。递归 call 查自身摘要
（归纳），每摘要只复验一次，无复验递归。strict/暂定码
不变；无属性无摘要零变化；诚实 callee 恢复行为不变。
实现 free_annotated_slice.zig checkContract main/body
模式 + reverifyCalleeSummaries + taint/直行/const-credit，
+361/-10（含文档）。

## 探针

10 例入 contract_probe_root（contract_reverify_probe.zig）：
body store 违反 ensures E2101、诚实 const store 恢复、
非 const store E2101、无 requires 无写 ensures E2101、
requires 保留恢复、部分合取违反 E2101、分支单臂重建
E2101、嵌套摘要重建、递归诚实 ret 通过、递归 body
违反 ret E2101。fail-before（基线 ea1dea8e）：6 例 FAIL
（静默信任误收），4 例诚实 OK。pass-after：10/10；探针
根全集 536/536（基线 526 + 10）。配方：zig test -lc
--dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与基线
  十二名一致（fs_watch x2、mysql、pty x3、net x4、
  mkdir_p、open_create_excl），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0，无失败名。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-reverify-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 直行限制保守：诚实分支/多 return callee 每路径重建
  ensures 亦响亮过拒（CFG body 检查待后段）；证伪/非
  const 写后直行重建亦过拒（taint 不清除）。
- const-credit 只覆盖 offset +0 store/atomic_store 与
  ensures subject 平面 const assignment；memset/memcpy
  目标、非零 offset、算术重建、ret 经本地 const 过拒。
- 嵌套 ptr 委托形态（outer 内 call @inner(p)）body 层
  memory_leak 先于 contract 检查；嵌套 credit 以 ret
  ensures 探针覆盖。
- 无 body 的程序化摘要（外部 callee）现 E2103 拒绝而非
  信任；外部摘要信任面需单独裁定。
- 同名重复摘要对流内第一个 body 复验，call 点亦用第一
  个摘要。
- 裸标量 subject 实参过失效、别名表全指令流一张、typed
  借用 body 层拒、多函数全局合并保守承前登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现九分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、本段头。

磁盘：开工可用 30,406,078,464 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：callee body 复验
最小面）。
