# CENSUS-55804 current_dir/exe/args 门类 + uid/gid 静默丢弃（基线 6d247575）

派单 muse 55804：「ruili env段6d24757验收；下一段current_dir/exe/args门类+uid/gid静默丢弃。」
即 55704 RESULT 残差两项：host 信息门类待裁定、Windows uid/gid/groups ext 静默丢弃。

## 普查（现核）
| 面 | 入口 | 现门状态 |
|---|---|---|
| 原生 cwd | sa_env_current_dir (env.zig:37)、sa_deno_cwd (deno.zig:42) | 无门，泄漏 host cwd |
| 原生 exe | sa_env_current_exe (env.zig:64)、sa_deno_exec_path (deno.zig:529) | 无门，泄漏 host exe 路径 |
| 原生 args | sa_env_args_json (env.zig:76)、sa_env_argc (env.zig:81)、sa_deno_args_json (deno.zig:126) | 无门，泄漏 host argv（可含凭证/路径） |
| Windows cwd | sa_env_current_dir (w05:145)→sa_deno_cwd (w04:528) | 无门 |
| Windows exe | sa_env_current_exe (w05:153)；无 sa_deno_exec_path | 无门 |
| Windows args | sa_env_args_json/argc (w05:246/251)、sa_deno_args_json (w04:674) | 无门 |
| Windows uid/gid ext | run/spawn/spawn_stream_command_ext_uid_gid (w09:534/538/546) | 参数被丢弃（run 匿名参数），静默以 host 身份启动 |
| Windows groups ext | run/spawn/spawn_stream_command_ext_groups (w09:554/558/566) | 匿名参数丢弃，静默 |
| Windows exec ext | sa_std_process_exec_command_ext (w09:582) | uid/gid/groups 丢弃（chroot 已 UNSUPPORTED，55704） |
| Windows pidfd ext | run/spawn_command_ext_pidfd (w09:522/526) | pidfd 参数丢弃（stream 已 UNSUPPORTED）；非本段派单面，登记 |
| asm stub | build_asm_link.zig sa_env_current_exe/current_dir asm 实现 | 无 policy 上下文面，登记 |
| JS/wasm | emit_js 无此面 shim（55704 普查） | 登记 |

## 口径（不发明新规则）
cwd/exe/args 是 host 进程信息，无任一 category grant 可限定（env 逐键门管的是 env 键，
fs grant 管路径访问而非进程身份信息）。既有同类先例：sa_env_vars_json 全环境导出与
env mutators 均取 allowsUnconfinedHostInterop（仅 trusted ALLOW_ALL），注释明说
per-key grants cannot confine。本段同取该门：非 trusted 返回 0 句柄（argc 返回 0，
进程 argc 恒 >=1 故可区分），与 sa_env_get/home_dir denial 返回 0 口径一致。
Windows uid/gid/groups：同 w09 chroot/setsid 先例，has_* != 0 返回
SA_STD_ERR_UNSUPPORTED=8 并清输出句柄，不再静默丢弃；has_* == 0 语义不变。
