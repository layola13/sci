# RESULT contract-memcpy-20261217

contract memcpy destination constant establishment 段（muse
59165 派单，用户 2026-12-17 13:02 exact-scope 放行，基线
49dbd269 contract-constcredit-20261217）。判定：PASS（派单
范围：memcpy 目标常数建立最小面）。

## 提交链

分支 contract-memcpy-20261217 叠 49dbd269：checkpoint
4290547a12d360cc06f612dce4625ebf2e19eb3c（探针先推盒内
origin 回读）→ 探针修正 a9b1ac2b（destination-alias 探针
subject x 改 n，harness fact 同名碰撞，修正形态 fail-before
复验）→ 实现 921ea346 → 本 RESULT 提交。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-MEMCPY-20261217.md（118 行）落段树。信用只给扫描序
可证明的值：直行写建立（store/atomic_store 常数、memset
清零覆盖宽度、memcpy/memmove 自已证源）在 offset +0 记录目标
名 pointee 常数（本扫描表，mutation/重绑定/消费/call 实参
使用即遗忘，不交叠正 offset store 不遗忘）；memcpy/memmove
目标 offset +0、源名 offset +0 且非借用别名、长度可解析常数
覆盖 contract 宽度（i32 4B/i64 8B）、源 pointee 已证时建立
该值，直行目标名同时记录 pointee（链式传播），self memcpy
保持已证值。借用别名源读别名槽不建立；标量本地常数不是
pointee 证明；借用别名目标信用别名根 subject 但不记录根
pointee；短/未知长度、非零源/目标 offset、未知源、源建立后
被覆盖或交 call 均不建立。真嵌套、兄弟、plain @invariant、
@invariant(LABEL, P)、enclosing 判定、call 点、退出/零次
迭代全 ensures 义务、线性回退、strict 子集、暂定码不变；
无属性无摘要零变化；main 模式 memcpy 目标仍只失效，建立
信用为 body 模式 ensures 重建（与 store/memset 同）。实现
free_annotated_slice.zig pointee_consts 表 + memCopyValue +
constWriteValue memcpy/memmove 臂。实现提交 +223/-12（含
文档）。

## 探针

17 例入 contract_probe_root（contract_memcpy_probe.zig）：
memcpy/memmove 自 store 建立源、memcpy 自 memset 清零源、
链式 memcpy、长度经本地常数、self memcpy、atomic_store
建立源、借用别名目标信用根 subject 过；短长度、源被未知值
覆盖、源建立后 memset 非零、负源值、源 offset、目标
offset、标量本地常数源、借用别名源、源交 call 均 E2101。
fail-before（基线 49dbd269）：8 例正例过拒，共 8 FAIL，
636/644，基线 627 全过。pass-after 17/17；探针根全集
644/644（627 + 17）。配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与
  constcredit 基线逐名 diff 空（fs_watch x2、mysql、pty x3、
  net x4、mkdir_p、open_create_excl；pty echo 本轮 fail 而非
  crash），无新名。日志 unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：首轮 rc=0 364/364。日志
  unit-allowall.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-memcpy-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 借用别名源不建立（别名槽值追踪不是 pointee 证明）；
  memcpy 不交叠 offset 目标仍 taint（不交叠保持只覆盖
  store/atomic_store）。
- memset 非零 byte 不建立；subject 相对重建与其他算子
  过拒；循环 head 前建立的 pointee/本地常数在
  preserve/exit 段扫描内不可见（表按扫描隔离）。
- 区间包含仍与支配合取必需；支配单独判定精度放宽待
  裁定。
- 回边超四条/try/early_return/panic/超上限/目标不可
  解析维持线性保守扫描，诚实每循环 callee 过拒。
- head 趟入口事实含 @requires 与 ensures/不变式假设；
  requires 谓词涉及 body 改写 subject 时假设 loop 头
  保留，未复核。
- 嵌套 ptr 委托 body 层 memory_leak 先于 contract
  检查。
- 无 body 程序化摘要（外部 callee）E2103 拒绝；外部
  信任面需单独裁定。
- 同名重复摘要对流内第一个 body 复验，call 点亦用
  第一个摘要。
- 裸标量 subject 实参过失效、别名表全指令流一张、
  typed 借用 body 层拒、多函数全局合并保守承前登记；
  不同 subject 名按不同存储处理，承前。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现十八分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、6a62d0b0、f5b222a3、7993651f、49dbd269、
  本段头。

磁盘：开工可用 21,664,284,672 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：memcpy 目标常数建立
最小面）。
