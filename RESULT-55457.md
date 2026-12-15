# RESULT-55457 ruili 实现段（2026-12-16，muse relay 55457 派单）

派单原文：「ruili写面f189268验收，下一段元数据bound」。用户 2026-12-16 03:06 放行 exact scope。按 DESIGN-55204 元数据面：chmod/chown/times/stat 变体相对父 fd（fstatat/fchmodat/utimensat，AT_SYMLINK_NOFOLLOW 按入口语义，或 openat2 O_PATH 后 f* 于 fd）。Windows/JS 只登记不实现。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符，开工 /media/vdb 可用 42G。
- 段树 /media/vdb/ruili/55457/sci，分支 policy-bound-metadata-55457 叠 f189268aa757b646a2ad4fba0f5dc36afaacfed5（55322 写面 bound 终版），工作树干净。55322 及更早段树只读未动。
- sa-std-unit no-env 基线（55322 unit-noenv-fails.txt）：352/364，失败名 12 名（fs watch x2、mysql client、pty x3、net poll、mkdir_p、open_create_excl、tcp/udp setters、tcp accept_addr、tcp send_file）。

## 普查表（现核，基线 f189268）
| 入口 | 文件:行 | 现门状态 |
|---|---|---|
| sa_fs_metadata | fs.zig:533 | 词法门 read + 环境 lxStatxNoFollow（statx FDCWD NOFOLLOW）；父链链接逃逸 |
| sa_fs_metadata_json | fs_meta.zig:26 | 词法门 read + 环境 lxStatxNoFollow；同上 |
| sa_std_fs_metadata / _json / _free | std_fs.zig:460/469/478 | 转发上两入口 / 句柄释放 |
| sa_fs_metadata_is_file/is_directory/is_symlink/is_block_device/is_char_device/is_fifo/is_socket、modified/created/accessed/changed_ms、len/mode/uid/gid/ino/dev/nlink/rdev/blksize/blocks、st_* 全套、free | fs_meta.zig:42-242 | 句柄型：读已采集的 metadata 句柄快照，无路径、无门（采集入口是门） |
| sa_fs_set_permissions | fs.zig:689 | 词法门 write + lxFchmodat(FDCWD) 跟随叶链接；父链/叶链接逃逸 |
| sa_fs_set_times_ms | fs.zig:696 | 词法门 write + 环境 openFile(read_only 跟随) + futimens；逃逸 |
| sa_fs_chown | fs.zig:725 → file_ops.zig:216 chownPath | 词法门 write（chownPath 内）+ fchownat(FDCWD, 跟随)；逃逸 |
| sa_fs_lchown | fs.zig:729 → chownPath nofollow | 词法门 write + fchownat(FDCWD, AT_SYMLINK_NOFOLLOW)；叶链接本身安全，父链逃逸 |
| sa_fs_fchown | fs.zig:733 | fd/句柄型，无门（既有登记，本段不扩张） |
| sa_std_fs_exists / try_exists / len | std_fs.zig:188/194/206 | 已 bound：metadataSize → boundSize（55272 前既有）；叶链接 metaFd no_symlinks 拒绝（登记语义） |
| copyFile 权限位 | std_fs.zig:692 | fd 型 fchmod 于 bound 采集的 dst fd，已 bound |
| dir entry ino 懒 statx | dir_stat.zig:416-483 | 枚举快照 d_ino；dir_path/name 环境 statx 为注释登记路径，现核实际查询走快照（登记，不在本段面） |
| deno.zig stat/chmod/chown/times | deno.zig 全文 | 无此类入口（仅 /proc/self/statm 内存读） |
| Windows metadata 变体 | sa_std_windows/w05.zig:741 metadataStat、w06.zig:49/61 | 无门环境 stat（Windows bound 单列，登记不实现） |
| Windows set_permissions/chown/lchown | w06.zig:365/408/418 | 词法门 write 后 UNSUPPORTED；fchown w06.zig:430 无门 UNSUPPORTED（登记） |
| Windows set_times_ms | w06.zig:374 | 词法门 write + 环境 openFile + SetFileTime（Windows bound 单列，登记不实现） |
| sa_std_ssh_sftp_stat | sa_ssh.zig:451 | 远端 SFTP，非本地 fs 面，登记不在本段 |

## 验证
- fail-before（probe_55457.zig 61 例，probe-before.log）：rc=1，fails=32。词法放行+环境操作实改 grant 外 secret：metadata 经 dir/inner link 读逃逸，chmod/utimens/chown 叶链接+dir link+inner link 改逃逸且 outside 被改，lchown 父链逃逸，fifo chmod/utimens 放行，install-root-link metadata/chmod 放行，exact 换链 metadata/chmod 放行。grant 内正常对照、叶链接 metadata/lchown 本身、硬链接边界均 ok。
- pass-after（probe-after.log，终版树重跑）：rc=0 PROBE PASS 61/61。逃逸拒绝且错误名为 PolicyDenied、outside mode/mtime/uid 未改，grant 内 metadata/chmod/utimens/chown/lchown 正常，叶链接 metadata 报 link 本身、lchown 改 link 本身不触 target，exact 正常、exact 换链拒绝，硬链接边界按登记放行。
- checkpoint：探针+普查 c2187d2b（fail-before 32/61），实现 e534a974（探针 61/61）后跑回归。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。Windows 运行时未验（无 wine/Windows 主机），Windows bound 单独立项未做，Windows 元数据面仍词法门/无门 stat（普查表登记）。
- sa-std-unit no-env：352/364（11 fail + 1 crash），失败名 12 名与 55322 基线 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log）。

## 范围（元数据面 bound 采集）
allow-list 模式下元数据入口改走 bound 采集（父 fd + 叶名 / 对象身份）；allow/audit 环境操作不变；deny/ask 跟随语义改动凭身份 token 过门后环境打开校验身份再 f*，非打开类（lstat/lchown）身份 token 过门后环境执行（同读面 canonicalize/read_link 先例，检查-使用窗口登记）。
- 入口：sa_fs_metadata、sa_fs_metadata_json（及 sa_std_fs_metadata/_json 转发）、sa_fs_set_permissions、sa_fs_set_times_ms、sa_fs_chown、sa_fs_lchown。句柄型 metadata_* 变体读采集快照，无路径面。exists/try_exists/len 原已 boundSize，未动。
- bound 层（fs_read_scope.zig 元数据段）：metadataBound（exact grant 环境 lstat 校验钉住身份、grant 根 pinned fd statx、后代父 fd+叶 statx AT_SYMLINK_NOFOLLOW，叶链接报本身、父链不逃逸、dev/mnt 与 grant 一致）；openBoundMeta（exact 身份校验、grant 根 beneath 打开、后代父 fd+叶 openat2 beneath|no_magic|no_symlinks|no_xdev + NOFOLLOW，类型限普通文件/目录）+ chmodBound/utimensBound/chownBound f* 于校验后 fd；lchown 后代父 fd+叶 fchownat AT_SYMLINK_NOFOLLOW 单 syscall 改叶本身。parentLeaf 泛化为 parentLeafIn 复用。
- 路由（std_fs.zig）：metadataForPath/setPermissionsForPath/setTimesForPath/chownForPath，口径同 55272/55322（allow/audit 环境、allow-list bound、deny/ask 身份校验、denial=10 不变）。chownAmbient 自 chownPath 抽出无门环境实现，避免 token 双消费；chownPath 保留词法门+环境语义。
- 错误名：ENOENT/EACCES/EPERM/EINVAL/ENOTDIR 保留原名，解析拒绝统一 PolicyDenied=10。

## 残差登记（未做，明说）
- fchown 句柄型无门：既有登记，本段不扩张。
- dl/TLS 入界、Windows bound、JS 弱面：按裁定分期/登记，未动。Windows metadataStat 无门、set_times 词法门+环境 SetFileTime，登记待 Windows bound 段。
- deny/ask 非打开类（metadata lstat、lchown）：身份 token 过门后环境执行，检查-使用窗口登记（同 55272/55322 先例）。
- 行为变化明说：allow-list 下 grant 内链接（含指向内部）父链 metadata/chmod/times/chown/lchown 拒绝；叶链接 chmod/times/chown（跟随语义）拒绝而非改 target，metadata/lchown 作用于叶本身；fifo/设备/socket 的 chmod/times/chown 拒绝（metadata 仍可读）；exact-file grant 路径被换对象 metadata/chmod 拒绝；不可读文件（mode 000）bound chmod/times/chown 采集打开回 AccessDenied（环境 chmod 本可成功，登记）；grant 根尾斜杠形式 normalizedRequest 拒绝（同 boundSize 先例）；后代 mountpoint metadata dev/mnt 不一致拒绝（no_xdev 口径）。
- 硬链接、bind mount 之外同 mount 硬链接进 grant 与 grant 内文件不可区分：固有边界（探针 hardlink 例放行登记）；no_xdev 已拒跨 mount 后代。
- dir entry ino 走枚举快照，无环境 statx 查询面（普查登记）；sa_std_ssh_sftp_stat 为远端面不在本段。

## 提交与待代推
- 分支 policy-bound-metadata-55457，checkpoint c2187d2b + e534a974 + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55457/（prerequisite f189268），md5 见汇报与段目录 BUNDLE.md5。
- ruili 无 GitHub 合规凭证，未推 GitHub，待 muse 代推整链 …→55322→本段。
