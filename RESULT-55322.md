# RESULT-55322 ruili 实现段（2026-12-16，muse relay 55322 派单）

派单原文：「ruili读面bound验收24bdaf2e。下一段写面bound采集，父fd加叶名，链接逃逸fail-before/pass-after，失败名集不新增，denial10不变。」用户放行另含 sa_fs_write_file_base64 加门。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符，开工 /media/vdb 可用 44G。
- 段树 /media/vdb/ruili/55322/sci，分支 policy-bound-write-55322 叠 24bdaf2e77f92a89dcd95e6e90f51d6c93e74e97（55272 读面 bound 终版），工作树除上一工人探针文件外干净。55272 及更早段树未动。
- 先读 DESIGN-55204.md 与 RESULT-55272.md；裁定口径（no_symlinks/no_xdev 保留、token 绑 dev/mnt/inode/type、Windows 单列、JS 登记残差、校验失败统一 10、install root 链接拒绑）与派单无冲突。

## 范围（写面 bound 采集）
allow-list 模式下写面入口改走 bound 采集（父 fd + 叶名）；allow/audit 环境打开不变；deny/ask 只能凭身份 token 过门，环境打开后校验身份、校验后才截断。
- 入口：sa_std_fs_open_write、sa_std_fs_open_options 写支、sa_std_fs_open_create_excl、sa_fs_file_open 写支、sa_fs_file_create（经 open_write）、sa_fs_write_file、sa_fs_write_file_base64、sa_fs_rename、sa_fs_make_dir/make_dir_mode/mkdir_p/create_dir/create_dir_mode、sa_fs_copy_file 两端（源读 bound 先行、目标写 bound、权限位 fchmod）、sa_fs_hard_link、sa_fs_symlink（target 原样存不解析）、sa_fs_mkfifo、sa_deno_make_temp_dir/file。单条目删除 unlinkEntry 原已 bound，未动。
- sa_fs_write_file_base64 此前无任何 policy 门直接 createFile：现经 writeWholeFile 同 sa_fs_write_file 门+bound，denial=10。
- exact-file 写 grant 此前被 directories_only 绑定丢弃：现绑定并按读面先例 exact 优先，环境打开 NOFOLLOW、身份全等才交 fd，截断在校验后；exact 打开不带 CREAT，对象缺失不新建后拒。写 token 键改 `write:obj:dev=<maj>:<min>,mnt=<mnt>,ino=<ino>,type=<octal>`，路径键写 token 在 Linux 不再匹配（fail-closed）。
- 打开后校验：类型限普通文件（目录回 IsDir，fifo/设备/socket 拒绝；采集期 NONBLOCK 防 fifo 阻塞，验后清）、dev/mnt 与 grant 一致、叶链接永不跟随（NOFOLLOW + no_symlinks）、截断延迟到校验后（换链/换文件不被截断）。ENOENT/EEXIST/EISDIR/ENOTDIR/EACCES 保留原错误名，解析拒绝统一 PolicyDenied=10。

## 验证
- fail-before（probe_55322.zig 62 例，probe-before.log）：rc=1，fails=35。词法放行+环境打开实写 grant 外 secret（dir link/leaf link trunc/append/create、inner link、fifo、install-root-link、exact 换链、mkdir/mkdir_p/rename 双向/symlink/hardlink/mkfifo 经 dir link 均逃逸），路径键 token 匹配、身份 token 不匹配。
- pass-after（probe-after.log，终版树重跑）：rc=0 PROBE PASS 62/62。逃逸拒绝且错误名为 PolicyDenied、grant 内 create/truncate/append/sub create/mkdir/mkdir_p/rename/symlink/hardlink/mkfifo 正常、exact trunc 正常、硬链接边界按登记放行。
- checkpoint：探针 ef969888（38 例 fail-before 20）+ de327774（62 例 fail-before 35），实现 84d322f6（unproven）+ 590da3a3（探针 62/62）后跑回归。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。Windows 运行时未验（无 wine/Windows 主机），Windows bound 单独立项未做，Windows 写面仍词法门。
- sa-std-unit no-env：352/364（11 fail + 1 crash），失败名 12 名与 55272 基线 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log）。

## 残差登记（未做，明说）
- 元数据面 bound（sa_fs_set_permissions/set_times_ms/chown/lchown/metadata/stat 变体）：下一分期，仍词法门+环境操作。fchown 句柄式无门（既有登记）。
- dl/TLS 入界、Windows bound、JS 弱面：按裁定分期/登记，未动。
- remove_dir_all/remove_path 递归删除：allow-list 下仍拒绝（无 descriptor 树 walker），未放宽。
- deny/ask 非打开类写操作（mkdir/rename/symlink/hardlink/mkfifo/remove）：身份 token 过门后环境执行，对象须已存在 token 才可匹配（新建对象不可 token 授权），检查-使用窗口登记（同读面 canonicalize/read_link 先例）。rename/hard_link/copy 两端各过各的门。
- exact-file grant 的 rename/hardlink/unlink：授权在对象本身，父目录条目变更需目录 grant，exact 单独不授权（登记）。
- 行为变化明说：allow-list 下 grant 内链接（含指向内部）写拒绝、fifo/设备/socket 写打开拒绝、exact-file grant 路径被换对象拒绝且不截断、open_options 写支 custom_flags 含 O_PATH/O_TMPFILE 拒绝、copy 改流式 descriptor 拷贝+权限位（不保留时间戳/xattr，与旧 copyFile 差异登记）、deno make_temp 在 allow-list 下须落在目录 grant 内 bound 创建。
- 硬链接、bind mount 之外同 mount 硬链接进 grant 与 grant 内文件不可区分：固有边界（探针 hardlink 例放行登记）；no_xdev 已拒跨 mount 后代。
- token 口径变化：Linux fs 写 token 必须以身份键铸造，路径键不再匹配；token 不拓宽 allow-list bound 面。

## 提交与待代推
- 分支 policy-bound-write-55322，checkpoint ef969888 + de327774 + 84d322f6 + 590da3a3 + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55322/（prerequisite 24bdaf2e），md5 见汇报与段目录 BUNDLE.md5。
- ruili 无 GitHub 合规凭证，未推 GitHub，待 muse 代推整链 …→55272→本段。
