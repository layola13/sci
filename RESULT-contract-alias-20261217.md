# RESULT contract-alias-20261217

段：contract alias write-through（muse 58395 派单，用户
2026-12-17 08:35 exact-scope 放行，基线 88ea9092）。
分支 contract-alias-20261217 叠 88ea9092，段树
/media/vdb/ruili/contract-alias-20261217/sci。

## 提交链

- checkpoint e12f3ea64e4e944f7e2eb93709b972d6807ddd3d
  （探针，先推盒内 origin 回读）
- 实现 423b1e3ccce30d47afeef595672cb1c692d51a73
- 本 RESULT 提交（头，见回报）
推盒内 origin /media/vdb/ruili/51062/sci-work，ls-remote
回读一致。未推 GitHub，未提取盒上 token。

## 形态

CONTRACT-ALIAS-20261217.md 落段树。借用绑定 y = &x 登记
别名 y -> x（扫描序）；写穿指令（store/atomic_store/
memcpy/memset/memmove/transfer 目的地）命名别名时经别名表
传递解析（借用链 z = &y，环上限）到根名，根名是 contract
subject 则 generation bump 失效，与直接写一致。只读别名
load、别名 move/release 消费、经他人别名写不失效。
stale 精确引用 E2108、断链 E2101 不变；strict/暂定码
不变；无属性零变化。实现：free_annotated_slice.zig
checkContractOnce 失效扫描加别名表（borrowAliasBind /
resolveAliasRoot / isWriteThroughKind），+81/-11。

形态探查登记：ptr subject 别名写穿原被 !x release 失效与
memory_leak 双重覆盖；标量 subject 别名写穿为静默误收面。
ptr 拷贝别名 use_after_move、别名重绑定
register_redefinition、typed 借用 unknown_register、
transfer 经借用 transfer_into_borrow 均 body 层响亮拒绝。

## 探针

8 例入 contract_probe_root（contract_alias_probe.zig）：
store/memset/atomic_store/memcpy/借用链写穿应 E2108，
只读 load 与他人别名写应活，ptr subject 回归 E2108。
fail-before（基线 88ea9092）：5 例写穿静默误收 FAIL
（verify OK，TestUnexpectedResult），只读/他人/ptr 3 例 OK。
pass-after：8/8；探针根全集 510/510（基线 502 + 8）。
配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash pty ABRT），
  12 失败名与基线十二名一致（fs_watch x2、mysql、pty x3、
  net x4、mkdir_p、open_create_excl），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0。
- Windows 交叉 tools/policy/check-windows-stage.sh
  （ABS_WORKDIR=段目录/windows-work）：rc=0，windows closure
  analysis PASS，运行时未验。

## 未尽/登记

- 别名表全指令流一张（跨函数保守：同名别名可过失效，
  不欠失效）；typed 借用绑定 body 层拒未解析；
  call 传参写穿跨函数不在本段；多函数属性全局合并/
  全 body 失效扫描保守承 contract-ret。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现六分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、本段头。

总判定：PASS（派单范围：别名/借用写穿失效识别最小面）。
