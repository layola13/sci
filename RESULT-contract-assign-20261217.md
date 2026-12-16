# RESULT-contract-assign-20261217

派单：用户 2026-12-17 00:22 主会话 exact scope「contract assignment
recognition beyond raw_text left value, baseline 4472577f, probes
fail-before pass-after, commit on green, no expansion」。

基线：contract-subjectgen-57213 =
4472577fcd6229a7eedc912822d7751652b619a8（盒内 origin ls-remote
现核）。段树 /media/vdb/ruili/contract-assign-20261217/sci
（--shared 克隆），分支 contract-assign-20261217 叠 4472577f。
hostname 现核相符，df 开工约 26G（95%，低于 40G 红线）。

## 新增形态

57213 钩子只认 raw_text 左值 "name = ..."。本段
src/verifier/free_annotated_slice.zig（+47/-4）：
- mutatedSubjectName(instruction) 按 instruction.kind 分派：
  store/atomic_store 写穿、memcpy/memset/memmove 目的地、
  transfer container 为 mutation；^x move、!x release 为消费；
  其余走 assignedSubjectName。
- assignedSubjectName 扩带类型标注左值 "name: ty = ..."。
- checkContract 改调 mutatedSubjectName；失效语义不变
  （invalidateSubject generation bump，精确引用码 2108）。
- 无 contract 选项零行为变化；不扩属性面、不改 strict
  边界/暂定码，no expansion。

## 探针

src/verifier/contract_assign_probe.zig 6 例入 contract_probe_root：
store 写穿、memset 目的地、transfer container、move 消费、
带类型标注左值各失效 E2108；无关 store 不失效。
fail-before（checkpoint a3b7617c）：assign 过滤 8 例 3 过 5 败，
5 例新形态静默误放（ok 而非 trap），无关例 OK。
pass-after：assign 8/8；探针根全集 480/480（基线 474 + 6）。
配方：zig test -lc --dep sio -Mroot=src/contract_probe_root.zig
-Msio=src/sa_io.zig。

## unit / allow-all / Windows

- 首轮 unit no-env 与 allow-all 均 900s 超时 rc=124（冷缓存+
  load 约 20-31），登记；缓存热后复跑完成。
- sa-std-unit no-env 复跑：352/364，失败名 12 与 subjectgen 段
  fail-names.txt 逐名 diff 完全相同，无新名。
- SA_POLICY_ALLOW_ALL=1 复跑：rc=0，无失败行，364/364
  （sa_pty 本轮通过）。
- Windows 交叉 tools/policy/check-windows-stage.sh <workdir>：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- contract 属性面待 contract-attr；暂定码 PSA-E21xx /
  SA-VER-003 待裁定。
- 识别仍以 raw_text + kind 为据：别名/借用写穿（经 &mut
  别名 store）不在本段范围，登记。
- 未推 GitHub，待代推后 ls-remote 回读。

总判定：PASS（派单范围：raw_text 左值之外的赋值/变异识别）。
