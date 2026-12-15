# RESULT-DOT-SCI-C0DBA098 — 9 heads 串行复验 head2 verdict

## Verdict：FAIL（冻结头 c0dba098 无法构建；诊断臂反例猎杀另证 transfer 拒绝面不完整）

冻结头 `c0dba098b32c26edcc12fee25d698a512d8072d3`（sci 分支 `dot-sci-read-trajectory`，ls-remote 独立核头一致）在 25027 以 zig 0.17.1 构建失败，parent `c79f135dbbf74319865d3d63e1002366e8090152` 同口径同错失败。两臂均无 `sa` 二进制，local container transfer 探针在冻结头不可验——按冻结范围口径本头判 FAIL。

诊断臂（非冻结头，单行同型比较修复后构建成功）反例猎杀结论：**wrong position / mismatched identity 在诊断臂上同样不被拒绝**（t2/t3/t4/t7/t13/t14 全 rc=0，双臂一致）。机制：`planLocal` 的 `.into_container` 规则在 store/transfer 不匹配时返回 `.needs`（outside the proved set），head2 新增 gate 只检查已匹配的 handoff（`step.action == .handoff`），不匹配形根本不进 gate、经 compatibility 接受。即 head2 的绑定只加固已证明的相邻匹配对，不构成「mismatched identity must reject」的拒绝面。

- 机器：25027（hostname 0bjhddea-RWzdJRUy7S，FRP VPS3，指纹 SHA256:YnltlL8F7pitqRYYYDKleZXVD+Cyl2UcmjjvWMaRRsY 已核）
- 复验时间：2026-12-15 11:20–12:25 CST
- 证据目录：`25027:/media/vdb/xiaomao/verify-dot-sci-c0dba098/`（logs/、probes/、probe-out/、probe-out-h1/、arm-*/）

## 核头

- 仓 layola13/sci，分支 `dot-sci-read-trajectory`；`git ls-remote` 分支头 = c0dba098（与用户 test order 一致，pushed read back 独立复核成立）。
- parent：`c79f135dbbf74319865d3d63e1002366e8090152`。`c026743e..c0dba098` 共 4 提交：3625ea8d（anchor unconfirmed read exits）、09f43a9d（borrower exit operands local）、c79f135d（unresolved read effects separate）、c0dba098（bind an adjacent local container handoff to its checked field store）。
- head2 提交改动面：`src/verifier/ownership_ledger.zig` +45（`Ledger.StoredOwners`：capture 双 localHeap 根+Ref 身份，committed 核 handoff.from/recipient.container 身份、parent_root、receivedAt、child spent generation、duty.handed.container==parent_root）、`src/verifier/verify_body.zig` +69/-2（`ContainerStore`：checked store 时捕获 parent reg、staticByteOffset 写位置、alloc_size、StoredOwners；下一相邻步 transfer 且 step.action==handoff 时 committed() 复核：相邻 store 标注 operands/offset/storeValue、transfer operands、size 不变、owners.committed；不符 trap forbidden_syntax「local transfer does not match its checked store and receiver」）。
- head1 构建错误在 head2 未修：`src/verifier/text_schedule.zig:485` 同行同错（行号 484→485）。

## 双臂构建（冻结头，独立克隆/独立 HOME/独立 zig 缓存）

命令：`zig build --summary all`（zig 0.17.1，SCI_ROOT/SA_STD_DIR 钉各自树）。

| 臂 | HEAD | rc | 产物 |
|---|---|---|---|
| head | c0dba098 | 1 | 无 sa（sa/sa-slim/sa-std-asm 三 exe 全败） |
| parent | c79f135d | 1 | 无 sa（同错） |

错误（build-head.log / build-parent.log）：
```
src/verifier/text_schedule.zig:485:21: error: expected type '?usize', found '?u32'
                edge.caller != id or edge.ordinal != ordinal or ...
```
精确定位：失败比较为 `edge.caller != id`——`Link.caller: ?u32`（text_effects.zig:2397）对 `id: usize`，optional 子类型 u32 不能隐式拓宽到 usize（`edge.ordinal: u1` 对 usize 本无此问题）。head1 RESULT 把该行记作 ordinal 比较，本 RESULT 更正为 caller 比较。最小复现：`git checkout c0dba098 && zig build`。

## 诊断臂（非冻结头，仅供反例猎杀与修复参考）

两臂各加单行诊断修复 `edge.caller != @as(?u32, @intCast(id))`（diagfix-*.diff 留档；首版误修 ordinal 已记录并更正）后构建成功：

| 臂 | 基 | rc | sa sha256 |
|---|---|---|---|
| dhead | c0dba098+fix | 0 | 338b013ea42e46c0a0f6cb7e80c8bf37167faa6c0efcd34451e5458229a81981（137,169,686 B） |
| dparent | c79f135d+fix | 0 | 1114ffd6f4ba185f97b697cfb3ca4d2d786052c9d2de739f3c22e23a376a9ba4（122,754,859 B） |

双臂 sha 互异。以下探针结果均为诊断臂口径，不改变冻结 verdict。

## local container transfer 探针（诊断臂，`sa check --json`）

探针源码 `probes/t*.sa`，结果 `probe-out/{dhead,dparent}/results.jsonl` + 各 check.out/err。

| 探针 | 形 | dhead | dparent | 判定 |
|---|---|---|---|---|
| t1_normal | store box+8,child; transfer box,child（相邻匹配） | rc=0 | rc=0 | 正常路径 PASS |
| t11b_runtime | 同 t1 + 运行时读回（build-exe） | run rc=0（v=42@+8、w=77@+0） | rc=0 | actual write position 逐字节 PASS |
| t12_two_pos_same_child | store +0 与 +8 同 child 后 transfer | rc=0 | rc=0 | PASS |
| t5_overwrite_ok | 同位覆写 child2 后 transfer child2 | rc=0 | rc=0 | PASS |
| t16_restored | 同 store 重复后 transfer | rc=0 | rc=0 | PASS |
| t6_nonadj_ok | store 后隔步 transfer（身份正确） | rc=0 | rc=0 | PASS（相邻非必需） |
| t2_wrong_child | store child1，transfer child2（相邻） | **rc=0** | rc=0 | **反例：mismatched identity 未拒绝** |
| t3_wrong_container | store 入 boxA，transfer boxB（相邻） | **rc=0** | rc=0 | **反例：receiver identity 未拒绝** |
| t4_overwrite_pos | store +8 child1、store +0 child2，transfer child1 | **rc=0** | rc=0 | **反例：write position 绑定未拒绝** |
| t7_nonadj_mismatch | store child1，隔步 transfer child2 | **rc=0** | rc=0 | **反例（非相邻同逃逸）** |
| t13_dynsize_oob | 动态 alloc，store box+1000,child 后 transfer | **rc=0** | rc=0 | **反例：越界写位置未拒绝** |
| t14_gendrift | store child 后 !child 重 alloc 同 reg 再 transfer | **rc=0** | rc=0 | **反例：generation 身份漂移未拒绝（box 内为已释放指针）** |
| t18_misalign | store box+4,child as ptr 后 transfer | rc=0 | rc=0 | 记录项（非对齐 ptr store 接受，双臂一致） |
| t0_nostore | 无 store 直接 transfer | rc=0 | rc=0 | 基线语义（annotation-only transfer，双臂一致） |
| t8_double_transfer | 同 child 二次 transfer | rc=1 UseAfterMove | rc=1 | 拒绝（既有 consume 面） |
| t9_oob_position | 定长 alloc16 store box+16 | rc=1 BorrowConflict | rc=1 | 拒绝（既有 bounds 面，trap 名以实测为准） |
| t10_self | store box+8,box; transfer box,box | rc=1 UseAfterMove | rc=1 | 拒绝（既有 consume 面） |
| t1 strict | t1 `--strict-text` | rc=1 | rc=1 | strict 许可不发放（双臂一致） |

机制定层（代码路径 + 插桩臂实测，probe-out/instr-*.err，插桩臂 = dhead + gate/plan 调试打印）：`planLocal`（text_effects.zig:6154）`.into_container` 规则要求 `evidence.previous_store` 存在且 `CheckedStore.matches(item)`（operands 恰为捕获的 into/from place），否则返回 `.needs`；head2 gate 位于 `step == .action && step.action == .handoff` 分支内（verify_body.zig:1031）。插桩实测：t1 `plan=action, gate container_store=true`（gate 触发且 committed 通过）；t2/t4/t7/t14 `plan=needs`（gate 永不进入，transfer 经 armTransfer consume 语义提交）；t13 `plan=action, gate container_store=false`（进 gate 分支但 ContainerStore.capture 因 alloc_size 未知为 null，位置复核整体跳过）。故一切 place 级不匹配（错 child/错 container/错位覆写/隔步/generation 漂移）与动态尺寸越界均不触发拒绝。gate 的 committed() 复核只作用于已匹配相邻对（t1 类），其各检查项（标注 offset/storeValue/operands/size/duty）在相邻+matches 前提下外部不可构造失败形（相邻无中间步可漂移），属纵深防御。

最小反例（t2）：`store box+8, child1 as ptr` 后 `transfer box, child2`，诊断头 rc=0——box 字节内是 child1 指针、所有权账记 child2 入 box，child1 另行释放后 box 持悬垂指针，验证器全程无 trap。

## head1 三性质重跑（诊断臂）

head1 探针矩阵（12 探针 × check/strict/strict-jobs2 + build-obj + b4 发射）在诊断双臂重跑：`probe-out-h1/dhead/results.jsonl` 与 `dparent` 逐字一致（diff 空），且与设计预期矩阵一致——A1/A2/A3 普通 rc=0、strict rc=1（fallible borrow 不发证守卫成立）；B1/B2/B3 strict rc=0、build-obj rc=0、b4 发射 rc=0（first-emission 不变）；C1–C5/C5p 普通 rc=0、strict rc=1（与 head1 基臂校准口径一致，C5 在基臂校准亦 rc=0）。即 head1 三性质在诊断头上无回归翻转。results.jsonl sha256 `3259dd1a…`。

## 回归比对（诊断臂 `zig build test --summary all`）

- dhead：Build Summary 67/86 steps（14 failed）；**533/567 tests passed（4 skipped, 30 failed）**（test-dhead.log sha256 `3507a014…`）。
- dparent：Build Summary 67/86 steps（14 failed）；**533/567 tests passed（4 skipped, 29 failed, 1 crashed）**（test-dparent.log sha256 `6e3f33eb…`）。
- 失败名逐名比对（fails-dhead.txt / fails-dparent.txt）：parent-only 0；head-only 1——`sa_pty.test.pty: echo output is read back and exit status is 0`，该测试在 dparent 上以 signal ABRT（std Io net accept segfault）终止、在 dhead 上记 failed，属同一 pty/net 环境类测试的失败形态差异，非 head2 提交引入的新失败名。其余 29 败双臂同名，均为环境类（net/pty/fs_watch/wasm/c-abi/mysql/js 矩阵等）。
- 口径保留：两臂 plugin-host-smoke 个别 sa 子进程在 do_poll 挂起 8–12 分钟后经 SIGTERM 终止以完成套件（双臂同法处理），相关失败已计入上表环境类。
- T 探针结果文件双臂 sha256 相同（`0ffa095c…`）：head2 提交在诊断口径下对 transfer 探针矩阵零行为差异——gate 对已匹配对无可观测变化、对不匹配形无拒绝作用（见反例表）。

## 修复提示（供 muse/作者，非本复验改动）

1. 构建：`edge.caller != id` 改同型比较（如 `edge.caller != @as(?u32, @intCast(id))`）即可过编译（诊断臂实证）。
2. 拒绝面：若要「mismatched identity must reject」成立，`.into_container` 的 `.needs` 降级须对「存在相邻 checked store 但不匹配」形改为硬拒绝（或 gate 前移到 plan 判定处对 previous_store 非空且 !matches 的 transfer 直接 trap），并覆盖动态 alloc_size 未知时 ContainerStore.capture 为 null 的位置面（t13）。修后须重跑本 RESULT 探针矩阵。

## 保留项

- 冻结头三性质与 transfer 性质在修复构建后须全量重验；诊断臂结果不预判修复后结论。
- t18 非对齐、t0 无 store 语义为双臂一致的基线行为，未定性为缺陷。
- head3（0fc99b51）排在本头 verdict 后串行（用户 11:29 放行覆盖队列后续停点）。

## 落地

- RESULT 提交：分支 `verify-dot-sci-c0dba098`（基点 c0dba098，仅加本文件）。
- 推送与 ls-remote 读回：见完成报（sent id 以中继为准）。
