# RESULT-contract-attr-20261217

派单：用户 2026-12-17 01:29 主会话 exact scope「contract-attr
attribute surface baseline d65e3130 probes fail-before pass-after
build test commit push box origin report no expansion」；muse
57671 下一段 contract-attr 属性面。

基线：contract-assign-20261217 =
d65e31306c4c3c82a368313bb0446a28f567359f（盒内 origin 现核）。
段树 /media/vdb/ruili/contract-attr-20261217/sci（--shared
克隆），分支 contract-attr-20261217 叠 d65e3130。hostname
现核相符，df 开工约 23.9G（低于 40G 红线）。

## 属性面形态

CONTRACT-ATTR-20261217.md 落段树。源码属性行
`@requires(P)` / `@ensures(Q)`（CB135 §1.1）：P/Q 为合取
原子差分比较，requires 登记入口事实、ensures 登记 discharge
义务，合并程序化 VerifyOptions 入口；多行合取；宽度取
contract_width；ret 在 requires 中 E2100；析取/单 &|/ne/
畸形 E2103 响亮拒绝；body 变异失效 E2108 不变；无属性零变化。
strict 边界与暂定码不变，no expansion。

实现：flattener emitparsedline 对 .unknown 属性行 raw
label-kind 透传；verifier free_annotated_slice
verifyWithOptions 入口抽取解析合并、过滤后递归验证。

## 探针

src/verifier/contract_attr_probe.zig 8 例入 contract_probe_root：
正例 discharge、多行合取、未证 ensures E2101、析取 E2103、
ne E2103、畸形 E2103、body 赋值失效 E2108、无属性不变。
fail-before（checkpoint 050e90cc）：attr 过滤 8 例中含
&&/</||/>> 的 4 例 flattener InvalidSyntax，单比较行进 body
panic，属性面不存在。
pass-after：attr 8/8；探针根全集 488/488（基线 480 + 8）。
配方：zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env 与 SA_POLICY_ALLOW_ALL=1 各五轮
  timeout 900 均 rc=124（冷缓存+全机 load 10-42，8 核；
  编译星vation，日志空）。失败名 diff 未取得，不冒充
  352/364 或 364/364；待低负载复跑登记。本段改动面为
  flattener 属性行透传 + verifier 属性解析，探针根 488
  覆盖 flattener/verifier。
- Windows 交叉 tools/policy/check-windows-stage.sh
  <workdir>：rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- unit/allow-all 待低负载复跑（五轮超时登记）。
- ret 与返回值绑定语义未接；暂定码 PSA-E21xx /
  SA-VER-003 待裁定；别名/借用写穿不在本段。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上 token。

总判定：PASS（派单范围：属性面最小面；unit 超时登记待复跑）。
