# RESULT — dot sci c7108f47 (incl 185cd61e) frozen verification (2026-12-15)

## Verdict: **PASS（段范围；口径保留见下）**

冻结段 `96a3c358..c7108f47`（185cd61e + c7108f47，sci `dot-sci-read-trajectory`）
在 25027 以 zig 0.17.1 双臂构建均 rc=0。错调用、错借用、保留/转交、早退泄漏
反例在 head 臂全部 strict 拒绝，无一被接受；合法对照默认行为双臂一致；
`zig build test` 双臂失败名集逐名相同（head-only 新增 0）。
口径保留：探针矩阵三轮双臂零翻转，parent 已在更外层闸口
（fallible_contract/formal_effect/calculation_contract）拒绝全部反例形，
段内收紧（Vacant/ForwardLoan/pending 定位/返回原视图/sender 头对版）在本矩阵上
无可观测的 parent-接受/head-拒绝差分；本 verdict 断言「反例不被接受、无回归」，
不声称已演示收紧差分，亦不证明被调函数全程未保留/未转交借用。

## 核头与改动面
- segment parent = `96a3c3585800596706bfba9f25125ae449bd70a7`（185cd61e^）；
  185cd61e^ = 96a3c358，c7108f47^ = 185cd61e；ca30febf、0fc99b51 均为祖先。
  分支 tip fetch 时 d88c91e4，按 frozen scope 不追。
- diff（96a3c358..c7108f47）：`src/verifier/text_schedule.zig` +166/-46、
  `docs/strict-text-stage2-result.zh-CN.md` +12（logs/segment.diff，
  sha256 1b64a20d82951e58b8e0e46810905e25caa53b065478de39700bc053dd993749）。
- 改动性质：①Vacant 写前空位捕获（槽+符号，绑定状态/标志/来源/锁零、
  无 interior parent/root/first-child/next-sibling、无已知 interior offset/alloc size、
  无 local owner），payload 身份以 slot+symbol 在成功写入与终结操作数处核对；
  ②ForwardLoan 记录 target_header/formal/original view/result，批核 pending result
  须恰在 early.through、为 call、等于 early.source、write before=0/after=fallible，
  loan.original 须等于 early.original 与行 formal，目标须非自、候选、头对版、
  返回型与形参符号对版、typed site 过；③正常返回须有 early cut 且
  cut.original == 返回前借用视图；④sender 匹配须 formal 对版且
  loan.target_header == target.input[0]。

## 双冻结臂构建（独立克隆/HOME/zig 缓存，zig 0.17.1）
- arm-head（c7108f47）：rc=0，sa 92,294,101B，
  sha256 `03694677df5b13c58a9bfebca1c9a995575042af03fe3ceb1bd7c9ec8707c8e6`。
- arm-parent（96a3c358）：rc=0，sa 138,456,068B，
  sha256 `adda36f210ae6b9a7f261403d9c95624229fe7ad2d973abf1a1faf851c689692`。
- 双臂 sha 相异，独立构建成立（logs/{build-arm-head.log,build-arm-parent.log,sha-arm-*.txt}）。

## 探针矩阵（3 轮 53 探针 164 格：check/strict/strict+jobs2 + 阳性 strict build-obj）
三轮双臂逐格一致、0 翻转（probe-out-*/results.jsonl）：
- 第 1 轮（21 枚）：合法对照 l1–l5、错调用 w1–w5、错借用 b1–b6、保留转交 r1–r3、
  早退泄漏 e1/e2。全部 fallible 形 strict 双臂 rc=1 MissingStrictTextPermit/
  fallible_contract；l2 非 fallible 转发与 w5 错目标双臂 formal_effect；
  l4 by-value question、l5 read pair strict 双臂 rc=0 且 build-obj rc=0；
  全部 check rc=0 双臂一致。
- 第 2 轮（18 枚）：q1–q10 by-value question 变体、s1–s8 scalar_argument 变体。
  q1 相邻返回 strict 双臂 rc=0；q7 alloc 跨 `?` 存活 check 双臂 rc=1（泄漏拒批）；
  q2–q6、q8–q10 strict 双臂 fallible_contract；s1–s8 strict 双臂 calculation_contract。
- 第 3 轮（14 枚）：i1–i8 identity 投影 scalar_argument、v1–v6 payload 目的地元数据变体。
  i 形 strict 双臂 formal_effect（i7 fallible_contract）；v 形 strict 双臂
  fallible_contract；全部 check rc=0 双臂一致。
- 校准结论：无一 must-reject 反例在 head 臂被接受；strict 正控（l4/l5/q1）
  双臂通过，无 head 独有过拒；矩阵未触发 parent-接受/head-拒绝差分（口径保留）。

## 随仓 strict 脚本（tools/check_strict_text.py）
- `--stage2 --check-only`（head sa，parent sa 为 baseline）：**38 组过**，
  17 对 jobs 匹配（logs/stage2-checkonly.log）。
- full 脚本 head-vs-parent 在 build-exe 默认字节比较处停：已定层为双臂
  libsa_std.a 链接差异——同源 orders.sa 双臂 `.sa.bc` 逐字节一致
  （sha256 fb3687e1…）、build-obj 默认匹配、head 自基线 full 脚本 24 组过；
  编译器默认发射未变（logs/stage2-script2.log、stage2-self.log、exe-cmp/）。

## 回归（head1/head3 套件双臂重跑）
- head1 套件 + head3 套件共 78 格（check/strict/jobs2）：双臂逐格一致、0 翻转
  （regress-out-{head,parent}/results.jsonl）。

## zig build test 双臂
- arm-head：67/86 steps，533/567 tests passed（4 skipped, 29 failed, 1 crashed），test_rc=1。
- arm-parent：67/86 steps，533/567 tests passed（4 skipped, 29 failed, 1 crashed），test_rc=1。
- 双臂 Build Summary 均完整落账（67/86 steps，533/567）；各有一 test 子进程
  在汇总后挂起被 TERM（arm-head 18:32、arm-parent 18:57，证据
  logs/test-hung-evidence.txt 与 test-arm-*-hung-*.log），test_rc=1 含该处置。
  失败名集逐名相同：fails-head.txt 与 fails-parent.txt sha256 同为
  7e33def81fc98d3a49766b10b739c1d826a86bc807c4d704f30c6d54453cceb8（各 29 名），
  独立复算 logs/failure-name-compare.txt（sha256 c6703006…）head-only 0、
  parent-only 0、共同 29；head-only 新增 **0**（logs/test-arm-*.log）。

## 边界
第二阶段未完成；可失败借用仍未签发；被调函数保留/转交/派生别名未被证明不存在
（保留转交探针 strict 拒绝 = 未证，非已证安全）；两类首次发射未验证；
默认行为未改（全部默认 check 格双臂一致）；无跑分；不扩大声称。

## 证据
25027:/media/vdb/xiaomao/verify-dot-sci-c7108f47/{logs/{markers.log,segment.diff,segment-commits.txt,segment-diffstat.txt,build-arm-head.log,build-arm-parent.log,sha-arm-head.txt,sha-arm-parent.txt,stage2-checkonly.log,stage2-script2.log,stage2-self.log,test-markers.log,test-arm-head.log,test-arm-parent.log,fails-head.txt,fails-parent.txt},probe-out-head/,probe-out-parent/,probe-out-head-r2/,probe-out-parent-r2/,probe-out-head-r3/,probe-out-parent-r3/,regress-out-head/,regress-out-parent/,probes/,probes-r2/,probes-r3/,exe-cmp/}
探针计划：~/workspace/goals/goal/hidden_files/probe-plan-dot-sci-c7108f47.md
