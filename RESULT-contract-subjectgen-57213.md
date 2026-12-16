# RESULT-contract-subjectgen-57213

派单：muse 57213「下一段 subject-generation 主路径钩子，基线
0364f4a3」。用户 2026-12-16 21:35 主会话放行（21:00 后直令）。

基线：contract-strict-56892 = 0364f4a3de3e7e1983e0f666ed167719851d9ec3
（盒内 origin ls-remote 现核，GitHub 分支同头，非 main）。
段树 /media/vdb/ruili/contract-subjectgen-57213/sci（--shared 克隆），
分支 contract-subjectgen-57213 叠 0364f4a3。hostname 现核相符，
df /media/vdb 16G（97%，低于 40G 红线，用户已放行）。

## 钩子落点

registry 层 invalidateSubject/generation 绑定（7317a6b2）此前主路
从不调用：checkContract 在 body 后一次性发入口事实并 discharge，
body 内对主体的赋值不失效旧事实，静默误放。

本段 src/verifier/free_annotated_slice.zig：
- assignedSubjectName(raw_text)：解析 body 指令绑定的名字
  （"name = ..."；声明行、!x 释放、^x 移动、== 比较不绑定）。
- checkContract 新增 instructions 参数：发事实、矛盾检查后，扫描
  body 指令，凡赋值给 contract 主体者调用
  registry.invalidateSubject(stamp, name, raw_text)（generation
  bump + 事实状态翻转），再逐条 discharge requires。
- 精确引用已失效事实 -> trap contract_unproven 码 2108；
  链被赋值打断 -> 码 2101。无 contract 选项零行为变化。
- 不扩属性面、不改 strict 边界/暂定码。

登记边界：赋值识别只认 raw_text 左值形态 "name = ..."；
带类型标注等其他绑定形态无 API 面，未覆盖，待 contract-attr。

## 探针

src/verifier/contract_subjectgen_probe.zig 5 例入 contract_probe_root：
未赋值可 discharge、body 赋值失效 E2108、无关赋值不失效、
赋值打断支配链 E2101、registry 级失效后重发绑定新 generation。
fail-before（checkpoint 30d4b8ef）：subjectgen 过滤 7 例 5 过 2 败，
两例主路失效静默误放（ok 而非 trap）。
pass-after：subjectgen 7/7；探针根全集 474/474（基线 469 + 5）。
配方：zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352 pass 12 fail (364)；失败名 12 与 strict 段
  fail-names.txt 逐名 diff 完全相同，无新名。
- SA_POLICY_ALLOW_ALL=1：363/364，唯一失败 sa_pty winsize
  （waitDone），与 strict 段同名负载 flaky，登记不冒充 364，
  待低负载复跑。
- 冷缓存+高负载（load 峰值约 31）下 unit 三次 900s 超时，
  缓存热后完成；如实登记。
- Windows 交叉 tools/policy/check-windows-stage.sh <workdir>：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- contract 属性面待 contract-attr；赋值形态覆盖见上。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- allow-all pty winsize 负载 flaky，待低负载复跑确认 364。
- 未推 GitHub，待代推后 ls-remote 回读。

总判定：PASS（派单范围：subject-generation 主路径钩子；
allow-all pty flaky 登记在案）。
