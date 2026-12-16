# RESULT-55804 ruili 实现段（2026-12-16，muse relay 55804 派单）

派单原文：「ruili env段6d24757验收；下一段current_dir/exe/args门类+uid/gid静默丢弃。」
用户 2026-12-16 09:43 CST 主会话放行 exact scope（relay 55815 清单）。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS3 入口，显式 -i、unset 代理）。
  开工 /media/vdb 可用 41414639616 字节（55829 清理后）。
- 55704 树头 6d247575cfd3e3824d75fbb60ec25636372d214c、工作树干净。
  段树 /media/vdb/ruili/55804/sci 自 55704 树复制，新分支
  policy-cwdargs-55804 叠 6d247575。55704 及更早段树只读未动。

## 普查（CENSUS-55804.md，checkpoint aae87812 先落盘）
原生+Windows sa_env_current_dir/sa_deno_cwd、sa_env_current_exe/
sa_deno_exec_path（Windows 无后者）、sa_env_args_json/sa_env_argc/
sa_deno_args_json 全部无门，泄漏 host cwd/exe 路径/argv。
Windows w09 run/spawn/spawn_stream ext_uid_gid、ext_groups 与
exec_command_ext 的 uid/gid/groups 参数被静默丢弃（以 host 身份启动）。
登记未做：Windows pidfd ext 参数丢弃（stream 已 UNSUPPORTED）、
asm stub current_dir/exe 无 policy 上下文面、JS/wasm 无此面 shim。

## 口径（不发明新规则）
cwd/exe/args 为 host 进程信息，无 category grant 可限定；同
sa_env_vars_json 全环境导出与 env mutators 先例，取
allowsUnconfinedHostInterop（仅 trusted ALLOW_ALL），非 trusted
返回 0 句柄（argc 返回 0，进程 argc 恒 >=1 可区分）。
Windows uid/gid/groups 同 w09 chroot/setsid 先例：has_* != 0 返回
SA_STD_ERR_UNSUPPORTED=8 并清输出句柄；has_* == 0 语义不变。

## 改动（5 文件 +48/-13）
- env.zig：current_dir/current_exe/args_json/argc 加门。
- deno.zig：cwd/args_json/exec_path 加门。
- w04.zig：sa_deno_cwd/args_json 加门（w05 current_dir 委托 w04）。
- w05.zig：current_exe/args_json/argc 加门。
- w09.zig：uid_gid/groups 三族 + exec ext 不再静默丢弃。

## 验证
- 探针 cwdargs_probe_55804（原生 C 链 libsa_std.a，9 模式 × 8 例：
  7 入口 + vars_json 对照）：fail-before 16/72，fails=56（8 非 trusted
  模式 7 入口全泄漏，allow-all 与对照全过）；pass-after 72/72，
  fails=0（仅 allow-all 返回句柄/argc>=2，其余全 0）。
- Windows 交叉编译门：check-windows-stage.sh rc=0，windows closure
  analysis: PASS。Windows 运行时未验，明说（uid/gid/groups
  UNSUPPORTED 为交叉编译+代码审查证据）。
- sa-std-unit no-env：352/364，12 失败名 = fs_watch×2、mysql、
  pty×3（echo/winsize/exec127）、net×4、mkdir_p、open_create_excl。
  55704 基线 11 具名 + 1 crash 槽（pty echo），本轮 pty echo 具名
  落失败槽，合计同 12 名集合，新增 0。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0、日志 3276 字节与 55704
  同，364/364 口径不变。

## 残差登记（未做，明说）
- Windows pidfd ext（run/spawn）参数仍丢弃：非本段派单面，登记待裁定。
- asm stub（build_asm_link）current_dir/exe 无门：asm 面无 policy
  上下文，登记。
- JS/wasm 无 cwd/args shim，guest 落点未实测，登记。
- Windows 运行时未验（交叉编译分析证据 only）。
- 行为变化明说：legacy/deny/ask/env-*/fs-allow/managed-all 下
  cwd/exe/args 由放行变 0 句柄（argc=0），仅 ALLOW_ALL 不变；
  Windows has_uid/gid/groups 由静默忽略变 UNSUPPORTED=8。

## 总判定
current_dir/exe/args 门类落地（unconfined host authority only，
原生+Windows 全入口），Windows uid/gid/groups 不再静默丢弃；
探针 fail-before 16/72 fails=56 → pass-after 72/72，Windows 交叉
PASS（运行时未验），unit 352/364 无新失败名，allow-all 364/364。

## 提交与待代推
- 分支 policy-cwdargs-55804，checkpoint aae87812 + 终版提交见汇报；
  推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55804/（prerequisite 6d247575），md5 见汇报。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，
  待 muse 代推整链 …→55704→本段。contract-sa-facts 排本段之后未开工。
