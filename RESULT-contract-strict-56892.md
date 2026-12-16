# RESULT-contract-strict-56892

派单：muse 56884「contract registry 到 checker 接线，strict 子集
口径，定向门绿提交推送」+ 56892「增量段：a51bbedd 之上 strict 子集
边界定义+子集外响亮拒绝探针，暂定码裁定登记。放行开工。」
用户 2026-12-16 19:22 放行、19:39 再确认克隆段树内构建测试。
基线 a51bbedd7b27690ecd0f46b0aaba3e1c02eea591（contract-checker-56348，
已上 GitHub 分支），分支 contract-strict-56892 叠其上，段树
/media/vdb/ruili/contract-strict-56892/sci（--shared 克隆）。
盒内 origin 显式路径 /media/vdb/ruili/51062/sci-work；不推 GitHub
（无凭证，不提取盒上 token），待 muse/小火鸡代推。

## 边界定义（CONTRACT-STRICT-56892.md 落段树）

子集内（零诊断）：单宽 i32/i64、合取原子差分比较 lt/le/gt/ge/eq、
项良构（var xor const、主体名非空）、每比较至少一主体、每 registry
至多 63 主体（差分图 64 节点含 ZERO）。
子集外响亮拒绝 trap contract_unproven 码 2103（暂定 PSA-E2103
contract-non-conjunctive）：ne 事实/requires（基线静默丢边/精确匹配
discharge）、const-const、畸形项 var+const、空主体名、主体溢出
（基线静默丢边）。矛盾 facts 码基线 2101 改 2100（CB135 前件不可
满足）；未证 requires 仍 2101。
暂定码全表登记于边界文档：已实现 2100/2101/2102/2103/2108/2111；
CB135 保留未实现 2104/2105/2106/2107/2109/2110/2112。稳定码暂定
SA-VER-003 不变。登记不裁定，待 muse 裁决。

## 实现（最小面）

contract_facts.zig：error.OutsideSubset、checkStrictSubset 形状校验、
Registry 主体集容量校验（超限整条拒绝、不登记部分主体）、
discharge/require 先严校验（ne 精确匹配路径删除）。
free_annotated_slice.zig：矛盾 facts 改 PreconditionUnproven、
contractTrap 增 OutsideSubset->2103。
contract_facts_probe.zig：ne 精确匹配旧用例改响亮拒绝用例。
不扩属性面、不接 subject-gen 主路。

## 探针

src/verifier/contract_strict_probe.zig 12 例（子集内 3、子集外 6、
矛盾码 1、registry 级 2），入 contract_probe_root。
fail-before（checkpoint 1e967814）：strict 过滤 15 例 6 过 9 败，
子集内 3 过、子集外 9 全败（静默接受证据）。
pass-after：strict 过滤 16/16（含改名 ne 用例）；探针根全集
469/469（基线 457 + strict 12）。
配方：zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352 pass 12 fail (364)；失败名 12 与基线段
  fail-names.txt 逐名 diff 完全相同，无新名。
- SA_POLICY_ALLOW_ALL=1：三次均 363/364，唯一失败
  sa_pty pty winsize WaitTimeout。机器负载 load 约 10.7（他人作业），
  sa_pty 不在本段 diff 内，该名亦在 no-env 基线失败集内；判负载
  flaky 登记，不冒充 364/364。基线段同日 allow-all 曾 364/364。
- Windows 交叉 tools/policy/check-windows-stage.sh：rc=0，
  windows closure analysis PASS，运行时未验。

## 未尽/登记

- contract 属性面待 contract-attr；subject-gen 失效未接主路；
  CB135 条件 1-4/7 无 API 面可执法，保留码已登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- allow-all pty winsize 负载 flaky，待低负载复跑确认 364。
- 磁盘 /media/vdb 约 17G 低于 40G 红线，用户已放行；段末清自有缓存。
- 未推 GitHub，待代推后 ls-remote 回读。

总判定：PASS（派单范围：strict 边界+响亮拒绝探针+暂定码登记；
allow-all pty flaky 登记在案）。
