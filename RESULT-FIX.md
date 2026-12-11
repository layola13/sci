# sa-std-unit 修复 — RESULT-FIX（muse 47824 裁决）

- 定层段：`/media/vdb/ruili/sa-std-unit-work/RESULT.md`（95 行，md5 a8dac975…），提交 808b1f51。
- 本段分支：`sa-std-unit-layering`（基于 sci main 2e4afcea，env 族）；工作区 `/media/vdb/ruili/sa-std-unit-work/`（自 host-auth-fs2 的 worktree，host-auth-fs2 树未动）。
- 裁决：实测 7 项为准；修复 = 测试恢复上下文（108/109/110 defer 恢复 allow-all）+ 更新 317 断言为无上下文即拒；tcp_listen 归 net 族丑小鸭 A 段；定向绿后报提交代推。
- 日期：2026-12-11；只做裁决的两项修复，未 push（muse 代推）。

## 1. 改了什么（2 文件，+10/−8）

### (a) 108/109/110：defer 改为恢复先前上下文（save/restore）

根因（定层段 §3.2）：三个 sa_policy 门控测试各自 `defer clearContext()`，永久清掉 `.init_array` 安装的 allow-all 上下文；此后一切门控操作因 `active_context == null` 被拒，污染了其后 6 项测试（298/299/308/312/315/316）。

改法：每个测试在安装自有上下文（或清上下文）之前先保存 `active_context`，defer 恢复它。无 env 模式下保存的是 null，恢复即清零，与原行为一致；allow-all 模式下恢复的是 bootstrap 的 allow-all 上下文。

- `src/runtime/sa_policy.zig`，test 108 "policy gate: missing context grants no category"：
  `clearContext(); defer clearContext();` →
  `const prev_context = active_context; clearContext(); defer active_context = prev_context;`
- test 109 "policy gate: native code needs explicit host authority and it does not flow to a child"：
  `installContext(&parent); defer clearContext();` →
  `const prev_context = active_context; installContext(&parent); defer active_context = prev_context;`
- test 110 "policy gate: denial is audited, token allows exactly once, base allow keeps token"：
  `installContext(&ctx); defer clearContext();` →
  同上 save/restore。
- 全树核查：`clearContext` 仅此 3 处 defer + 317 自身的 1 处 defer 与 1 处中途 clear，无其他污染源。

### (b) 317：断言改为无上下文即拒

- `src/runtime/sa_std/sa_std_tests.zig`，test "policy gate intercepts fs open and process spawn at the std surface"（:280 附近）：
  旧注释“无上下文时调用放行”与旧断言 `SA_STD_OK` / `handle != 0` →
  新注释（RT-01：无上下文即拒）与断言 `SA_STD_ERR_PERMISSION_DENIED` / `handle == 0`；删除随后的 `_ = sa_std_close(handle)`（无句柄可关）。
- 未动：tcp_listen 门控（归 net 族丑小鸭 A 段）；sa_std/SA/SLA 门控逻辑；5 个 dot 新规则问题；317 自身顶部的 `defer clearContext()` 按裁决口径未动（裁决只令改 317 断言）。

## 2. 读数（`zig build sa-std-unit --summary all`，/tools/zig 0.17.1，单次约 1 分钟）

| 运行 | 命令要点 | 读数 | 日志 |
|---|---|---|---|
| allow-all #1（修复后） | `SA_POLICY_ALLOW_ALL=1` | **321/321 PASS**，RC=0 | `logs/allowall-fix.log` |
| allow-all #2（复核） | 同上，清 `.zig-cache` 后重跑 | **321/321 PASS**，RC=0 | `logs/allowall-fix2.log` |
| 无 env（修复后） | 不设任何 `SA_POLICY_*`，清 `.zig-cache` 后重跑 | **310/321 pass，11 fail**（RC=1） | `logs/noenv-fix.log` |

- 无 env 的 11 项失败与定层段逐名一致：watch 70/71、pty 89/90/91、net 298/299/308/312、mkdir_p 315、create_excl 316——全部是 RT-01 预期行为（无上下文即拒），**有意保持失败，未修**。
- 317 在无 env 下现为 PASS（断言即拒）；ssh [241] 本轮 PASS（定层段已记为抖动，本轮未复现）。
- 与定层段对比：allow-all 314/321（7 fail）→ 321/321（0 fail），两次复核稳定；无 env 308/321（13 fail）→ 310/321（11 fail），差额 = 317 断言修正（+1）与 ssh 抖动（+1）。

## 3. 方法备注：zig build 缓存不认环境变量

- 首次无 env 复跑曾误读：`rm -rf .zig-cache` 之前跑出的 `logs/noenv-fix.log` 初版为 "run test cached"，直接复用了 allow-all 轮的结果（321/321），RC=0。zig build 的 test step 缓存键不含进程环境变量，换模式必须清 `.zig-cache`（或换缓存目录）再跑。本段三轮有效读数均为清缓存后实测；初版缓存日志已被覆盖。
- 构建：`ZIG_GLOBAL_CACHE_DIR=/media/vdb/ruili/zig-global-cache`；`sa-runtime-bundle: wasm32-wasi/libsa_std.a missing` 一行是既有提示，与本次无关。
- 未碰 SAB；未改动 host-auth-fs2 树；未重新 clone；未在根盘开发；单次测试均 < 10 分钟。

## 4. 未决（沿用定层段 §6，不在本段裁决）

1. winsize [90] / ssh [241] 抖动根因未钉死（本轮均 PASS，未复现）。
2. listen/connect 门控不对称：`sa_std_net_tcp_listen` 未门控而 connect 门控，归 net 族丑小鸭 A 段。
3. 5 个 dot 新规则问题仍等 dot 裁决（scoped 前缀匹配、rename/link 源路径、chown 权限种、mkfifo 打开语义、台账翻转值）。
