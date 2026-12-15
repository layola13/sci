# RESULT — 9 heads head3 sci 0fc99b51 (2026-12-15)

## Verdict: **FAIL（冻结头无法构建）**

冻结头 `0fc99b510a8a8d64ee3100261a9894ed10b103df`（sci `dot-sci-read-trajectory`，
"verifier: bind strict exit sealing to the live declaration and worker scope"）在 25027
以 zig 0.17.1 构建失败，parent `c0dba098b32c26edcc12fee25d698a512d8072d3` 同错。
冻结头无 `sa` 二进制，resource settlement 性质在冻结头上不可验，不记 PASS。

## 核头与改动面
- parent = c0dba098（head2 头）；链 c0dba098..0fc99b51 = 1 提交（ancestor_rc=0）。
- diff：`src/verifier/verify_body.zig` +27/-2（logs/head3-parent.diff）。
- 改动：两处 `walk.endBody` 改传 `activeExitScope(&vb,&joins)`（verify_body.zig:209/:215）；
  `activeExitScope`（:483-502）五重匹配全过才回 sealed scope，否则 null → terminal(false) →
  strict credit 拒绝（MissingStrictTextPermit）。匹配面：seal 非空、current_sig/scope 在场、
  ordinal=sig_index-1、gate.plan 身份、sealed==selected.scope 且 input 起点绑定、
  sig id 与声明深等（actual declaration）、reg_ids 深等且长度对齐（scope）。
- 分支 tip 复验期间已推进（准备时 62a7ed6b），按 frozen scope 只验 0fc99b51。

## 双冻结臂构建（独立克隆/HOME/zig 缓存，zig build --summary all）
- arm-head（0fc99b51）：rc=1，`src/verifier/text_schedule.zig:485:21: error: expected type '?usize', found '?u32'`，无 sa 产物（logs/build-head.log）。
- arm-parent（c0dba098）：rc=1，同一错误行（logs/build-parent.log）。head3 diff 不碰 text_schedule.zig，错误为链上既有（head1 根因未修）。
- 最小复现：`git checkout 0fc99b51 && zig build`。

## 双诊断臂（非冻结，单行同型比较修 text_schedule.zig:485）
- arm-dhead rc=0，sa sha256 `a8277931e467d1181e34aeb480bca9fe5388eff7de126cbe8bc791d8166cc413`。
- arm-dparent rc=0，sa sha256 `fb5f607d4ff5a82d7409a24b7132d18ff5221b3b8562d2e38a7f694cb7a8ed86`。双臂 sha 相异（独立构建成立）。
- diagfix：`edge.caller != id` → `edge.caller != @as(?u32, @intCast(id))`（logs/diagfix-*.diff）。

## Settlement 探针矩阵（诊断臂，13 探针 × check/strict/strict+jobs2 + 5 build-obj）
双诊断臂 rc 矩阵逐格一致（probe-out-dhead/results.jsonl == probe-out-dparent/results.jsonl）：
- 正对照 S1（单体 settled）、S2（双体 settled）：strict rc=0、build-obj rc=0，两臂一致 PASS。
- 正对照 S4（join settled）、D3（extern caller settled）、C4（joined exit settled）：strict rc=1 MissingStrictTextPermit（reason explicit_terminator/declaration），**双臂同拒**——该三形在 parent 上亦不发证，属探针形未校准为可接受形（非 head3 过拒；head3 与 parent 无分歧）。
- 反例 D1（valid+extern+invalid）、D2（invalid 先行）、D3b（caller unsettled）、D4（三体中体 invalid）、C1（wide/narrow）、C4b（joined exit unsettled）：strict rc=1 MissingStrictTextPermit，两臂一致拒绝，无一被接受。
- 反例 C2（单臂 settled）：check 即拒 PhiStateConflict（trap 1015）；C3（FFI wrapper）：check 即拒 MemoryLeak（trap 1012）。两臂一致。
- 校准结论：本矩阵未触发 parent 的跨声明/跨作用域误发证路径（parent 对全部反例形亦拒绝），
  activeExitScope 在本矩阵上无可观测分歧；无反例在 dhead 被接受、无 dhead 独有过拒。
  诊断臂证据只作校准，不改变冻结头 FAIL。

## 回归重跑（诊断臂）
- head1 三性质套件（A1-A3/B1-B3/C1-C5p + obj）：dhead 与 dparent 矩阵逐格一致；
  与 head1 基线校准口径一致（A/C strict 拒、B strict rc=0、obj rc=0；b4 build rc=1 为既有形）。
- head2 transfer 套件（t0-t18 check/strict）：dhead 与 dparent 逐格一致；check_rc 与 head2
  dhead 基线共享探针逐一相同（差异仅 t11b/t13/t14/t16/t18 五枚 instr 臂探针不在 head2 主矩阵内）。

## zig build test 双诊断臂
- dhead：67/86 steps，373/404 tests passed（1 skipped, 28 failed, 2 crashed）。
- dparent：67/86 steps，533/567 tests passed（4 skipped, 29 failed, 1 crashed）。
- 双臂均在同一 test binary 处挂起（CPU 冻结约 20s、日志停滞，plugin-host-smoke 后），
  对称 TERM 后出 summary（markers.log 记 hang/TERM 时间）；分母不同源于 TERM 时点差异，口径保留。
- 失败名集对照：head-only 新增 **0**；parent-only 1（`sa_pty.test.pty: echo output is read back and exit status is 0`，环境类）。

## 修复提示
text_schedule.zig:485 改同型比较（如诊断臂铸法）即可过编译；修后须在修后头上重跑
settlement 矩阵再判性质，且 S4/D3/C4 三正对照形须先校准为 parent 可接受形再测过拒。

## 证据
25027:/media/vdb/xiaomao/verify-dot-sci-0fc99b51/{logs/{markers.log,build-head.log,build-parent.log,build-dhead.log,build-dparent.log,sha-dhead.txt,sha-dparent.txt,diagfix-dhead.diff,diagfix-dparent.diff,head3-parent.diff,chain.log,test2-dhead.log,test2-dparent.log},probe-out-dhead/,probe-out-dparent/,probe-out-h1-dhead/,probe-out-h1-dparent/,probe-out-h2-dhead/,probe-out-h2-dparent/,probes/}
探针计划：~/workspace/goals/goal/hidden_files/probe-plan-dot-sci-0fc99b51.md
