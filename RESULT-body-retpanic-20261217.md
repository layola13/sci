# RESULT-body-retpanic-20261217

派单：muse 58159「contract-ret 入账。下一段修 body 层
return 名操作数 panic 残差，探针 fail-before pass-after，
门绿提交」；用户 2026-12-17 08:13 主会话 exact scope
「body return-name panic fix baseline b80032f6 probes
fail-before pass-after build test commit push box origin
report no expansion」。

基线：contract-ret-20261217 =
b80032f63dfbbaa6e18f9168b6da5379b6e8d81d（盒内 origin
现核）。段树 /media/vdb/ruili/body-retpanic-20261217/sci
（--shared 克隆），分支 body-retpanic-20261217 叠
b80032f6。hostname 现核相符，df 开工可用
22,711,885,824 B（96%，低于红线）。

## 根因

contract-ret 登记：return 名操作数不在属性行中时 body
验证 panic（armReturn union 访问，
verify_body_arms_call_return.zig:313）。现核根因两层：

1. flattener 属性行透传只在 classified kind=.unknown 时
   触发。含 >=、<=、== 的属性行被 classifier 分类为
   assign 并分配寄存器，推后后续寄存器 id；verifier 过滤
   属性行后，return 的参数/body 名 reg id 在符号表里
   解析不到（dump 实证：无属性 return x 为 reg 0，有
   @requires(x>=0)/@ensures(ret>=0) 后为 reg 3）。
2. armReturn .reg 分支 fallback 访问 operands[0].text，
   union 字段 panic；仅改 fallback 后转为
   unknown_register，治标不治本。

## 修复

- src/flattener/emitparsedline.zig：emitParsedLine 入口
  分类前判 @requires/@ensures 前缀，直接 raw label-kind
  透传（与 .unknown 分支同形态），不分配寄存器。
- src/verifier/verify_body_arms_call_return.zig:313：
  .reg 分支 fallback 改空串，永不读 .text 字段。
strict 边界与暂定码不变，no expansion；无属性零变化。

## 探针

src/verifier/body_retpanic_probe.zig 6 例入
contract_probe_root：参数直返无属性、body 绑定名返回
无属性、属性行含名回归、参数入口事实经 ret 传递
（contract-ret 登记待补）、参数返回违反 ensures
E2101、常量返回回归。
fail-before（checkpoint 0e5e87bb）：前 3 例 OK，参数
入口事实传递例 panic 原文「access of union field
'text' while field 'reg' is active」at
verify_body_arms_call_return.zig:313，ABRT，后 2 例
未跑到。checkpoint 已推盒内 origin 回读。
pass-after：6/6；探针根全集 502/502（基线 496 + 6）。
配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364，12 失败名与基线十二名
  一致（fs_watch x2、mysql、pty x3、net x4、mkdir_p、
  open_create_excl），无新名。attr/ret 两段多轮超时
  登记的失败名 diff 本段取得。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0。
- Windows 交叉 tools/policy/check-windows-stage.sh：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- 多函数属性全局合并、return 扫全指令流逐点 discharge
  （保守）；失效扫描全 body（保守）。承 contract-ret。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定；别名/借用
  写穿不在本段。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现五分支：4472577f、d65e3130、
  9ea219f0、b80032f6、本段头。

总判定：PASS（派单范围：body return 名操作数 panic
修复 + 参数入口事实经 ret 传递探针）。
