# RESULT contract-otherloop-20261217

contract other-loop atoms 段（muse 58907 派单，用户
2026-12-17 11:35 放行，基线 6a62d0b0
contract-perloop-20261217）。判定：PASS（派单范围：段内
其他循环原子假设/义务最小面）。

## 提交链

分支 contract-otherloop-20261217 叠 6a62d0b0：checkpoint
15a514177d796899427aebbd3d066abaed7474d4（探针先推盒内
origin 回读）→ 实现
576e38a97548fb5dfc6a520d7e1dbaa5213d2e30 → 本 RESULT
提交（含 CONTRACT-OTHERLOOP-20261217.md）。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-OTHERLOOP-20261217.md 落段树（104 行）。@invariant
(LABEL, P) 形态已采纳（muse 58907）。loop head 区间为
[head label 指令, 最后一条指向它的回边指令]；一 head 区间
严格包含另一 head 区间时，enclosing head 绑定原子并入
enclosed head 的段两侧：段首为 enclosed head 的保持/退出段
入口事实假设 enclosing 原子，段尾回边指向 enclosed head
的建立/保持段义务欠 enclosing 原子。假设与义务配对：
enclosing 不变式必须在 enclosed head 到达时成立并跨
enclosed 迭代保持，退出证明可用外层不变式、内层建立可用
外层假设，但无覆盖建立/保持段的原子永不假设。随之的
纪律：enclosing 不变式仅在 enclosed 循环之后建立、或在
enclosed 循环内销毁后在循环外重建，现响亮 trap（它在
enclosed head 到达时不成立）。嵌套传递（三层：最内段
假设并欠两层 enclosing 原子）。兄弟循环（区间互不包含，
含重叠不嵌套）互不欠不假设，perloop 行为不变。退出与
零次迭代义务仍全 ensures；call 点不变（内部命题，不签发
调用方）；plain @invariant(P) 仍适用于每条回边；线性回退
（回边超四条/try/early_return/panic/超上限/目标不可解析）
义务仍并入全部不变式原子。无每循环不变式、main 模式、
strict 子集、暂定码不变；无属性无摘要零变化。实现
free_annotated_slice.zig loopHeadIntervals/headEncloses/
appendLoopAtomsWithEnclosing 与 checkContract 分段原子选择
（含 enclosing head，每 label 每段一次）；+246/-8（含文档
104 行）。

## 探针

8 例入 contract_probe_root（contract_otherloop_probe.zig）：
退出需外层不变式过、外层不变式在内层销毁且退出返回其
subject trap E2101、外层不变式跨内层迭代未保持 trap
E2101、兄弟内层建立需外层假设过、顶层兄弟循环互不假设
trap E2101、三层退出需祖父不变式过、内层建立自外层 head
过、外层不变式仅在内层循环后建立 trap E2101。
fail-before（基线 6a62d0b0）：3 例诚实假设过拒 E2101、
2 例纪律例静默通过，共 5 FAIL，598/603，基线 595 全过。
pass-after 8/8；探针根全集 603/603（595 + 8）。配方：
zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash），11 失败
  名为基线十二名子集（fs_watch x2、mysql、pty x2、net x4、
  mkdir_p、open_create_excl；缺 pty echo 即 crash 项），与
  perloop 基线 unit-noenv.log 逐名 diff 仅此一项，无新名。
  日志 unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：首轮 362/364（sa_pty winsize、
  exec failure 两名），第二轮 363/364 唯一失败 sa_pty
  winsize（pty flaky，与本段改动无关；两轮上限到，未取得
  364/364，如实登记）。日志 unit-allowall.log、
  unit-allowall2.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-otherloop-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- enclosing 判定为句法区间包含；经区间外跳转进入的循环
  其 head 段仍得 enclosing 假设，首次到达路线由穿过它的
  entry/enclosing-head 段覆盖——无 dominator 分析。
- enclosing 不变式仅在 enclosed 循环后建立、或在 enclosed
  循环内销毁后重建，现 trap：enclosing 不变式必须在
  enclosed head 到达时成立。
- 回边超四条/try/early_return/panic/超上限/目标不可
  解析维持线性保守扫描，诚实每循环 callee 过拒。
- head 趟入口事实含 @requires 与 ensures/不变式假设
  （承 loopinv/nestloop/userinv/perloop）；requires 谓词
  涉及 body 改写 subject 时假设 loop 头保留，未复核。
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
  token。代推队列现十五分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、6a62d0b0、本段头。

磁盘：开工可用 18,493,210,624 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：段内其他循环原子假设/
义务最小面）。
