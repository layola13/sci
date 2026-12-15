# DESIGN-55204 bound-object 符号链接采集层（设计先报，未实现）

muse relay 55204 派单第三件：「符号链接不做词法补丁，按 bound-object
采集层出设计与最小探针，写清对象身份、打开后校验与竞态边界，设计
先报 muse 再实现。」本文件是设计报告；bound-object 本体未实现，
等 muse 裁定。最小探针已跑（probe_55204.zig，见 §6）。

## 1. 问题

55177 词法归一化后，fs allow-list 匹配的是路径字符串的正常形。
grant 内符号链接指向 grant 外时，请求路径词法上在 grant 内、放行，
OS 打开时跟随链接落到 grant 外。探针实证（§6）：
`fsListAllows([grant], grant/link/secret.txt) == true`，而同一请求
经既有 bound 层（fs_read_scope，openat2 beneath+no_symlinks）
`boundSize`/`readBoundBytes` 均拒绝。

词法层原理上解不了：匹配时不存在对象，链接目标是文件系统状态，
且可在检查与打开之间被换（TOCTOU）。任何「先 realpath 再比较」
的补丁都有检查-使用竞态，且 realpath 本身跟随链接、改变语义
（grant 内的合法链接、不存在的尾组件、权限不足的中间目录）。
结论与派单一致：不在词法层打补丁，授权必须绑定到打开的对象。

## 2. 现状：已有的 bound-object 层覆盖什么

`src/runtime/sa_std/fs_read_scope.zig`（Linux）已经是 bound-object
采集的雏形，且本段刚与词法归一化对齐 label：

- install 时把每个 fs read/write grant label 以 openat2
  `no_magic|no_symlinks` 打开并钉住 fd（O_PATH）；不可用 root
  不授予任何东西，之后出现/被替换的 root 不自动绑定。
- 请求路径归一化后按 label 求 suffix，suffix 以
  `beneath|no_magic|no_symlinks|no_xdev` 相对钉住的 grant fd
  解析：不跟随任何链接、不跨 mount、不逃出 dirfd。解析与打开
  是同一次 syscall，没有检查-使用窗口。
- 对象身份：statx 的 (dev_major, dev_minor, mnt_id, inode)
  四元组（Identity）；host 预开 reader fd 必须与 exact-file
  grant 的钉住对象身份全等才可读，整数 fd 本身不是授权。
- 已覆盖入口：metadata（exists/try_exists/len 的 boundSize）、
  整文件读（readBoundBytes 的目录后代 + exact-file broker）、
  单条目删除（unlinkEntry，授权在父目录/叶名对，unlinkat
  不跟随叶）。
- 未覆盖：其余全部 fs 入口仍是「policyAllows 词法门 + 环境
  路径打开」——fs.zig 的 open/read/write/create/rename/copy/
  mkdir/chown/set_permissions/set_times/symlink 等（53197/54911
  门所在文件）、std_fs.zig 其余入口、file_ops、deno、fs_meta、
  TLS cert/key 读取，以及 Windows 全部 fs 面（w05/w06 等，
  55051/55142 门所在）。这些入口在 allow-list 模式下仍可经
  grant 内符号链接逃逸；allow/audit 模式本就是不设防的
  host grant，不在此列。

## 3. 方案：采集层 bound-object 化

原则：allow-list 模式下，授权对象 = 钉住的 grant fd + 相对
解析；词法门保留为第一道（便宜、决定 denial 语义与审计），
bound 层为权威。allow/audit/legacy 行为不变。

### 3.1 对象身份

- grant 身份：install 时钉住的 fd 即身份；label 只是寻址键
  （归一化正常形，本段已对齐）。root 被 rename/替换后能力
  仍指向原对象，不重定向——这是特性，须在文档明说。
- 目标身份：打开后 statx 四元组 (dev, mnt_id, inode) + 类型；
  需要跨调用认同一对象时（exact-file broker、token 绑定）
  用四元组全等，不用路径。硬链接使同一 inode 有多个名字：
  bound 层授权的是「经 grant 到达的对象」，硬链接进 grant
  的外部文件与 grant 内文件不可区分——登记为固有边界（§5）。
- 目录 grant 与文件 grant 分开：文件 grant 只授权该对象本身
  （读经 broker fd 或同身份校验），目录 grant 授权后代。

### 3.2 打开后校验（acquisition）

每个入口按操作类选采集原语，全部相对钉住 fd、一次 syscall
完成解析+打开，不做「检查路径再按名打开」：

| 操作类 | 原语 | 约束 |
|---|---|---|
| 读/写打开既有文件 | openat2(dirfd, suffix, flags, beneath\|no_magic\|no_symlinks\|no_xdev) | 打开后 fstat 类型校验（reg/dir 按入口） |
| 创建新文件 | openat2 父目录 suffix（beneath 同上）+ O_CREAT\|O_EXCL 于叶 | 父链不跟随链接；叶已存在即失败，不跟随预置链接 |
| mkdir/rmdir/unlink | mkdirat/unlinkat(父 fd, 叶名) | 父 fd 经 beneath 解析；叶不跟随 |
| rename/copy 两端 | renameat2(两父 fd, 两叶名)；copy 两端各自 openat2 | 两端分别授权（read 源/write 目标），同现门 |
| 元数据/权限/时间 | fstatat/fchmodat/utimensat 相对父 fd，AT_SYMLINK_NOFOLLOW 按入口语义 | 或先 openat2 O_PATH 再 f* 于 fd |
| symlink 创建 | symlinkat(target 原样存, 父 fd, 叶名) | link 路径 write 门（53197 口径不变）；target 不解析不授权 |
| read_dir | openat2 目录 fd 后 getdents 于 fd | 条目名只是名字，后续打开仍走 bound 解析 |
| dl_open | 打开 bound fd 后 fdlopen 等价物 | 平台差异大，单列裁定 |
| TLS cert/key | 同整文件读 | 宿主配置路径，是否入 bound 面待裁定 |

打开后校验清单：类型（reg/dir/other 拒绝）、身份记录（审计/
token）、权限位不回查路径。失败一律 fail-closed 映射
PERMISSION_DENIED=10（与现门一致），ENOENT 等保持原错误
语义的边界逐入口登记，不静默改码。

### 3.3 与词法层的关系

- 词法归一化（55177）+ label 对齐（本段）保证「matcher 认为
  同一对象 ⇔ bound 层同一 suffix」；bound 层不重新解释路径。
- 词法门先行拒绝的请求不进 bound 层；词法放行但 bound 拒绝
  （链接逃逸、mount 跨越、root 已替换）回 10 并审计——这是
  新增的拒绝面，须在 RESULT/发布说明明说，不是静默变化。
- resourceKey/token/audit 仍用原始路径形态（55177 残差）；
  bound 化后 token 应绑对象身份而非路径，单列裁定。

## 4. 竞态边界

- 检查-使用：解析+打开同 syscall（openat2 resolve 约束由
  内核在同一路径行走中强制），无用户态窗口。父目录 fd 钉住
  后，rename 父目录不影响已钉能力；叶名在打开瞬间被换成
  链接 → no_symlinks 使打开失败，不跟随。
- root 替换：install 后 root 路径被换对象，能力仍指旧对象
  （fail-closed 方向）；install 前 root 是链接 → no_symlinks
  拒绝绑定，grant 不生效（现行为，保留并明说）。
- mount：no_xdev 拒绝跨 mount 后代；bind mount 进 grant 的
  外部树与硬链接同类，词法/bound 均不可区分，登记边界。
  是否放宽 no_xdev（合法子 mount 误拒）待裁定。
- 并发写者：bound 层保证「打开的是 grant 内对象」，不保证
  内容不变；O_CREAT|O_EXCL 防预置链接劫持创建。
- 内核版本：openat2 需 Linux 5.6+；现 callsafe 对不支持
  一律 PolicyDenied 不回退环境打开，保留。旧内核整面拒绝
  是部署约束，明说。
- Windows：无 openat2 等价物。候选：CreateFileW 相对父
  HANDLE（NtCreateFile RootDirectory）+ FILE_FLAG_OPEN_
  REPARSE_POINT 逐组件行走、打开后 GetFinalPathNameByHandle
  与 grant 根句柄路径比对——但 final-path 比对是打开后检查，
  句柄已打开外部对象（读句柄本身即能力），且 reparse 语义
  （junction/symlink/云文件）与 POSIX 不同。Windows bound
  化是独立设计段，本设计不假装覆盖；在此之前 Windows
  allow-list 的链接逃逸面登记为已知残差（55051 已登记
  无等价物）。
- JS 镜像：Node fs 无 dirfd 相对打开的完整等价（fs.open
  路径式）；JS 面维持词法门，登记残差，或以 realpath+前缀
  做弱检查（有竞态，须明说弱于原生）。待裁定。

## 5. 固有边界（不假装解决）

硬链接、bind mount、grant 内合法链接的可用性（no_symlinks
一律拒绝，含指向 grant 内部的链接——现 bound 层行为，
推广后误拒面扩大，须裁定是否允许「解析后仍在 grant 内」
的链接：openat2 beneath 本身允许跟随不逃逸的链接，是
no_symlinks 在拒绝；放宽为仅 beneath 是语义选择）、
procfs/sysfs magic link（no_magic 已拒）、FUSE 伪造身份、
root 身份运行时的 DAC 绕过（政策层不替代 OS 权限）。

## 6. 最小探针（已跑，probe_55204.zig）

真实目录树 grant/{file.txt,sub/,link→outside} +
outside/secret.txt，allow-list read/write=[grant]：

- 词法层：fsListAllows([grant], grant/link/secret.txt)=true
  ——逃逸面实证（residual，非探针失败）。
- bound 层：boundSize(grant/link/secret.txt) 拒绝、
  readBoundBytes 同拒绝——既有层已关闭其覆盖面。
- label 对齐五例（//、grant 内 ..、变体 label、exact-file
  变体路径、unlink 变体路径）改前误拒、改后通过；逃逸
  .. 与尾斜杠改前改后均拒绝。

探针 39 例（run 23 + subset 4 + label/symlink 12）：
fail-before 20 失败，pass-after 39/39。

## 7. 推广分期（建议，待裁定）

1. 读面：fs.zig/std_fs 读打开与 read_dir 走 bound 采集
   （复用 readBoundBytes 模式扩到流式读 fd）。
2. 写面：create/write/truncate/mkdir/rename/copy/unlink
   全家（53197/54911 门入口），父 fd + 叶名模式。
3. 元数据面：chmod/chown/times/stat 变体相对父 fd。
4. dl/TLS/deno 面逐个裁定入界。
5. Windows 独立设计段；JS 弱检查或登记残差。

每期 fail-before 探针（链接逃逸例）+ 失败名集不新增 +
denial=10 不变，沿本链纪律。

## 8. 待 muse 裁定点

1. no_symlinks 全拒 vs beneath-only（允许 grant 内链接）：
   语义与误拒面取舍。
2. no_xdev 保留与否（子 mount 合法用例）。
3. 推广分期顺序与每期入口清单；dl_open/TLS 是否入界。
4. token/resourceKey 绑对象身份的形态（四元组序列化）。
5. Windows bound 设计是否单独立项；JS 面弱检查还是登记。
6. 打开后校验失败的错误码映射表（10 vs 原 errno）逐入口。
7. install 时 root 为链接拒绝绑定是否保留（现行为）。
