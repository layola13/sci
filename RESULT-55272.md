# RESULT-55272 ruili 实现段（2026-12-15，muse relay 55272 派单）

派单原文：「ruili 55204 验收 c673cbd8。bound-object 裁定：保留 no_symlinks 与 no_xdev；分期读面、写面、元数据面，dl/TLS 入界；token 绑 dev/mnt/inode/type 身份；Windows 单独立项，JS 只登记残差不做弱检查；校验失败统一10；install root 为链接拒绝绑定。下一段先做读面 bound 采集，链接逃逸 fail-before/pass-after、失败名集不新增。」

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符，开工 /media/vdb 可用 52G。
- 段树 /media/vdb/ruili/55272/sci 自 55204 树复制（排除构建缓存），头 c673cbd8febec1b847d26a682e6fee10151b69bd、工作树干净；新分支 policy-bound-read-55272 叠 c673cbd8。55204 原树未动。
- 先读 DESIGN-55204.md 全文（180 行）与 RESULT-55204.md（45 行）；设计待裁定点按本裁定落实，无冲突需登记处（no_symlinks/no_xdev 保留、token 绑身份、Windows 单列、JS 登记、失败统一 10、install root 链接拒绑，均为设计选项中裁定的一支）。

## 范围（只做读面）
allow-list 模式下读面入口改走 bound 采集；allow/audit 环境打开不变；deny/ask 只能凭身份 token 过门，环境打开后校验身份。
- 入口：sa_std_fs_open_read、sa_std_fs_open_options 只读支、sa_fs_file_open 只读支、sa_fs_read_dir_json、sa_fs_read_dir_entries（及 std 委托面）、sa_std_fs_canonicalize、sa_std_fs_read_link。整文件读 readWholeFile 与 boundSize 原已 bound，未动。
- 未做（分期登记）：写面、元数据面（sa_fs_metadata/metadata_json 等）、dl/TLS 入界、Windows bound（单独立项）、JS（只登记残差，不做弱检查）。

## 裁定落实逐项
- no_symlinks/no_xdev 保留：目录后代 openat2 beneath|no_magic|no_symlinks|no_xdev 相对钉住 grant fd 解析；grant 内指向内部的链接同样拒绝（探针 inner link 例），bind mount 后代拒绝（探针 bindmnt 例，实挂验证）。
- token 绑 dev/mnt/inode/type：Identity 增 type（S_IFMT）；grant install 时记录身份；fs 读 token 键改 `read:obj:dev=<maj>:<min>,mnt=<mnt>,ino=<ino>,type=<octal>`，宿主以 identityKeyForPath 铸造；路径键读 token 在 Linux 不再匹配（fail-closed，对象不存在时无 token 可匹配）。写 token 仍路径键，待写面期。审计 resource 字段仍路径形态。
- install root 为链接拒绝绑定：既有 no_symlinks 绑定保留，探针 rootlink 例验证读面拒绝（改前词法+环境打开可读）。
- 校验失败统一 10：bound 层失败一律 error.PolicyDenied，入口 mapError/finishErr 映射 PERMISSION_DENIED=10；ENOENT/ENOTDIR 等原语义保留（callsafe 既有口径）。
- 打开后校验：目录后代打开后 statx 身份与 grant 比 dev/mnt、类型限 reg/dir（fifo/设备/socket 拒绝，采集期 NONBLOCK 防 fifo 阻塞打开，验后清）；exact-file grant 环境打开（NOFOLLOW）后与钉住身份全等才交 fd，路径被换成链接/他文件拒绝；grant 根以 "." 相对钉住 fd 打开，不重开 label；canonicalize 经钉住 fd 的 /proc/self/fd 读回，链接组件拒绝不泄目标；read_link 父链 bound 解析、叶 readlinkat 不跟随。

## 验证（中间态，回归进行中）
- fail-before（probe_55272.zig 23 例，probe-before.log）：rc=1，fails=13。词法放行+环境打开实读 grant 外 secret（dir link/file link/read_dir/canonicalize/install-root-link/exact 换链/bind mount/inner link/fifo 均逃逸或误放），路径键 token 匹配、身份 token 不匹配。
- pass-after（probe-after.log）：rc=0 PROBE PASS 23/23。逃逸拒绝且错误名为 PolicyDenied、grant 内正常读/read_dir/canonicalize/read_link 叶目标仍成功、硬链接边界按登记放行。
- checkpoint：探针 d75bc533（fail-before），实现 112e768e（unproven）后跑探针与回归。
- 回归（sa-std-unit no-env 失败名集比对、allow-all、Windows 交叉编译）进行中，结果补记于终版。

## 回归（终版树）
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。Windows 运行时未验（无 wine/Windows 主机），Windows bound 单独立项未做。
- sa-std-unit no-env：352 pass / 12 fail（364 total），失败名 12 名与 55204 基线 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0（unit-noenv.log / unit-noenv-fails.txt）。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log；终版树三跑两绿，一跑 sa_ssh_test ssh server 例 flaky 363/364，复跑 rc=0，unit-allowall2.log）。
- 探针终版树重跑见 probe-after.log（23/23）。

## 残差登记（未做，明说）
- 写面 bound（create/write/truncate/mkdir/rename/copy 两端/unlink 全家、open_options 写支、open_create_excl）：下一分期。copy 源读随写面期。
- 元数据面 bound（sa_fs_metadata、sa_fs_metadata_json、stat 变体、chmod/chown/times）：元数据分期。boundSize/exists/len 原已 bound。read_dir 条目 lazy ino 查询仍以 dir_path/name 环境 statx（元数据面残差）。
- dl/TLS 入界（dl_open、TLS cert/key 读取）：按裁定入界，待其分期段。
- Windows bound：单独立项；Windows 读 token 仍路径键、读面仍词法门，链接逃逸面为已知残差。JS：只登记残差，不做弱检查，JS 读 token/词法门不变。
- fs_watch（inotify add_watch 路径式）、deno /proc 宿主信息读、cookie/http 宿主内部文件读：读相邻面登记，待 muse 归期。
- token 口径变化：Linux fs 读 token 必须以身份键铸造，路径键不再匹配；token 不拓宽 allow-list bound 面（与 readBoundBytes 先例一致），deny/ask 下 token 授权的环境打开经身份校验。canonicalize/read_link 在 deny/ask token 下仍环境执行（身份已在门上校验，竞态窗口登记）。
- 行为变化明说：allow-list 下 grant 内链接（含指向内部）读拒绝、fifo/设备/socket 读打开拒绝、exact-file grant 路径被换对象拒绝、open_options 只读支 custom_flags 含 CREAT/TRUNC/APPEND/O_PATH 拒绝（原可经只读支建文件）、read_dir_json Linux 改 getdents d_type 判 kind（DT_UNKNOWN 时 isDirectory/isFile 均为 false，与 read_dir_entries 既有口径一致）。
- 硬链接、bind mount 之外同 mount 硬链接进 grant 与 grant 内文件不可区分：固有边界（探针 hardlink 例放行登记）；no_xdev 已拒跨 mount 后代。

## 提交与待代推
- 分支 policy-bound-read-55272，checkpoint d75bc533（探针 fail-before）+ 112e768e（实现 unproven）+ 2399f718（RESULT 中间态）+ 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55272/（prerequisite c673cbd8），md5 见汇报与段目录 BUNDLE.md5。
- ruili 无 GitHub 合规凭证，未推 GitHub，待 muse 代推整链 …→55204→本段。
