# RESULT-55204 ruili 实现段（2026-12-15，muse relay 55204 派单）

派单原文：「ruili 55177 验收：路径归一化 dc493c0a 入账，46/46、JS 4/4、失败名集新增0。下一段两件：run 路径归一化与 fs_read_scope label 对齐，探针 fail-before/pass-after；符号链接不做词法补丁，按 bound-object 采集层出设计与最小探针，写清对象身份、打开后校验与竞态边界，设计先报 muse 再实现。整链仍待代推。」

用户 22:16 主会话放行 exact scope（run 归一化、label 对齐、bound-object 设计与最小探针，设计先报后实现）。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符。开工 /media/vdb 可用 53G。
- 段树 /media/vdb/ruili/55204/sci 自 55177 树复制，头 dc493c0a839456ccaa9930a047edbcd2bfba6e4a、工作树干净；新分支 policy-55204 叠 dc493c0a，链 …→55142 d38195f8→55177 dc493c0a。55177 原树未动。

## 改动（3 文件代码 + 探针/设计/RESULT，denial 不变）
| 文件 | 改动 |
|---|---|
| src/runtime/sa_policy.zig | run 类别改走 runListAllows（正常形相等，非前缀）；runEntriesSubset 派生收窄同口径；normalizePathAlloc 公开给 bound 层；既有 derivation 测试内扩 9 条 run 断言，总数仍 364 |
| src/runtime/sa_std/fs_read_scope.zig | label 与请求路径同走词法正常形：grant label 归一化后绑定（空 label = 相对 cwd grant「.」），请求归一化后 suffix 匹配；尾斜杠保持 fail-closed；openat2 beneath/no_symlinks 权威不变 |
| src/emit_js/runtime_policy.zig | JS 镜像 runKey/runListAllows，decide 的 run 分支走归一化，env 保持精确 |

口径（只归一化比较形态，不放宽 grant）：
- run 是单程序授权：正常形相等。`/bin/./sh`、`/bin//sh`、`/usr/../bin/sh` 等于 grant `/bin/sh`；Windows 反斜杠/盘符/UNC/ASCII 大小写同 fs 折叠，POSIX 大小写与反斜杠不折叠。
- 裸名（PATH 搜索）与 cwd 相对路径（`./sh`、`x/../sh`）永不等价——不同对象，键中以类别字节区分。
- 不做 .exe/PATHEXT 补全：`foo` 不匹配 `foo.exe` grant。扩展名补全是采集语义，登记待裁定，不在匹配器猜。
- 空/NUL entry 或 program 不匹配任何东西（改前空 entry 精确匹配空 program，本段按 fail-closed 修复，明说）。
- label 对齐：`grant//file`、`grant/sub/../file`、变体 label（`grant/./sub/..`、`grant//sub`）、exact-file 变体路径、unlink 变体路径由误拒变通过；`grant/../outside` 逃逸与尾斜杠改前改后均拒绝。label 归一化后打开同一对象（no_symlinks 仍拒链接组件）；相对逃逸 label（`../x`）仍不绑定。
- allow/audit/legacy 不经匹配器，行为不变；denial 仍 PERMISSION_DENIED=10，未动任何 denial 映射。

## bound-object 设计（先报未实现）
DESIGN-55204.md（段根）：问题与词法层不可解性、既有 bound 层覆盖面（metadata/整文件读/单条目删除）与未覆盖面（fs.zig/std_fs 其余入口、Windows 全面、JS 面）、对象身份（钉住 fd + statx 四元组）、按操作类的打开后校验原语表、竞态边界（openat2 同 syscall 解析+打开、root 替换、mount、硬链接/bind mount 固有边界、Windows 无等价物、JS 弱面）、推广分期与 8 项待裁定。bound-object 本体未实现，等 muse 裁定。

## 验证
- fail-before（probe_55204.zig 39 例：run 23 + subset 4 + label/symlink 12，probe-before.log）：rc=1，fails=20。19 例误拒（run 变体形态、subset 变体、label 变体），1 例空 entry 放行。符号链接两例改前即成立：词法层放行（residual）、bound 层拒绝。
- pass-after（probe-after.log）：rc=0 PROBE PASS 39/39。Windows 语义半在 Linux 上经 runListAllowsFor(windows=true) 实测。
- JS 镜像：js_probe_55204.py 对实际嵌入 chunk 9/9（run 变体放行、裸名/cwd 隔离、env 精确不变）；tools/policy/js-gate.py 4/4 PASS。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。
- Linux 定向测试：sa-std-unit no-env 352/364（11 fail + 1 crash），失败名集 12 名与 55177 基线 unit-noenv-fails-norm.txt 归一化后 diff 空（FAILSET_IDENTICAL），新增 0、消失 0；SA_POLICY_ALLOW_ALL=1 rc=0、error 行 0，364/364 口径不变。
- checkpoint 纪律：探针先提交 34e5ae41（fail-before），实现 diff 提交 33d91197（unproven）再跑验证，终版提交含本 RESULT 与设计。

## 未验项（明说）
- Windows 运行时未验：无 wine/Windows 主机。Windows 语义半有 Linux 显式变体探针 + 交叉编译分析 PASS；Windows 构建实际 denial 回 10 待主机复验。
- bound-object 推广未实现（设计先报）；allow-list 下未覆盖 fs 入口的符号链接逃逸面仍在，见 DESIGN-55204.md §2/§7。
- .exe/PATHEXT 补全、resourceKey/token 绑对象身份、Windows 尾点/ADS/8.3、surface-ledger 刷新：登记待裁定（承 55177 残差）。

## 提交与待代推
- 分支 policy-55204，checkpoint 34e5ae41 + 33d91197 + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55204/（prerequisite dc493c0a）。
- ruili 无 GitHub 合规凭证，未推 GitHub，待 muse 代推整链 …→55177→本段。
