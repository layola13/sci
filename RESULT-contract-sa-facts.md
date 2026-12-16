# RESULT contract-sa-facts ruili 实现段（2026-12-16，muse relay 56075 派单）

派单原文：「下一段contract-sa-facts开工：SA最小事实注册表加checker盖章事实，
分支contract-sa-facts叠4cf157c8，规格CB135 CONTRACT-CORPUS-135.md与合同需求v1
（事实签发失效绑定P0）。」
用户 2026-12-16 10:13 CST 主会话放行 exact scope。
立项依据 muse 55859（契约特性，1A 静态闭环先行，dot CONDITIONAL PASS）。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS3 入口，显式 -i、unset 代理）。
  开工 /media/vdb 可用 39,115,878,400 字节（约 39G，略低于 40G 红线；
  用户已放行开工，段树复制空间足够，明说续跑）。
- 55804 树头 4cf157c8cbc3dd609742ee9cc7e8019eb67bef02、工作树干净。
  段树 /media/vdb/ruili/contract-sa-facts/sci 自 55804 树复制，新分支
  contract-sa-facts 叠 4cf157c8。55804 及更早段树只读未动。
- 规格 CB135 在 /media/vdb/ctyun/cb-132/work/CONTRACT-CORPUS-135.md
  （282 行，已通读）。合同需求 v1 原文
  agy-briefs/SLA-CONTRACT-MACRO-REQUIREMENT-20261216.md 在盒上有限深度
  未定位；CB135 内嵌复述其要点（属性宏、1A 七维度、dot 三要素），
  本段按 CB135 + 派单 P0 施工，需求原文未定位一事登记待 muse 指路。

## 口径（最小面，不扩张）
SA 侧只做事实层，不接 SLA 属性前端（小猫 contract-attr）、不接后端、
不碰 SAB。注册表语义按 CB135 §1.3 三要素：
1. 事实签发失效绑定（P0）：事实由 checker 盖章签发（CheckerStamp，
   构造入口仅经 verifier.zig 再导出 contractCheckerStamp；伪造/零章拒绝），
   绑定签发位点与主体变量代次；赋值/改写 invalidateSubject 升代次并
   标记失效位点，失效事实永不 discharge（PSA-E2108 类）；失效后重签
   绑定新代次，旧事实仍死。
2. 定宽出口语义：注册表单宽（i32 或 i64）；超宽常量拒绝不截断
   （PSA-E2111 类）；异宽签发拒绝（PSA-E2102 类）；wrapped-add 按
   二补回绕签发等式，wrap 可能但不确定时不签发并报 wrap_possible。
3. 区间加差约束：比较式为差分约束 x-y<=c，discharge 为最短路蕴含，
   支配链与严格性精确；矛盾 requires 可检（PSA-E2100 类）；
   require() 区分失效引用（E2108）/矛盾（E2100）/未证（E2101）。
诊断编号为 CB135 provisional 类映射，确切码位待主会话签发，不冒充已注册。

## 改动（3 文件）
- src/verifier/contract_facts.zig 新增：Registry/issue/invalidateSubject/
  invalidateFact/discharge/dischargeById/require/issueWrappedAdd/
  isContradictory，Width/Op/Term/Comparison/CheckerStamp。
- src/verifier/contract_facts_probe.zig 新增：16 例探针（checkpoint
  50736ab 先落盘）。
- src/verifier.zig：再导出 contract_facts 与 contractCheckerStamp，
  探针挂入 verifier 测试集。

## 验证
- 探针 fail-before：模块不存在，zig test 编译失败 FileNotFound，
  16 例全不可跑（checkpoint 50736ab）。
- 探针 pass-after：16/16。覆盖 CB135 注册表层对应例：P4 支配链、
  P3 常量界、SA-01 后件恒假、SA-02 失效引用 E2108+重签新代次、
  SA-08 支配链被改写、SC-05 无关赋值不失效、SB-02 区间方向、
  SB-07 严格性、SB-03 超宽常量拒绝、SC-03 边界相等、
  SC-06 i32 回绕为负、SA-03 仅上界 wrap 不可证 ret>x、
  伪造章拒绝、异宽拒绝、矛盾 requires、ne 精确匹配与失效。
- sa-std-unit no-env 两跑：352/364（12 失败）与 351/364（13 失败，
  多 ssh server 一名）；失败名集 = fs_watch×2、mysql、pty×3、net×4、
  mkdir_p、open_create_excl（55804 基线 12 名）+ 第二跑 ssh flaky。
  本段只动 verifier 事实层，未动 runtime；无 contract 相关失败名，
  新增 0（ssh 为既有 net 家族 flaky，明说不冒充逐名 diff 空）。
- SA_POLICY_ALLOW_ALL=1 两跑：首跑 363/364（pty winsize WaitTimeout
  flaky），复跑 rc=0 静默成功 364/364。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，
  windows closure analysis: PASS。Windows 运行时未验，明说。
- verifier 全集配方 zig test -Mroot=src/verifier.zig 本树得 0 tests
  （测试发现口径与旧配方不一致），未冒充 564 基线；探针独立
  zig test 16/16 为本段证据，verifier 全集口径登记待核。

## 残差登记（未做，明说）
- 合同需求 v1 原文未在盒上定位，按 CB135 内嵌要点施工；若需求 v1
  有超出 CB135 的事实层条款，待 muse 指路后补段。
- 注册表未接 checker 主路（verify_body 等未调用）：本段为最小事实层
  + 盖章入口，接线待 contract-attr 前端与主会话裁定接点。
- const-shifted 等式（dst==src+delta, delta!=0）未表示：无 wrap 时
  仅报 wrap_possible=false，不签发；调用方自签界。
- 盖章为 API 边界非密码学边界：直接 import contract_facts.zig 可
  铸章，靠只经 verifier 再导出 + 调用纪律约束，明说。
- 诊断码位 provisional 类映射，未注册 PSA-E21xx 确切码。
- Windows 运行时未验（交叉编译分析证据 only）。

## 总判定
SA 最小事实注册表 + checker 盖章事实落地：签发/失效代次绑定（P0）、
定宽拒绝不截断、差分约束 discharge；探针 fail-before 编译失败 →
pass-after 16/16，unit 无新失败名（ssh/pty flaky 明说），allow-all
复跑 364/364，Windows 交叉 PASS（运行时未验）。

## 提交与待代推
- 分支 contract-sa-facts，checkpoint 50736ab + 终版提交见汇报；
  推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/contract-sa-facts/（prerequisite 4cf157c8），
  md5 见汇报。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，
  待 muse 代推整链 …→55804→本段。Kit c205f469 与 cookie e088c36c
  冻结验排本段之后未开工。
