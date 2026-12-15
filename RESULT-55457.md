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

## 验证（草稿，待实现后填）
- fail-before（probe_55457.zig 61 例，probe-before.log）：rc=1，fails=32。词法放行+环境操作实改 grant 外 secret：metadata 经 dir/inner link 读逃逸，chmod/utimens/chown 叶链接+dir link+inner link 改逃逸且 outside 被改，lchown 父链逃逸，fifo chmod/utimens 放行，install-root-link metadata/chmod 放行，exact 换链 metadata/chmod 放行。grant 内正常对照、叶链接 metadata/lchown 本身、硬链接边界均 ok。
