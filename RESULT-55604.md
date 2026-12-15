# RESULT-55604 ruili 实现段（2026-12-16，muse relay 55604 派单）

派单：Windows bound 段。用户放行原文「Desktop release ruili: proceed Windows bound segment 55604 exact scope in relay 55605.」按 DESIGN-55204 Windows 章节候选落地：CreateFileW 打开后 GetFinalPathNameByHandleW 最终路径与 grant 根最终路径组件级比对，reparse 逃逸 denial=10。Windows 运行时本机不可验，明说未验，不伪造运行结果。JS 只登记。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符，开工 /media/vdb 可用 40G。
- 段树 /media/vdb/ruili/55604/sci，分支 policy-bound-windows-55604 叠 95f62d030f0a733a648fab51152f95c100b4cb5f（55532 dl/TLS bound 终版），工作树干净。55532 及更早段树只读未动。
- sa-std-unit no-env 基线（55532 unit-noenv-fails.txt 现核）：352/364，失败名 12 名（fs watch x2、mysql client、pty x3、net poll、mkdir_p、open_create_excl、tcp/udp setters、tcp accept_addr、tcp send_file）。
- Linux 口径现核：policy_bootstrap 词法门先行；fs_read_scope.install 非 Linux 直接返回（不绑 grant、不装 identity resolver，Windows token 仍 path-keyed）；scoped_file Windows 臂词法门后环境路径。allow/audit 环境 grant 不设防，allow-list bound，deny/ask 仅 token 过门后身份校验。

## 普查表（现核，基线 95f62d03，全部词法门、无 bound）
| 面 | 入口 | 文件:行（门） | 现门状态 |
|---|---|---|---|
| 读 | sa_fs_read_file（read_to_string/base64 委托） | w05:354 | fs read 词法门后环境 openFile |
| 读 | sa_std_fs_open_read | w05:387 | 同上 |
| 读 | sa_fs_read_dir_json / entries | w05:582/631 | fs read 门后环境 openDir 迭代 |
| 元数据 | sa_fs_metadata / metadata_json | w05:755 / w06:51 | fs read 门后 statFile 环境查 |
| 元数据 | exists/try_exists/len | w05:501/512/525 | fs read 门后 access/statFile |
| 元数据 | canonicalize / read_link | w06:266/459 | fs read 门后 realpath/readLink（泄漏目标路径） |
| 写 | sa_std_fs_open_write | w05:401 | fs write 门后 createFile（truncate 先于任何校验） |
| 写 | sa_std_fs_open_options（openFsFile） | w05:440 | flags 门后 create/open+truncate/append |
| 写 | sa_std_fs_open_create_excl | w05:475 | fs write 门后 exclusive create |
| 写 | sa_fs_write_file / write_file_base64 | w06:278/527 | fs write 门后 createFile truncate |
| 写 | remove_file / remove_dir | w05:494 / w06:340 | fs write 门后 deleteFile/deleteDir |
| 写 | remove_dir_all / remove_path | w06:347 | fs write 门后 deleteTree（递归环境走） |
| 写 | rename | w06:293-294 | 两端 fs write 门后环境 rename |
| 写 | make_dir/mkdir_p/create_dir | w06:301/308/324 | fs write 门后 makePath/makeDir |
| 写 | copy_file | w06:359-360 | read+write 门后环境 copyFile |
| 写 | set_times_ms | w06:376 | fs write 门后 open+SetFileTime |
| 写 | hard_link / symlink | w06:390-391/403 | fs write 门后 CreateHardLinkW/symLink（target 存而不授权） |
| 写 | make_temp_dir/file | w04:586/620 | 生成路径 fs write 门后 makeDir/exclusive create |
| 写 | set_permissions/chown/lchown/mkfifo/make_dir_mode/create_dir_mode | w06:318/334/370/414/424/451 | 门后 UNSUPPORTED（无采集面） |
| 无门登记 | fchown | w06:430 | 无门 UNSUPPORTED（句柄能力模型，同 POSIX 54911） |
| dl | sa_dl_open | w10:656 | allowsUnconfinedHostInterop 门，LoadLibraryW；维持不放宽 |
| TLS | tls_client add_ca_file / config add_ca_file | sa_tls_client.zig:273 / config:70 → scoped_file.readBytes | 词法门后环境路径整读（Windows 闭包内仅纯 Zig client+ws 转发；tls_server/dtls/shaped/quic/http ca 不在 Windows 闭包） |
| process | spawn 全家漏斗 spawnProcessCwd | w04:151 | run 词法门（argv[0] 正常形等值）；compat 改写 cmd/powershell 在门后，env/cwd 继承未门（既有登记） |
| net | tcp/udp/ws/http connect/listen | w11:197/216/244/284/312，w12:394/436/456，w13:41/100 | net 词法门；无 fs 面 |
| 环境 | chdir/env_set/env_delete/env_vars | w04:532/539/547，w05:207 | unconfined 门 |
| 环境 | env_get | w05:124 | env 词法门 |
| 无门登记 | cwd/current_exe/temp_dir/home/xdg 路径串 | w04:524，w05:142-190 | 只回路径串不采集，无门（同 Linux 面） |
| JS | emit_js fs/http shim | — | 词法门弱面，只登记不实现 |

## 验证
- fail-before（probe_55604.zig checkpoint 48234112，probe-before.log）：rc=1，9/18，fails=9。词法门放行 dir/leaf/case-fold/UNC/relative grant link 逃逸形态与 exact-file grant 子路径，且 allow-list/deny/ask 无 bound 校验运行（3 例）。
- pass-after（probe-after.log）：rc=0 PROBE PASS 43/43。词法放行形态登记为已证残差面，bound 谓词对最终路径判定：grant 内/精确/根/UNC 内/大小写折叠放行，dir/leaf link 逃逸、sibling 前缀、异盘、UNC 逃逸/异 share、device 命名空间、相对/drive-relative、最终路径含 ..、ADS、尾点全拒绝；exact-file 等值判定；模式表 allow/audit 不 bound、allow-list/deny/ask bound；parentPath 七例。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。Windows 运行时未验（无 wine/Windows 主机）：Win32 调用序列、GetFinalPathNameByHandleW 返回形态、reparse 属性位均为代码审查+交叉编译证据，不声称运行通过。
- sa-std-unit no-env：352/364（12 failed），失败名 12 名与 55532 基线 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0。首跑曾 350/364 多 sa_task select 与 sa_ssh_test 两名，allow-all 首跑亦 363/364 败于同一 ssh 例；整套重跑后两名消失，判时序 flaky 非本段引入（本段 Linux 面仅 scoped_file Windows comptime 臂）。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log，重跑）。

## 范围（Windows bound 采集）
- 新增 src/runtime/windows_bound.zig（561 行）：纯谓词 finalWithinGrant/finalEquals/needsBound/parentPath（平台无关，探针实测）+ Win32 半（CreateFileW FILE_READ_ATTRIBUTES+BACKUP_SEMANTICS 打开、GetFinalPathNameByHandleW 取最终路径、GetFileInformationByHandle 取属性、GetFullPathNameW 词法绝对化）。allow/audit 全 no-op，环境行为不变；allow-list 最终路径须在某 grant 根最终路径内（目录 grant 子树、文件 grant 精确等值，grant 根自身为 reparse 则该 grant 不授权，镜像 Linux install-root link 拒绝）；deny/ask token 过门后最终路径须与请求路径词法绝对化等值；逃逸/校验失败 PolicyDenied → denial=10（mapError 既有映射）。
- 句柄面（校验对象即交付/消费句柄，无二次查名）：read_file、open_read、open_write、open_options（truncate/append 定位前校验）、open_create_excl、write_file、write_file_base64、read_dir（迭代目录句柄）、metadata/len（stat 已校验句柄）、set_times（SetFileTime 前）、copy bound 臂（源句柄校验后才建目标，句柄对句柄流式）、make_temp_dir/file（创建后校验，失败删除）、TLS readBytes（读已校验句柄）。
- 创建类预检：create/truncate 入口先 checkCreateTarget（既有叶含 link 须解析在 grant 内、断链拒绝、缺失叶验父目录），防 truncate 先伤 grant 外目标后才拒绝；exclusive create 验父目录+事后句柄。
- 父目录面（叶不跟随，镜像 Linux parent-fd+leaf）：remove、remove_dir、rename 两端、create_dir、symlink link 位、hard_link 两端（源叶额外拒 reparse，防链到 grant 外目标）、make_temp 父链。grant 根自身 remove/rename 因父在 grant 外而拒绝（同 Linux）。
- 路径面：exists/try_exists checkPath（缺失叶验最近既有祖先，保 not-found 语义；断链验位置）；make_dir/mkdir_p checkPath（祖先链）；read_link 验叶位置不跟随；canonicalize bound 臂回已校验最终路径（去 \\?\ 前缀），逃逸拒绝不泄漏目标。
- remove_dir_all/remove_path bound 模式直接拒绝（递归删无 bound 形态，镜像 Linux removePath recursive 拒绝）。
- TLS：scoped_file Windows 臂 allow-list/deny/ask 先 checkPath 再交环境路径（acquire），readBytes 从已校验句柄读。dl 维持 unconfined 门未动；process run 门、net 门、env/chdir unconfined 门未动。
- 未新增 unit test（保 364 口径）；探针独立文件。

## 残差登记（未做，明说）
- Windows 运行时未验：全部 Win32 行为仅交叉编译+代码审查。GetFinalPathNameByHandleW 对 subst 盘、卷挂载点、云文件 reparse、8.3 短名的返回形态未实测。
- 打开后校验：句柄先存在后校验，拒绝时关句柄且未动字节；但 rename/remove/symlink/read_link/exists 等按名再解析入口有 check-to-use 竞态（grant 树可写攻击者可赢），Linux dirfd 相对 syscall 关闭此面，Windows 本层无等价物。
- grant 根每调用重解析不钉住：根被换成同位置真实目录即新 grant 位置；grant 祖先 junction 不检（根自身 reparse 检）。grant 内指向 grant 内的 link 放行（最终路径在内），Linux no_symlinks 拒绝——语义差明说。
- deny/ask token 仍 path-keyed（identity resolver 未装，token key 格式是宿主契约不擅改）：token 路径经任何 link、8.3 短名、subst 盘将误拒；allow-list 内 token 授权 grant 外路径亦拒绝（同 Linux bound）。
- 硬链接进 grant 的 grant 外文件、最终路径拼写仍在 grant 下的卷挂载点不可区分（固有边界，同 Linux）。
- 非 ASCII 大小写折叠不做（ASCII 折叠+其余字节精确）：最终路径均出自文件系统存储拼写，仅 case-variant 别名误拒。
- 长路径（>260 且无 \\?\ 前缀的 guest/grant 路径）校验打开失败即 bound 拒绝（fail-closed）；ADS/尾点/尾空格最终路径拒绝。
- metadata bound 臂无读权限文件：openFile AccessDenied 时回退 checkPath（属性打开校验）+环境 statFile，保语义但该臂有 check-to-use 竞态。
- copy bound 臂不复制权限位/时间（allow/audit 环境 copyFile 语义不变）。
- process bound 未做：run 门词法等值，link 程序逃逸、bare 名 PATH 解析、compat 改写、env/cwd 继承维持既有登记（Linux 链亦未 bound process）。
- JS 弱面只登记；wasm scoped_file 维持环境路径（bound 仅 Windows 臂）。
- 行为变化明说：allow-list 下 grant 内 link 指向 grant 外全拒绝（含读/写/元数据/canonicalize）；grant 根为 junction/symlink 时该 grant 不授权；remove_dir_all bound 模式拒绝；断链 create/truncate 拒绝；exact-file grant 子路径拒绝；make_temp 父链在 grant 外拒绝（此前词法门过即建）。

## 总判定
Windows bound 最小面落地：读/写/metadata/dl/TLS/process 普查全覆盖登记，fs 采集面 allow-list/deny/ask 最终路径 bound 校验、逃逸 denial=10，allow/audit 不变；探针 43/43、Windows 交叉 PASS、unit 失败名集与基线一致、allow-all 364/364。Windows 运行时未验与 check-to-use 竞态等残差如上明说，不假装全覆盖。

## 提交与待代推
- 分支 policy-bound-windows-55604，checkpoint 48234112 + 实现提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55604/sci-policy-bound-windows-55604.bundle（prerequisite 95f62d03），md5 见汇报。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，待 muse 代推整链 …→55532→本段。
