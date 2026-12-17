# RESULT contract-callee-20261217

段：contract callee summary（muse 58484 派单，用户
2026-12-17 09:06 exact-scope 放行，基线 5a14d649）。分支
contract-callee-20261217 叠 5a14d649，段树
/media/vdb/ruili/contract-callee-20261217/sci。

## 提交链

- checkpoint f5d97900a3726cd5974979b203b31880796306f8
  （探针，先推盒内 origin 回读）
- 实现 1c47f8a4（全哈希见回报）
- 本 RESULT 提交（头，见回报）
推盒内 origin /media/vdb/ruili/51062/sci-work，ls-remote
回读一致。未推 GitHub，未提取盒上 token。

## 形态

CONTRACT-CALLEE-20261217.md 落段树。被调用函数前的
@requires/@ensures 属性行成为该 callee 摘要（关联函数名与
形参名），不再全局合并；未被调用函数前的属性行保持
contract-attr 入口契约全局合并不变。call 点：代入后的
callee @requires 须先由调用方事实 discharge，未证 E2100，
requires 原子含未绑定名 E2103 响亮拒绝不跳过；subject
实参按 contract-call 失效；代入后的 callee @ensures 随后
签发为新事实，恢复被 ensures 重建的调用方谓词，弱 ensures
不恢复强事实（stale 精确引用仍 E2108）。形参代入位置实参
根名（别名先解析），ret 代入结果绑定名；不可代入的
ensures 原子跳过，保守失效保留。无摘要 callee 与
call_indirect 维持无条件失效。strict/暂定码不变；无属性
零变化；有摘要时即使调用方 facts/requires 皆空也查
requires，不静默放行。实现：VerifyOptions 加
contract_callees（reg_state_change.zig
ContractCalleeSummary），free_annotated_slice.zig 属性提取
绑定被调用函数头、checkContractOnce call 处
discharge→失效→签发，+365/-11（含文档）。

## 探针

8 例入 contract_probe_root（contract_callee_probe.zig）：
ensures 重建 subject 谓词恢复事实、弱 ensures E2108、
requires 满足+ensures 保事实、requires 未满足 E2100、
无摘要 callee E2108、借用别名实参 ensures 恢复、ret
ensures 绑结果名、ensures 涉他名 E2108。fail-before
（基线 5a14d649）：5 例 FAIL（恢复/满足/别名/ret 过失效
误拒，requires 未满足报 E2108 而非 E2100），3 例回归 OK。
pass-after：8/8；探针根全集 526/526（基线 518 + 8）。
配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（12 fail），12 失败名与基线
  十二名一致（fs_watch x2、mysql、pty x3、net x4、
  mkdir_p、open_create_excl），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0，无失败名。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-callee-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 摘要受信任、不对 callee body 复验（CB135 模块化契约
  假设）；同流内逐 callee body 对其摘要验证待后段，此前
  body 违反自身 @ensures 的 callee 可恢复其已破坏的
  调用方事实，登记明示。
- 被调用的入口函数前属性行绑为摘要而非入口事实；递归
  入口契约失去全局合并（可能响亮过拒，不静默误收）。
- 裸标量 subject 实参过失效承 contract-call；别名表全
  指令流一张、typed 借用 body 层拒、多函数全局合并/全
  body 失效扫描保守承前登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现八分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  本段头。

磁盘：开工可用 33,903,607,808 B，收尾见回报（清自己
缓存约 345M）。总判定：PASS（派单范围：callee 摘要
最小面）。
