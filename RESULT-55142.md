# RESULT-55142 ruili 实现段（2026-12-15，muse relay 55142 派单）

派单原文：「Windows process spawn/run 权限门。基线 policy-windows-55051 提交 5f372c7f，叠在现有链上。先普查 Windows 与 POSIX process 入口、现有 run gate、env/chdir/spawn 继承面；实现最小单咽喉门，denial 口径与现有 policy 一致，合法 allow-all 不变。验收：fail-before/pass-after 探针、Windows 交叉编译门、Linux 定向测试失败名集不新增、RESULT 与 bundle、提交回读。路径归一化不要并入本段，单列残差。」

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS1 31.58.87.230 入口）。开工 /media/vdb 可用 66G（>40G 红线，未清理）。
- 55051 段树头 5f372c7f5aff0112d302c7987ea794dac69ec642（分支 policy-windows-55051，叠 fa806ba7←edf1de5a），工作树干净，与派单一致。
- 段树 /media/vdb/ruili/55142/sci 自 55051 树复制（排除 .zig-cache/zig-out/target/.sa_cache），新分支 policy-windows-process-55142 叠 5f372c7f。55051 原树未动（仅只读链接其 artifacts lib 做 POSIX 口径探针）。

## 普查结论
### Windows 入口全集（24 个 spawn/run/exec export，全部单咽喉）
- w09.zig 22 个：run/run_cwd、spawn/spawn_cwd、spawn_stream/spawn_stream_cwd、run/spawn/spawn_stream_command_ext 及 pidfd/uid_gid/groups/chroot 变体（委托 command_ext 三件套）、exec_command_ext（委托 run_command_ext 后 wait+exit）。
  - 例外：spawn_stream_command_ext_pidfd 直接回 UNSUPPORTED，不 spawn。
  - uid_gid/groups/chroot 变体在 Windows 忽略对应参数后委托 command_ext（既有行为，本段未改）。
- w10.zig 2 个：exec_capture/exec_capture_cwd（委托 w09 run/run_cwd）。
- 全部最终汇入 w04.zig spawnProcessCwd（spawnProcess/spawnStreamProcess(Cwd)/spawnProcessNoArgs 亦然；spawnProcessNoArgs 现无调用方，死代码但同咽喉）。
- Windows 树内 Child.init 与 child.spawn() 各仅 1 处，均在 w04 spawnProcessCwd；无 CreateProcess/ShellExecute/WinExec/system/popen 直达面。pthread_spawn（w08）是线程非进程。Windows 无 spawn_bidi export（POSIX 有）。
- 改前 w09/w10/w04 process 面 policyAllows run 门命中 0（w04 已有 fs/unconfined 门，process 面无）。

### POSIX 对照（现有 run gate 层）
- 咽喉 spawn.zig spawnProcessConfiguredCwd:156 `policyAllows(.{ .run = argv[0] })`，denial error.PolicyDenied → core_misc mapError → SA_STD_ERR_PERMISSION_DENIED=10。26 个 run/spawn/exec export 全经此咽喉，唯 exec_command_ext（std_process.zig:185）因非 fork 路径单独先门（saStdPolicyAllowsRun，denial 同 10）。
- 门对请求程序 argv[0] 判定，不对 arg0_override 判定；cwd/env 不门。

### env/chdir/spawn 继承面
- Windows：child.cwd=cwd（Child.spawn 应用）；env_map 未设，子进程全量继承父 env。compat 改写（allocCompatArgv）对 /bin/true、/bin/sleep、/bin/sh -c 替换为 COMSPEC/cmd.exe 或 powershell.exe，读 COMSPEC/SystemRoot env。
- POSIX：envpFromCurrentProcess 全量继承 environ；cwd 在子进程 chdir；同样不门 env/cwd。
- 两侧 chdir/env_set 本身已有 allowsUnconfinedHostInterop 门（Windows w04:529/538、POSIX 对应面），但 spawn 时的 cwd 参数与 env 继承无门——与 POSIX 现口径一致，本段不发明新规则，登记残差。

## 改动（3 文件代码 + 探针/RESULT，denial 一律 PERMISSION_DENIED=10）
| 文件 | 改动 |
|---|---|
| src/runtime/sa_std_windows/w04.zig | spawnProcessCwd 内 argvFromEntries 后、allocCompatArgv 前加单咽喉 run 门：`policy_bootstrap.policyAllows(.{ .run = argv[0] })`，denial `return error.PolicyDenied`（+10 行含注释）。门在 compat 改写前：请求程序被拒时不读 COMSPEC、不 substitute cmd/powershell、无子进程、无副作用；allow-all 下 policyAllows 恒真，行为不变。 |
| src/runtime/sa_std_windows/w02.zig | mapError 加 `error.PolicyDenied => SA_STD_ERR_PERMISSION_DENIED` + import（+2 行）。必需：改前 mapError 无 PolicyDenied 分支，咽喉抛错会落 else→IO=6（AccessDenied/PermissionDenied→ACCESS=4），denial 口径与 POSIX 的 10 不一致。 |
| src/runtime/sa_std/sa_std_tests.zig | restore-52865 测试内扩 8 条断言：deny-all 下 POSIX run/spawn/exec_capture 须 denied=10 且 handle/out/err=0（Windows 门的口径参照，总数仍 364）。 |

- 门型选择：policyAllows(.run) 而非 allowsUnconfinedHostInterop——镜像 POSIX spawn 咽喉，scoped policy 可按程序 allow-list 放行，与现有 run 口径一致，未发明新规则。
- arg0_override 不单独门（同 POSIX）；compat 替换后的 cmd/powershell 不单独门（门对请求程序判定，同 POSIX 对 argv[0] 判定）——scoped allow /bin/true 等 compat 程序即放行其 cmd 替身，登记残差。

## 验证
- fail-before（probe_55142.py 静态可执行探针，probe-55142-before.log）：rc=1，spawn_exports=24、spawn_sites 仅 w04 两处、choke_gate_offset=-1、mapError 无 PolicyDenied 映射——Windows 面未门控实证。
- POSIX 口径探针（probe_55142_posix.c 链 55051 artifacts lib，probe-55142-posix-before.log）：legacy run/spawn/exec_capture 全 status=10 handle=0；SA_POLICY_ALLOW_ALL=1 全 status=0、wait code=0。这是要镜像的 denial/allow 口径。
- pass-after（probe-55142-after.log）：rc=0 PROBE PASS，choke_gate_offset=958 < compat_offset=1058 < child_offset=1192，permission_denied_value=10，POSIX 参照门仍在。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh（zig 0.17.1）rc=0，windows closure analysis: PASS，win-check.log 留证（checkout_commit 为本段头、工作树干净）。
- Linux 定向测试（单次上限 570s 内完成）：
  - sa-std-unit no-env：352 pass / 12 fail（364），rc=1；失败名集 12 名与 55051 基线 unit-baseline-fails.txt 逐名完全一致（归一化 " failed:" 后缀后 diff 空），新增 0、消失 0。restore-52865（含新断言）不在失败集。
  - sa-std-unit SA_POLICY_ALLOW_ALL=1：rc=0，error 行 0，364/364 全绿（合法 allow-all 不变）。
- checkpoint 纪律：diff 一出现先提交 44f615ed（unproven）再跑交叉编译/unit，验证后终版提交（含本 RESULT）。

## 未验项（明说）
- Windows 运行时未验：本机无 wine/Windows 主机，Windows 半只有交叉编译分析 PASS + 静态探针/调用点 grep 证据；fail-before/pass-after 运行时证据为 POSIX 口径半 + Windows 结构半。denial 在 Windows 运行时实际回 10、无副作用、allow-all 实际 spawn 成功，均待 Windows 主机/wine 复验。

## 残差登记（未做）
- 路径归一化（派单明令不并入）：run 门对 argv[0] 原样判定，allow-list 须与调用形态同形（大小写、斜杠、.exe 后缀、相对/绝对、PATH 查找形态均未归一），与 fs 面既有口径同。
- env 全量继承 + spawn cwd 参数不门（两侧一致现状）；若要 scoped 下净化 env 或门 cwd 需 muse 新裁定，未自行扩张。
- compat 替身（cmd/powershell）不单独门，见上。
- spawnProcessNoArgs 死代码（无调用方）保留未删，同咽喉已被门覆盖。
- surface-ledger 中 process 行状态未刷新（基点既有 evidence 过期，55051 已登记），待 ledger 刷新段。
- 段外既有登记不变：POSIX sa_fs_write_file_base64 反向漏、env 路径 getter/env_has。

## 提交与待代推
- 分支 policy-windows-process-55142，commit 见汇报；推盒内 origin 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55142/（prerequisite 5f372c7f）。
- ruili 无 GitHub 合规凭证，未推 GitHub，待 muse 代推整链 …→55051→本段。
