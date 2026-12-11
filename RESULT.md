# sa-std-unit 无env 11项 / allow-all 5项既有失败定层 — RESULT

- 段分支：`sa-std-unit-layering`（基于 `2e4afcea`，sci main 头；env族）
- 工作区：`/media/vdb/ruili/sa-std-unit-work/`（git worktree 自 `/media/vdb/ruili/host-auth-fs2`，host-auth-fs2 树未动）
- 任务来源：muse relay 47756；台账：本机 `~/workspace/goals/muse-family-relay-watch/hidden_files/dot-field-source.txt`（490 项 surface 台账 + 丑小鸭 review，内无 sa-std-unit 逐项表；11/5 两数以 relay 简报为准）
- 日期：2026-12-11；只定层，不修；未 push（muse 代推）

## 1. 套件定位

- 套件 = `zig build sa-std-unit`，定义见 `build/steps_std.zig:134`，测试根 `src/runtime/sa_std.zig`，共 **321** 个测试。
- 构建：`/tools/zig/zig` 0.17.1，`ZIG_GLOBAL_CACHE_DIR=/media/vdb/ruili/zig-global-cache`。
- 两种运行模式（进程环境除策略变量外相同；`SA_POLICY_*` 一律先 unset）：
  - 无env：不设任何 `SA_POLICY_*`；
  - allow-all：`SA_POLICY_ALLOW_ALL=1`（`.init_array` 的 `policyBootstrap` 在 main 之前安装 allow-all 上下文，`trusted_native=true`，见 `src/runtime/sa_std/policy.zig:119-145`）。
- 门控总开关：`sa_policy.gate`（`src/runtime/sa_policy.zig:509-511`）——`active_context == null` 时直接返回 false（拒绝）；`decide` 在 mode=allow 时放行（`:199-219`）。即：**无上下文时一切被门控的操作都拒绝**，这是 review RT-01 定下的设计（"Gated operations do not acquire authority from an absent policy"），不是偶然行为。

## 2. 复现命令与读数

全量（`zig build sa-std-unit --summary all`，单次 < 10 分钟，均约 1 分钟）：

| 运行 | 命令要点 | 读数 |
|---|---|---|
| 无env #1 | 无 `SA_POLICY_*` | 308/321 pass，**13 fail** — `logs/noenv.log` |
| 无env #2（复核） | 同上 | 309/321 pass，**12 fail**（ssh 一项通过，见 §5）— `logs/noenv2.log` |
| allow-all #1 | `SA_POLICY_ALLOW_ALL=1` | 314/321 pass，**7 fail** — `logs/allowall.log` |
| allow-all #2（复核） | 同上 | 314/321 pass，**7 fail**，与 #1 逐名相同 — `logs/allowall2.log` |

隔离复现（关键证据）：用 `logs/drive_single.py` 驱动已编译测试二进制（zig 0.17.1 test runner `--listen=-` server 协议），**每个测试一个全新进程**，两种模式各跑一遍 13 个全量失败项；另用 `logs/drive_prefix.py` 做前缀复现（同一进程内先跑 0..k 再跑目标）与抖动重跑。结果见 `logs/single_results.json`、`logs/single_run.log`、各 `logs/single_*.stderr`。

- 隔离结论：13 项中 11 项在 allow-all 下单跑 PASS、无env 下单跑 FAIL；2 项在两种模式下单跑都 FAIL（pty winsize [90] 为抖动，policy-gate [317] 为确定性失败）。
- 全量失败项的测试序号（`logs/test_names.json`，顺序固定，与 seed 无关）：watch 70/71，pty 89/90/91，ssh 241，net 298/299/308/312，sa_std_tests 315/316/317；清上下文的 sa_policy 门控测试位于 108/109/110。

## 3. 逐项定层表

### 3.1 无env 11 项（简报口径）——全部复现，全部同一根因

11 项在无env 下确定性失败（rc=10 `SA_STD_ERR_PERMISSION_DENIED`，或 pty 的 SpawnFailed），在 allow-all 下单跑全部 PASS。

| # | 测试（序号） | 失败点原文 | 门控链 | 定层 |
|---|---|---|---|---|
| 1 | fs watch: create/modify/delete events on a directory [70] | `sa_fs_watch.zig:258` `expectEqual(OK, sa_fs_watch_add(...))` expected 0, found 10 | `sa_fs_watch_add` → `saStdPolicyAllowsFsRead`（`sa_fs_watch.zig:89`）→ `policyAllows(.fs read)` → 无上下文拒绝 | harness/策略上下文：测试行使被门控操作却无任何策略上下文；按 RT-01 设计拒绝是预期行为，不是 sa_std 缺陷 |
| 2 | fs watch: file watch events carry an empty name; closed handle errors [71] | `sa_fs_watch.zig:290` 同上，found 10 | 同上 | 同上 |
| 3 | pty: echo output is read back and exit status is 0 [89] | `sa_pty.zig:300` `spawnArgv` → `error.SpawnFailed`（`sa_pty_spawn` rc != OK） | `sa_pty_spawn` → `saStdPolicyAllowsRun`（`sa_pty.zig:105`，`core_misc3.zig:15-23` 要求 active context + `hostInteropInContext`）→ 无上下文拒绝 | 同上（spawn 需 host interop 授权） |
| 4 | pty: winsize applies at spawn and on resize; stty reports it [90] | 无env：`sa_pty.zig:362` `spawnArgv("/bin/sh", …)` → SpawnFailed（确定性） | 同上 | 同上（无env 下的失败）；allow-all 下另有抖动，见 §5 |
| 5 | pty: exec failure surfaces as exit 127 [91] | `sa_pty.zig:300` SpawnFailed（spawn 本身被拒，未走到 127 路径） | 同上 | 同上 |
| 6 | exported tcp and udp socket setters update live handles [298] | `tests_net.zig:402` `sa_std_net_tcp_connect` expected 0, found 10（此前 `sa_std_net_tcp_listen` 已通过） | `sa_std_net_tcp_connect` 门控（`std_net_tcp.zig:427` `policyAllows(.net)`）；注意 `listen` 未门控，通过 | 同上；另注意 listen/connect 门控不对称（见 §6） |
| 7 | tcp accept_addr returns peer stream and socket address [299] | `tests_net.zig:444` `sa_std_net_tcp_connect` found 10（listen 已通过） | 同上 | 同上 |
| 8 | tcp stream send_file moves file bytes over loopback [308] | `tests_net.zig:579` `sa_std_fs_open_write` found 10 | `sa_std_fs_open_write` 门控（`std_fs.zig:53`） | 同上 |
| 9 | net poll wait reports listener and stream readiness over loopback [312] | `sa_std_tests.zig:121` `sa_std_net_tcp_connect` found 10（listen 已通过） | 同上（connect 门控） | 同上 |
| 10 | sa_fs_mkdir_p creates nested dirs, is idempotent, and rejects file paths [315] | `sa_std_tests.zig:225` `sa_fs_mkdir_p` found 10 | `sa_fs_mkdir_p` 门控（`fs.zig:549`） | 同上 |
| 11 | sa_std_fs_open_create_excl: second create reports ALREADY_EXISTS [316] | `sa_std_tests.zig:251` `sa_std_fs_open_create_excl` found 10 | 门控（`std_fs.zig:168`） | 同上 |

**共同定层：harness / 策略上下文层，不是 sa_std / SA / SLA 缺陷。** 11 项的被测操作全部是已门控操作，测试本身不安装任何上下文、套件又以无env方式启动，拒绝是门控设计的预期行为。修复方向（待 muse 裁决，本次未做）：以带策略方式运行套件（如 `SA_POLICY_ALLOW_ALL=1`），或让被门控操作的测试自装上下文；任一方向都需另行裁决，不在本段内擅自改。

### 3.2 allow-all 5 项（简报口径）——按数未能复现，实测为 7 项全量稳定失败

| # | 测试（序号） | 全量 allow-all | 隔离 allow-all（新进程） | 定层 |
|---|---|---|---|---|
| 1 | exported tcp and udp socket setters [298] | FAIL（connect rc=10） | PASS | **顺序污染（harness/测试层）**：sa_policy 门控测试 108/109/110 在该测试之前运行，各自以 `defer clearContext()` 永久清掉 `.init_array` 安装的 allow-all 上下文；此后一切门控操作因 `active_context == null` 被拒。门控本身按设计工作，不是 sa_std 缺陷。证据：单跑 PASS；全量 FAIL；序号 108–110 < 298（`logs/test_names.json`） |
| 2 | tcp accept_addr [299] | FAIL（connect rc=10） | PASS | 同上 |
| 3 | tcp stream send_file [308] | FAIL（fs_open_write rc=10） | PASS | 同上 |
| 4 | net poll wait [312] | FAIL（connect rc=10） | PASS | 同上 |
| 5 | sa_fs_mkdir_p [315] | FAIL（rc=10） | PASS | 同上 |
| 6 | sa_std_fs_open_create_excl [316] | FAIL（rc=10） | PASS | 同上 |
| 7 | policy gate intercepts fs open and process spawn at the std surface [317] | FAIL（`sa_std_tests.zig:280` expected 0, found 10） | FAIL（两种模式单跑都失败，同一行） | **测试本身过期（harness/测试层）**：该测试先装 `{}` 空策略验拒绝（通过），再 `clearContext()` 后断言 `sa_std_fs_open_read` 应成功，注释称"无上下文时调用放行，'no policy, no start' 由宿主表面执行"。现行门控设计（RT-01，fs 门控已落地）下无上下文即拒绝，断言与设计矛盾。修复方向（待裁决）：把 :280 期望改为拒绝，或在测试结束时恢复 bootstrap 上下文 |

**allow-all 计数对不上的说明（未决，见 §6）：** 简报称 5 项，本树实测全量稳定 7 项（6 项顺序污染 + 1 项元测试自身）；隔离实测真失败仅 2 项（[90] 抖动 + [317] 过期断言）。5 与 7 的差额未能在本树上复现。

## 4. 门控链核对（第一手读码）

- `sa_policy.gate`：`active_context orelse return false`（`src/runtime/sa_policy.zig:509-511`）。
- `policyBootstrap` 经 `.init_array` 在 main/测试 runner 之前运行（`src/runtime/sa_std/policy.zig:119` 起，`policy_bootstrap_init_entry`）；allow-all 时安装 `{net,fs,env,run,time,random: allow}` + `trusted_native=true`，并打印 `[sa-policy] allow-all policy engaged via SA_POLICY_ALLOW_ALL (audit trace)`（全量 allow-all 日志首行有此行；无env 日志无此行）。
- `saStdPolicyAllowsRun`（`core_misc3.zig:15-23`）：需 `active_context` + `hostInteropInContext`（trusted_native 且六类全 allow）+ run 类 gate；pty spawn 与 process spawn 走此路。
- `saStdPolicyAllowsFsRead`（`core_misc3.zig:25-27`）：普通 `policyAllows(.fs read)`；fs watch add 走此路。
- fs open/read/write/create_excl/mkdir_p：普通 `policyAllows(.fs …)`（`std_fs.zig:41/53/154/168`、`fs.zig:102/237/549` 等）。
- net connect 门控（`std_net_tcp.zig:427`），net listen 未见门控调用——全量失败点均为 connect/open 在 listen 之后，listen 本身通过。

## 5. 全量中出现的另两项（简报 11/5 之外，如实登记）

- **[241] ssh server vs system ssh client: pubkey auth + exec —— 抖动，非策略失败。** 无env 全量 #1 FAIL（`sa_ssh_test.zig:348`：ssh 客户端退出码 expected 3, found 255；此前全部服务端断言均通过，stdout 已是 `pong:echo marker-cmd`）、#2 PASS；allow-all 全量两次均 PASS；隔离单跑两种模式均 PASS；前缀复现（同一进程跑 0..240 再跑 ssh，无env）PASS。定层：**测试时序抖动（测试层）**——服务端在 `send_exit(3)` 后立即 `channel_close`/`session_close`（`sa_ssh_test.zig:180-192` 的 `runTestServer` 尾部），150ms pacing 只隔了 data→exit，未隔 exit→close；负载下客户端可能在读到 exit-status 前收到关闭而报 255。根因未完全钉死（未做定向复现循环），不属于门控失败。
- **[90] pty winsize —— allow-all 下抖动。** 隔离单跑 allow-all：首批 FAIL 1 次（`sa_pty.zig:384` `waitDone(cat)` → `error.WaitTimeout`，`sa_pty.zig:345`，600 轮约 30s+ 未见 kill(9) 后的收尸），随后 3 次 PASS；再跑 5 次：1 FAIL 4 PASS；全量 allow-all 两次均 PASS。合计约 2/10 失败。`sa_pty_kill`/`sa_pty_try_wait`（`sa_pty.zig:255-282`，kill + waitpid WNOHANG）读码无缺陷；`waitDone` 注释已记载既往一次全量 contention 下超时。定层：**sa_pty/测试时序抖动**，根因未钉死，需定向 kill/reap 压力循环才能区分调度延迟与真实收尸缺陷；不是策略失败（失败时 spawn 与 kill 均已返回 OK，上下文 live）。

## 6. 未决问题

1. **allow-all 5 项与实测 7 项的差额**：本树（2e4afcea）全量 allow-all 稳定 7 项失败，两次复核逐名相同；隔离真失败 2 项。简报的 5 未能复现。候选解释：dot 计数时树/测试登记顺序不同（顺序污染的受害集随 108–110 之后被门控测试的集合而变），或口径排除了元测试 [317] 与某一抖动项。需 muse/ dot 确认口径，或以本次实测为准。
2. **winsize WaitTimeout 根因**：约 2/10 抖动，kill/reap 路径读码无缺陷；需定向压力循环（反复 spawn cat → kill → waitDone）才能定层到调度延迟还是 sa_pty 缺陷。
3. **ssh 255 抖动根因**：候选为 exit→close 未 pacing；需定向复现（循环跑 ssh 测试或延长 close 前等待）确认。
4. **listen/connect 门控不对称**：`sa_std_net_tcp_listen` 未门控而 `connect` 门控——是既有设计还是遗漏，本段只记录现象，未裁决。相关测试在有上下文时本就通过，不影响本次定层。
5. **修复方向待裁决**：(a) 套件以 `SA_POLICY_ALLOW_ALL=1` 运行；(b) 108–110/317 号测试恢复先前上下文（save/restore）；(c) 更新 [317] 的过期断言。均未实施，需 muse 指令。

## 7. 过程备注

- 2026-12-11 约 17:0x–17:1x 本机到 25027 的 SSH 曾中断（egress proxy 198.19.0.1:3128 reset/timeout，VPS3/VPS1/VPS2/serv00 均同症，Tailscale 本机无接口）；约 10 分钟后重试恢复。隔离驱动在 25027 上以 nohup 运行，不受断链影响，结果完整。
- 证据文件（均在工作区内）：`logs/noenv.log`、`logs/noenv2.log`、`logs/allowall.log`、`logs/allowall2.log`、`logs/single_run.log`、`logs/single_results.json`、`logs/single_*.stderr`、`logs/test_names.json`、`logs/drive_single.py`、`logs/drive_prefix.py`、`logs/prefix_*.stderr`。
- 未碰 SAB；未改动 host-auth-fs2 树；未重新 clone；未在根盘开发；单次测试均 < 10 分钟。
