# RESULT contract-call-20261217

段：contract call write-through（muse 58455 派单，用户
2026-12-17 08:53 exact-scope 放行，基线 a5b49248）。
分支 contract-call-20261217 叠 a5b49248，段树
/media/vdb/ruili/contract-call-20261217/sci。

## 提交链

- checkpoint 726b1b7dee9de864f4db6af7c6684dc8f42c594d
  （探针，先推盒内 origin 回读）
- 实现 edd84712358665eed510c75c02d5af5b3825d12f
- 本 RESULT 提交（头，见回报）
推盒内 origin /media/vdb/ruili/51062/sci-work，ls-remote
回读一致。未推 GitHub，未提取盒上 token。

## 形态

CONTRACT-CALL-20261217.md 落段树。contract subject（或其借用
别名）作为 call 实参时被调用方可经形参写穿，调用方入口事实
在 call 处失效，与直接写一致：stale 精确引用 E2108、断链
E2101 不变；strict/暂定码不变；无属性零变化。实参形态：
借用 &name（可带偏移）、move ^name、裸 name（指针拷贝；
标量拷贝过失效，保守登记）；名字先经别名表解析根名
（y = &x 后 call @bump(&y) / call @bump(y) 失效 x）。其他
实参段扫描内嵌 &name。常量与无借用值表达式不失效，他人
名字实参不失效。call 与 call_indirect、结果绑定
r = call ... 同样覆盖。实现：free_annotated_slice.zig
checkContractOnce 扫描加 CallArgIter（括号内顶层逗号分段），
subject 名判定抽 isSubjectName，+91/-10。

## 探针

8 例入 contract_probe_root（contract_call_probe.zig）：
借用 subject、借用别名、别名裸传、subject 裸传、subject
在后位实参、结果绑定 call 应 E2108；借用他人名字、无
subject 实参 call 应活。fail-before（基线 a5b49248）：
6 例写穿静默误收 FAIL（verify OK，TestUnexpectedResult），
2 例活 OK（初版 ptr 形参未释放 memory_leak，改形态后
fail-before 干净）。pass-after：8/8；探针根全集
518/518（基线 510 + 8）。配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash pty），
  12 失败名与基线十二名一致（fs_watch x2、mysql、
  pty x3、net x4、mkdir_p、open_create_excl），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0，无失败名。
- Windows 交叉 tools/policy/check-windows-stage.sh
  （ABS_WORKDIR=段目录/windows-work）：rc=0，windows
  closure analysis PASS，运行时未验。

## 未尽/登记

- 裸标量 subject 实参过失效：扫描不分标量值拷贝与指针
  拷贝，两者都失效（保守，不欠失效）；类型感知细化待
  后段。被调用方 @requires/@ensures 摘要不查，subject
  实参一律失效。
- 别名表全指令流一张（跨函数保守，承 contract-alias）；
  typed 借用绑定 body 层拒未解析；多函数属性全局合并/
  全 body 失效扫描保守承 contract-ret。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现七分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、本段头。

总判定：PASS（派单范围：call 传参写穿失效最小面）。
