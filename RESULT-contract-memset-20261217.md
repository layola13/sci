# RESULT contract-memset-20261217

contract memset nonzero-byte establishment 段（muse 59261
派单，用户 2026-12-17 13:27 exact-scope 放行，基线
36577f34 contract-memcpy-20261217）。判定：PASS（派单
范围：memset 非零 byte 建立最小面）。

## 提交链

分支 contract-memset-20261217 叠 36577f34：checkpoint
2b3b5bd43d2f1649a346d89de80b24ed1e0e89ef（探针先推盒内
origin 回读）→ 探针修正 8b23e7eb（byte -1 探针 harness
floor、falsifying 改分支臂形态，修正形态 fail-before
复验）→ 实现 d370bc79 → 本 RESULT 提交。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-MEMSET-20261217.md（112 行）落段树。信用只给扫描序
可证明的值：memset dst, <byte>, <len> 目标 offset +0、byte
可解析常数（字面量或本扫描绑定本地名）、len 可解析常数覆盖
contract 宽度（i32 4B/i64 8B）时建立 byte 跨宽度重复值，
byte 截断低 8 位（SA memset 原语降 llvm.memset 语义：257
同 byte 1、-1 建立 -1），符号 wrap 同机器值；len 超宽度仍
建立。建立值走既有通道：直行目标名记录 pointee 常数
（memcpy 自 memset 非零源链式建立）、借用别名目标信用根
subject 不记录根 pointee、falsifying byte 在该路径响亮
trap。短长度、未知 byte、目标 offset 非零不建立。真嵌套、
兄弟、plain @invariant、@invariant(LABEL, P)、enclosing
判定、call 点、退出/零次迭代全 ensures 义务、线性回退、
strict 子集、暂定码不变；无属性无摘要零变化；main 模式
memset 目标仍只失效，建立信用为 body 模式 ensures 重建
（与 store/memcpy 同）。实现 free_annotated_slice.zig
constWriteValue memset 臂（byte != 0 拒绝改为低 8 位截断 +
宽度重复 + 符号 wrap）。全段 +456/-7（含探针与文档）。

一例既有探针编码旧残差，checkpoint 内更新：
contract_memcpy_probe "source memset nonzero after
establishment E2101"（ensures p >= 0）改为 "source memset
nonzero overwrites proven value E2101"（ensures p == 5）：
memset 现建立重复 byte 值、memcpy 信用之、falsify p == 5；
基线与本段后均 E2101（基线因不建立、本段因建立 falsifying
值）。

## 探针

16 例入 contract_probe_root（contract_memset_probe.zig）：
i64 宽度 byte 1/127/-1/257（截断）、byte 与 len 经本地
常数、i32 宽度 byte 1/-1、len 超 i32 宽度、memcpy 自
memset 非零源、借用别名目标信用根 subject 以精确值
ensures 过；短 i64 len、短 i32 len、未知 byte、目标
offset、falsifying byte 分支臂均 E2101。fail-before（基线
36577f34，修正形态复验）：11 例正例过拒，共 11 FAIL，
649/660，基线 644 全过（falsifying 臂例两侧均 trap）。
pass-after 16/16；探针根全集 660/660（644 + 16）。配方：
zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与
  memcpy 基线逐名 diff 空（fs_watch x2、mysql、pty x3、
  net x4、mkdir_p、open_create_excl），无新名。日志
  unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：首轮 rc=0 364/364。日志
  unit-allowall.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-memset-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 借用别名源不建立（别名槽值追踪不是 pointee 证明）；
  memcpy 不交叠 offset 目标仍 taint（不交叠保持只覆盖
  store/atomic_store）。
- subject 相对重建与其他算子过拒；循环 head 前建立的
  pointee/本地常数在 preserve/exit 段扫描内不可见（表按
  扫描隔离）。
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
  token。代推队列现十九分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、6a62d0b0、f5b222a3、7993651f、49dbd269、
  36577f34、本段头。

磁盘：开工可用 18,938,032,128 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：memset 非零 byte 建立
最小面）。
