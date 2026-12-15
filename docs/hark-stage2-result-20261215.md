# RESULT｜Hark 阶段二诊断交付结果（2026-12-15）

> 与 `docs/hark-stage2-diagnosis-20261215.md` 配对：本文只记可复现的交付事实
> （合并、测试、文件），判断与建议在简报。SAB 已封存，不在本文件范围。

## 1. 分支与提交事实

| 项 | 值 |
|---|---|
| 基线 | `main@ac1f9f298c13096114526e521761c42853c0c333` |
| 合并源 | `dot-sci-read-trajectory@d6d895b229d4ba8013fd0941f60c332f959790ab`（远端 `origin/dot-sci-read-trajectory`，本地无同名分支引用） |
| 候选 | `stage2-hark-candidate-20261215` |
| 合并提交 | `7fa5d6c1` 双亲 `ac1f9f29` + `d6d895b2`，subject `merge dot-sci-read-trajectory into stage2 Hark candidate` |
| merge-base | `5af05ba3eb254352f18abd06bf0e43f4d8a876bd` |
| 冲突 | 无（ort 策略自动合并；文件重叠集为空可解释） |
| diff stat vs main | 47 files, +21412 / -620 |
| diff stat vs dot | 24 files, +1240 / -229 |
| 文档提交 | 本文件与简报合并为一个独立提交（与合并提交分开，未改写合并历史） |
| 推送状态 | main 未推、候选未推、dot 未改动、无 force push；候选 ahead `origin/main` 180 提交（179 dot + 1 merge）+ 文档提交后 181 |

执行说明：首次 `git merge origin/dot-sci-read-trajectory -m ...` 返回
`Already up to date.`，reflog 显示 `7fa5d6c1` 于
`2026-12-15 13:28:43 +0000` 由 ort 策略落盘（并行会话已执行同合并）。
本会话核验双亲/stat 后未重复合并、未 amend、未 reset。

## 2. 定向测试结果（原文命令，rc，失败集）

环境：Zig 0.17.1，`-Dllvm=false`（本机无 LLVM 14；系统 LLVM 18 不被默认配置接受）。

```
zig test src/verifier/ownership_ledger.zig --test-filter "text ledger"
  rc=0  18/18 passed

zig test -Odebug -lc --dep sio -Mroot=src/verifier.zig -Msio=src/sa_io.zig \
  --test-filter "text dispatch"
  rc=0  91/91 passed

zig test -Odebug -lc --dep sio -Mroot=src/verifier.zig -Msio=src/sa_io.zig \
  --test-filter "text ledger"
  rc=0  20/20 passed

zig test -Odebug -lc --dep sio -Mroot=src/verifier.zig -Msio=src/sa_io.zig
  rc=0  564/564 passed

zig build -Dllvm=false sa-cli-compile
  rc=0  （产出 zig-out/bin/sa）

python3 tools/check_strict_text.py --check-only \
  --sa ./zig-out/bin/sa --work-dir /tmp/opencode/hark-work
  rc=0  passed 4 groups; no generated target executed
  compatible: strict cold/warm refused (result_binding at 4)

python3 tools/check_strict_text.py --check-only --stage2 \
  --sa ./zig-out/bin/sa --work-dir /tmp/opencode/hark-work
  rc=0  stage2: 17 matched job pairs; passed 38 groups
  unrelated-literal: strict cold/warm refused (result_binding at 1)
```

定向失败名字集：**空**。

未跑 / 超时 / 配置失败（如实）:

- `zig build -Dllvm=false test` 全量误跑一次后停止，未继续：rc=1，
  53/71 steps（13 failed），两轮口径不一致（521/554 与 373/403）；失败含
  `c_matrix_smoke`、`js_matrix_smoke`、`sa_std_runtime` 网络组、
  `trap_baseline`、`cli_smoke` 等与本次定向范围无关条目。此行仅证全量在
  `-Dllvm=false` 下不可作结论，不入验收。
- 以 `src/verifier/text_schedule.zig` 为测试根：rc=1，
  `import of file outside module path`（已由 `-Mroot=src/verifier.zig` 正确入口替代）。
- 严格脚本首次 `--stage2` 因 `--work-dir` 目录不存在 rc=1（`FileNotFoundError`），
  建目录后同命令 rc=0。属 harness 前置条件，非编译器结论。
- 未跑：LLVM 开构建矩阵、`--normal-exit`、ReleaseSafe、baseline 字节差分、
  Windows/运行时/CI（本机条件不可达，见简报 §2 未验清单）。

## 3. 交付物

| 文件 | 说明 |
|---|---|
| `docs/hark-stage2-diagnosis-20261215.md` | 诊断简报（四问、三类反例、自检、门禁） |
| `docs/hark-stage2-result-20261215.md` | 本结果文件 |

两份文件随独立文档提交入候选分支；行数见提交后 `git log` 回帖
（最终回复贴 `git log --oneline -5`、`git status --short --branch`、两文件 `wc -l`）。

## 4. 状态结论（不升格）

- 合并无冲突、定向测试全过：**已验**（§2 范围内）。
- 阶段二完成：**否**。F1 可失败借用、F2 首次发射凭据、F3 二次取用家族、
  F4 复杂调用清理对应 均未闭合；分母表未冻结。
- 合入 main：建议按简报 Q4 五条最小门禁执行；通过后合入并标注“阶段二进行中”，
  不得标注阶段二完成。
