# 55704 普查（基线 e088c36c，现核）

派单：「ruili cookie e088c36c验收，下一段env继承/spawn cwd/chroot门。」

## 原生 env 读
| 入口 | 现门 |
|---|---|
| sa_env_get (env.zig:31) | 逐键 policyAllows(.env=key) ✓ |
| sa_env_has (env.zig:124) | 无门，存在性泄漏 |
| sa_env_home_dir (env.zig:59) | 无门读 HOME |
| sa_env_temp_dir (env.zig:52→tempRootAlloc) | 无门读 TMPDIR/TMP/TEMP |
| sa_env_xdg_* (env.zig:92-118) | 无门读 XDG_*，home 类回退读 HOME |
| sa_env_vars_json | allowsUnconfinedHostInterop ✓ |
| sa_env_set_var/remove_var/set_current_dir + sa_deno_env_set/delete/chdir 别名 | allowsUnconfinedHostInterop ✓ |
| sa_env_current_dir/current_exe/args_json/argc、sa_deno_cwd/args_json | 无门（非 env，host 信息；ledger unreviewed，登记待裁定） |
| sa_env_split/join_paths_json | 纯函数 |
| sa_task envUsize (/proc/self/environ) | 内部调度配置 SA_TASK_*，不导出值，登记 |
| tree_sitter SA_TREE_SITTER_DIR / proxy env / SA_* debug env | 内部配置读，登记（tree_sitter 已登记待裁定） |

## 原生 spawn（env 继承 / cwd / chroot）
全部 launch 入口（run/run_cwd/spawn/spawn_cwd/spawn_stream[_cwd]/spawn_bidi[_cwd]/
exec_capture[_cwd]/command_ext 全族含 pidfd/uid_gid/groups/chroot）汇入
spawn.zig spawnProcessConfiguredCwd：仅 policyAllows(.run=argv[0])。
子进程全量继承 environ（envpFromCurrentProcess）、guest cwd chdir、guest chroot、
uid/gid/groups/setsid/pgid/arg0 均在 run 门后无附加门。
既定口径已写在 core_misc3.zig saStdPolicyAllowsRun 注释（ambient launch 继承 host
authority，executable allow-list 不是 child confinement，hostInterop+run 双门同 context）
与 tools/policy/ambient-abi.py 矩阵（missing/deny/scoped/managed-all 全部 denial，
仅 trusted=ALLOW_ALL 可 launch，子进程 note 含 env 值+cwd）。exec_command_ext 与
sa_pty_spawn 已用 saStdPolicyAllowsRun；fork/exec 主路未用——本段补齐。
sa_fs_chroot 已 allowsUnconfinedHostInterop ✓。
lxExecvpeZ PATH 查找读 environ（子进程侧，门后）。
Child.init 其余站点（tls_server/ws_client/quic/http sse）为测试辅助（openssl/curl），非 guest 面。

## Windows（交叉编译，运行时未验）
w04 spawnProcessCwd 仅 run 门，注释明说 env/cwd 继承 registered residual（55142）；
w05 env 镜像同原生（get 有门，has/home/temp/xdg 无门）；
w09 ext_chroot/exec_command_ext 静默丢弃 chroot 参数（uid/gid/groups 同丢弃，登记）；
w06 sa_fs_chroot unconfined ✓。

## JS guest / emit_c / wasm
emit_js 无 sa_env_*/sa_std_process_*/chroot shim（grep 无落点），guest 无此面实现，登记。
emit_c 转发原生符号，随原生门。
wasm：spawn/chroot UNSUPPORTED stub；env 随 sa_std 根，运行时未验，登记。

## 本段最小门（沿既有口径，不发明新规则）
1. spawnProcessConfiguredCwd 改 saStdPolicyAllowsRun（hostInterop 先行不消费 token，
   再 run 门同 context）；Windows w04 镜像（allowsUnconfinedHostInterop+run 门）。
2. sa_env_has 逐键门，denial=10（同 fs_exists 口径）；Windows w05 镜像。
3. home/temp/xdg 派生读按实际所用键逐键门（xdg home 类回退 HOME 亦门 HOME；
   xdg dirs/temp 无 env 时常量默认不读 env，放行）；denial 返回 0 句柄（同 get）。
   Windows w05/w02 镜像（USERPROFILE/HOMEDRIVE+HOMEPATH/HOME、TMP/TEMP/TMPDIR、
   XDG_*/LOCALAPPDATA/PROGRAMDATA 按实际所用键）。
4. Windows ext_chroot/exec has_chroot 时 UNSUPPORTED（同 setsid 先例），不再静默丢弃；
   uid/gid/groups 丢弃登记待裁定。
登记不自决：current_dir/current_exe/args/argc/deno_cwd 门类、JS shim 缺失、
Windows uid/gid/groups 丢弃、内部 env 配置读、wasm env 运行时。
