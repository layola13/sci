# RESULT-contract-checker-56348

派单：muse 56348「cookie PASS 收悉。注册表接 checker 开工：registry
7317a6b2 接入 checker 主路径，探针+allow-all，提交分支报。」
用户 2026-12-16 13:14 主会话放行 exact scope。基线 contract-sa-facts
7317a6b235312d7b8f68990ae57028c0da5bb49b，分支 contract-checker-56348
叠其上，段树 /media/vdb/ruili/contract-checker-56348/sci。
盒内 origin 为显式路径 /media/vdb/ruili/51062/sci-work（树内 origin
remote 是 GitHub 地址，本段不推 GitHub，待 muse 代推）。

## 接入面（最小面，不发明新语义）

SA 尚无 contract 属性面（待 contract-attr），故接入面为 checker 主路
API：VerifyOptions 新增 contract_width（默认 i64）/ contract_facts /
contract_requires。verifyWithOptions 在 body 验证通过后（及空指令路径）
调用 checkContract：以 checker stamp 签发全部 facts，矛盾 facts 拒绝，
逐条 require discharge；失败返回 trap contract_unproven，trap_code 沿用
contract_facts 暂定 PSA-E21xx（2100/2101/2102/2108/2111），stable code
暂定 SA-VER-003。无 contract 选项时零行为变化。contract 选项与 body
trap 的先后：body trap 先报，contract 只在 body 通过后查（登记）。
改动 4 文件 +66 行：trap.zig（枚举尾加 contract_unproven）、
trap_agent.zig（三处穷举 switch 补臂）、reg_state_change.zig
（VerifyOptions 字段）、free_annotated_slice.zig（checkContract）。

## 探针

src/verifier/contract_checker_probe.zig 5 例（主路 verifyWithOptions）：
支配链 discharge 通过、未证 requires trap E2101、矛盾 facts trap、
超宽常量 trap E2111、无 contract 选项不变。
fail-before（checkpoint 33ce9934）：编译失败 no field contract_width，
registry 未在主路。pass-after：5/5 OK，探针根全集 457/457
（含原 registry 探针 16/16）。verifier.zig 为根的旧配方在此树给
0 tests（前段已登记），探针根 src/contract_probe_root.zig 为本段配方。

## unit / allow-all / Windows / 构建

- sa-std-unit no-env：352 pass 12 fail (364)。失败名 vs 基线段
  unit-noenv.log 13 名逐名 diff：仅少 ssh 既有 flaky 1 名，无新名。
- SA_POLICY_ALLOW_ALL=1：rc=0，日志 3276 字节，364/364。
- Windows 交叉 tools/policy/check-windows-stage.sh：rc=0，
  windows closure analysis PASS，运行时未验。
- zig build sa-slim-compile：rc=0（主二进制含新 trap 枚举编译通过；
  全量 zig build 未跑完，SSH 断线后双构建同树已清理，登记）。

## 未尽/登记

- contract 属性面（前端传 comparisons）待 contract-attr 裁定；
  本段只接 checker 主路 API。
- subject-generation 失效未接主路（无赋值点钩子），registry 能力
  保留在 contract_facts.zig，待属性面一并接。
- 诊断码 PSA-E21xx / SA-VER-003 均为暂定，待裁定。
- 磁盘开工约 24.9G 低于 40G 红线，用户已放行续跑；段末清自有缓存。
- 未推 GitHub（无凭证，不提取盒上 token），待 muse 代推。

总判定：PASS（派单范围：registry 接 checker 主路径最小面 +
探针 + allow-all）。
