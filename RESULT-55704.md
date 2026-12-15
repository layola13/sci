# RESULT-55704 ruili 实现段（2026-12-16，muse relay 55704 派单）

派单原文：「ruili cookie e088c36c验收，下一段env继承/spawn cwd/chroot门。」
开工磁盘门：55721/55732 报 muse，55739「ruili豁免39G开工」裁定后续跑。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS3 46.8.78.81:25027 入口，显式 -i、unset 代理、UserKnownHostsFile；VPS1/VPS2 连接重置/超时，出口多次抖动重试后通）。开工 /media/vdb 可用 42011979776 字节，复制段树后 41378254848 字节。
- 55666 树头 e088c36ccec4dcb3d299b45a96e2d95d2090da5d、工作树干净、RESULT-55666.md 54 行 md5 dd840f6f794b2bebf6e3f91811462f8a，现核相符。55704 段树开工不存在。
- 段树 /media/vdb/ruili/55704/sci 自 55666 树复制（排除 .zig-cache/zig-out/target/.sa_cache/node_modules/win-check，603M），新分支 policy-envspawn-55704 叠 e088c36c。55666 及更早段树只读未动。

## 普查（现核，基线 e088c36c，CENSUS-55704.md 先落盘）
| 面 | 入口 | 现门状态 |
|---|---|---|
| 原生 env get | sa_env_get 逐键 policyAllows(.env) | 已有门 |
| 原生 env has/home/temp/xdg | sa_env_has/home_dir/temp_dir/xdg_* | 无门（存在性/HOME/TMPDIR/XDG 泄漏） |
| 原生 env mutate/export | set_var/remove_var/vars_json/set_current_dir+deno 别名 | allowsUnconfinedHostInterop 已有门 |
| 原生 spawn 全族 | run/spawn/stream/bidi/exec_capture/command_ext（含 cwd/chroot/uid/gid/groups/pidfd）汇入 spawnProcessConfiguredCwd | 仅 run 门；子进程全量继承 environ+guest cwd/chroot/uid/gid/groups/setsid |
| 原生 exec/pty | exec_command_ext、sa_pty_spawn | saStdPolicyAllowsRun（hostInterop+run）已有门 |
| 原生 fs chroot | sa_fs_chroot | allowsUnconfinedHostInterop 已有门 |
| Windows spawn | w04 spawnProcessCwd | 仅 run 门（注释登记 env/cwd residual，55142） |
| Windows env | w05 get 有门，has/home/temp/xdg 无门 | 镜像缺口 |
| Windows chroot ext | w09 ext_chroot/exec 静默丢弃 chroot（uid/gid/groups 同） | 静默错误答案 |
| JS guest | emit_js 无 sa_env_*/sa_std_process_*/chroot shim | 无此面实现，登记 |
| emit_c/wasm | 转发原生符号/wasm spawn+chroot UNSUPPORTED stub | 随原生门/登记 |

口径依据（不发明新规则）：core_misc3.zig saStdPolicyAllowsRun 注释明说 ambient launch 继承 host authority、executable allow-list 不是 child confinement；tools/policy/ambient-abi.py 矩阵明说 missing/deny/scoped/managed-all 全部 denial、仅 trusted（ALLOW_ALL）可 launch。fork/exec 主路未用该门是本段缺口。注：ambient-abi.c 用 SA_STD_ERR_PERMISSION_DENIED 而 sa_std.h 未定义（仅注释），该 fixture 现编译不过，登记待裁定，未在本段改头文件。

## 验证
- fail-before（envspawn_probe_55704.py，原生 C 探针链本树 libsa_std.a，子进程 /bin/sh 写 $PROBE_SECRET|$PWD note 实证 env 继承+cwd，probe-before.log）：157/205，fails=48。legacy/deny/ask 各 env_has/home/temp/xdg 泄漏 5 例；env-list-a 派生读泄漏 3 例；run-list/run-allow spawn 全族放行（含 chroot ext）11 例；managed-all spawn 放行 6 例。对照 env-allow/env-audit/env-list-b/allow-all 全过，exec_ext 四模式已正确 denial/trusted。
- pass-after（probe-after.log；fail-before 同探针 stash 实现复跑 157/205 fails=48 不变）：205/205，fails=0。11 模式 env 逐键/派生门、spawn 仅 allow-all 放行且 note 含 secret+guest cwd、chroot ext 非 trusted denial=10 无子进程、trusted 子进程 chroot 失败 exit 127、fs_chroot 口径不变。
- JS 既有探针：tools/policy/js-gate.py 4/4 PASS；js_probe_55630.py 29/29 fails=0。
- Windows 交叉编译门：check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。Windows 运行时未验，明说。
- sa-std-unit no-env：352/364（11 failed + 1 crashed；55666 为 12 failed、55630 为 11 failed + 1 crashed，同 352）。具名失败 11 名均为 55666 基线 12 名子集，新增 0；差 1 名为 pty echo（本轮落 crash 槽、日志未具名；直跑 test 二进制 segfault 在 mysql fake server 线程，既有 flaky）。不冒充逐名 diff 空。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0、日志 3276 字节与 55666 同，364/364 口径不变。
- checkpoint 纪律：普查+探针 fd310085（fail-before），实现 ec72aa90，终版提交含本 RESULT。探针中途修正：allow-list 下未授权键 sa_env_has 期望 denial=10（逐键门），fail-before 同探针复跑读数 157/205。

## 范围（env 继承/spawn cwd/chroot 门）
- spawn 主路：spawnProcessConfiguredCwd 改 saStdPolicyAllowsRun（hostInterop 先行不消费 managed token，再 run 门同 context），覆盖 run/spawn/stream/bidi/exec_capture/command_ext 全族（含 cwd/chroot/uid/gid/groups/pidfd/setsid/arg0），denial=10、无子进程。exec/pty 已有同门未动。
- env 派生读：sa_env_has 逐键门 denial=10（同 fs_exists 口径）；home_dir 门 HOME；temp_dir 门实际所用 TMPDIR/TMP/TEMP（常量 /tmp 默认不读 env 放行）；xdg home 类门实际所用 XDG_* 或回退 HOME，xdg dirs 类门实际所用 XDG_*（常量默认放行）；denial 返回 0 句柄同 sa_env_get。
- Windows 镜像：w04 spawnProcessCwd 加 allowsUnconfinedHostInterop 先行+run 门；w05 has/home/temp/xdg 按 w02 实际所用键逐键门（USERPROFILE/HOMEDRIVE+HOMEPATH/HOME、TMP/TEMP/TMPDIR、XDG_*/LOCALAPPDATA/PROGRAMDATA）；w09 ext_chroot/exec has_chroot 时 UNSUPPORTED 并清输出（同 setsid 先例），不再静默丢弃。
- 未发明新规则、未放宽 allow-list；emit_c 转发随原生门自动生效。

## 残差登记（未做，明说）
- sa_env_current_dir/current_exe/args_json/argc、sa_deno_cwd/args_json 无门（host 信息非 env，ledger unreviewed）：门类待 muse 裁定，未自决。
- JS guest 无 env/process/chroot shim：guest 调用落点未实测（无 shim 实现），登记。
- Windows uid/gid/groups ext 参数仍静默丢弃（chroot 已改 UNSUPPORTED）：待裁定是否同改。
- Windows/wasm 运行时未验（交叉编译分析证据 only）；wasm env 随 sa_std 根未验。
- 内部 env 配置读登记：sa_task SA_TASK_*（/proc/self/environ，不导出值）、tree_sitter SA_TREE_SITTER_DIR（已登记待裁定）、proxy/debug env。
- sa_std.h 未定义 SA_STD_ERR_PERMISSION_DENIED，ambient-abi.c 现编译不过：登记。
- 行为变化明说：run allow-list/run allow/audit/managed-all 下 spawn 全族由放行变 denial=10（仅 ALLOW_ALL trusted 可 launch，含 cwd/chroot ext）；legacy/deny/ask/run-* 下 env_has/home/temp/xdg 由放行变 denial（has=10、其余 0 句柄）；env allow-list 仅授权键可读派生值；Windows has_chroot 由静默忽略变 UNSUPPORTED；allow/audit env 读、env-list 授权键、allow-all 全部语义不变（探针含对照）。

## 总判定
env 继承/spawn cwd/chroot 门落地：spawn 全族统一 saStdPolicyAllowsRun（hostInterop+run），env has/home/temp/xdg 逐键门，Windows 镜像+chroot 不再静默丢弃，denial=10 口径与前段一致；探针 fail-before 157/205 fails=48 → pass-after 205/205，js-gate 4/4、js_probe_55630 29/29、Windows 交叉 PASS、unit 352/364 无新失败名（差 1 名 crash 槽如上）、allow-all 364/364。JS shim 缺失、host 信息门类、Windows uid/gid/groups 丢弃与运行时未验如上登记。段末清自有段缓存后磁盘可用量见汇报。

## 提交与待代推
- 分支 policy-envspawn-55704，checkpoint fd310085 + 实现 ec72aa90 + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55704/（prerequisite e088c36c），md5 见汇报。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，待 muse 代推整链 …→55666→本段。
