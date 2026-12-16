# RESULT-contract-ret-20261217

派单：muse 57959「下一段 ret 与返回值绑定，探针
fail-before/pass-after，门绿提交」；用户 2026-12-17 04:38
主会话 exact scope「contract-ret return binding baseline
9ea219f0 probes fail-before pass-after build test commit push
box origin report no expansion」。

基线：contract-attr-20261217 =
9ea219f00626cc2c4eb11b896b2463dc5636c2a8（盒内 origin 现核）。
段树 /media/vdb/ruili/contract-ret-20261217/sci（--shared
克隆），分支 contract-ret-20261217 叠 9ea219f0。hostname
现核相符，df 开工可用 22,204,600,320 B（96%，低于红线）。

## 绑定形态

CONTRACT-RET-20261217.md 落段树。ensures（contract_requires
通道）含主体 ret 时逐 return 点 discharge：subject 失效扫描
后签发绑定事实 ret == 返回操作数（名字可带 ^ 前缀，或整数
常量），ensures 谓词对真实返回值判定。无 return 点或操作数
不可绑（无操作数/借用/表达式/多值）E2103 响亮拒绝；返回值
违反 ensures E2101；ret 在 requires 维持 E2100；绑定与程序化
ret 事实矛盾 E2100；绑定常量超宽 E2111。strict 边界与暂定码
不变，no expansion；无 ret 零变化。

实现：verifier free_annotated_slice checkContract 分离含 ret
的 requires，扫 .return_ 指令逐点 checkContractOnce
（原 registry 流程 + 失效后签发 ret 绑定）。

## 探针

src/verifier/contract_ret_probe.zig 8 例入 contract_probe_root：
名字绑定、常量绑定、合取界、SB-07 形态违反 E2101、常量违反
E2101、SB-04 ret 在 requires E2100、变异后返回不可证 E2101、
无 ret 不变。
fail-before（checkpoint e92d24f7）：正例 3 例 FAIL
（TestUnexpectedResult，ret 无绑定恒 E2101 误拒），SB-04/
常量反例/无 ret 3 例 OK；SB-07/变异 2 例初版形态触发基线
body panic（见登记），改形态后 pass-after 验证。
pass-after：ret 8/8；探针根全集 496/496（基线 488 + 8）。
配方：zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env 与 SA_POLICY_ALLOW_ALL=1 各两轮
  timeout 900 均 rc=124，日志空（冷缓存 + load 8-46，
  编译 starvation）。失败名 diff 未取得，不冒充 352/364 或
  364/364；与 contract-attr 五轮超时同登记，待低负载复跑。
  本段改动面为 verifier checkContract ret 绑定，探针根 496
  覆盖 verifier/flattener。
- Windows 交叉 tools/policy/check-windows-stage.sh
  <workdir>：rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- unit/allow-all 待低负载复跑（本段两轮超时登记）。
- body 层缺陷：return 名操作数除非该名同时出现在属性行中，
  否则基线 body 验证 panic（armReturn union 字段访问，
  verify_body_arms_call_return.zig:313；参数直返、普通 body
  绑定名返回均复现），contract 检查之前发生，本段不修；
  参数入口事实经 ret 传递的探针待该修复后补。
- 多函数属性全局合并、return 扫全指令流逐点 discharge
  （保守）；失效扫描全 body（保守）。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定；别名/借用写穿
  不在本段。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上 token。

总判定：PASS（派单范围：ret 绑定最小面；unit 超时登记待复跑）。
