# RESULT contract-negoffset-20261217

contract negative offset conservative pricing implementation
段（muse 59340 派单，用户 2026-12-17 14:04 exact-scope
放行，基线 883b8aa1 contract-memset-20261217）。判定：PASS
（派单范围：negative offset 保守定价最小面）。

## 提交链

分支 contract-negoffset-20261217 叠 883b8aa1：checkpoint
56905ff3573673e7cdbd2a42c8ffdd36f25063c3（探针先推盒内
origin 回读）→ 实现 f952e405（探针修正含内：atomic_store
负形态改钉 forbidden_syntax）→ 本 RESULT 提交。推盒内
origin /media/vdb/ruili/51062/sci-work，ls-remote 回读
一致。未推 GitHub，未提取盒上 token。

## 定价发现与形态

CONTRACT-NEGOFFSET-20261217.md（84 行）落段树。SA 表面
语法无负 offset 地址形态：parseAddress 只按 '+' 切分、
layout offset 按 u64 解析，store p-16, -1 as i64 在
flattener 即 InvalidSyntax，atomic_store 负形态在 body
verifier 被 atomic 层重解析以 forbidden_syntax 1001 拒。
无前端能发出负 offset；本段只定价 verifier raw_text
形态，不加语法（表面形态需单独裁定，届时继承此处区间
算术）。探针以合法占位 store flatten 后改写该指令
raw_text 直喂 verifier。

负侧不交叠信用：store 负 offset 仅当 as <type> 后缀给出
已知固定字节宽度（i8/u8/bool 1、i16/u16/f16 2、
i32/u32/f32 4、i64/u64/f64/usize/isize/ptr 8、i128/u128
16）且整个写入区间严格结束于 offset +0 之前
（offset + store_width < 0）时保持 subject：不建立不
销毁、无信用无失效/taint，本地常数与 pointee 表项存活，
与正侧同。贴边（== 0）、重叠、无 as 后缀（宽度未知）、
未知类型维持保守 mutation。值本身不必常数，只定价
区间。atomic_store 共用不交叠谓词，但负形态先被
forbidden_syntax 1001 拒，登记不扩。memcpy/memmove/
memset 不交叠负 offset 目标不在面内，仍 taint，与正侧
镜像。实现 free_annotated_slice.zig storeTypeWidth +
disjointOffsetStore 负臂。全段 +406/-6（含探针与文档）。

## 探针

11 例入 contract_probe_root（contract_negoffset_probe.zig）：
负 store as i64 不交叠、区间结束于零前一字节、窄 as
i32 定价、pointee 证明存活以精确值 ensures 过；贴边、
重叠、无后缀、宽 as i128 达零均 E2108；memcpy 负目标
E2108；atomic_store 负形态 forbidden_syntax 1001；表面
语法无负地址形态（flattener InvalidSyntax）。fail-before
（基线 883b8aa1）：5 例正例过拒，共 5 FAIL，666/671，
基线 660 全过。pass-after 11/11；探针根全集 671/671
（660 + 11）。配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash），11
  失败名为基线十二名子集（缺 pty echo 即 crash 项），与
  memset 基线逐名 diff 仅此一项，无新名。日志
  unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：zig build rc=0，测试二进制直跑
  明示 All 364 tests passed（364/364）。日志
  unit-allowall.log / unit-allowall-direct.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-negoffset-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 无负 offset 表面语法；仅 verifier 层定价。atomic_store
  负形态 forbidden_syntax 1001。
- 贴边区间虽字节不交叠仍保守，精度放宽待裁定。
- memcpy/memset 不交叠 offset 目标仍 taint（正负两侧）。
- 借用别名源不建立；subject 相对重建过拒；循环 head
  前 pointee/本地常数段扫描不可见（表按扫描隔离）。
- 支配单独判定精度放宽、外部 callee 摘要 E2103 信任面、
  暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 回边超四条/try/early_return/panic/超上限维持线性保守
  扫描；head 趟 @requires 保留假设承前未复核；嵌套 ptr
  委托 body 层 memory_leak；同名重复摘要对第一个 body
  复验；裸标量实参过失效、别名表跨函数保守、typed
  借用、多函数全局合并承前登记；不同 subject 名按不同
  存储处理承前。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现二十分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、6a62d0b0、f5b222a3、7993651f、49dbd269、
  36577f34、883b8aa1、本段头。

磁盘：开工可用 16,299,782,144 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：negative offset 保守
定价最小面）。
