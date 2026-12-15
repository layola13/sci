# RESULT-55666 ruili 实现段（2026-12-16，muse relay 55666 派单）

派单原文：「ruili JS bound 6fd076ba验收，下一段cookie双侧门。」

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS1 31.58.87.230:25027 入口，显式 -i、unset 代理、UserKnownHostsFile）。开工 /media/vdb 可用 41G，复制段树后 40G。
- 55630 树头 6fd076ba4dd3ec192428ca1583882bd80687662e、工作树干净、RESULT-55630.md 58 行 md5 00a4e78ab7c67e2a24d2a152ed0225da，现核相符。55666 段树开工不存在。
- 段树 /media/vdb/ruili/55666/sci 自 55630 树复制（排除 .zig-cache/zig-out/target/.sa_cache/node_modules/win-check），新分支 policy-cookie-55666 叠 6fd076ba。55630 及更早段树只读未动。

## 普查（现核，基线 6fd076ba，先落盘）
cookie 文件面只有一对入口，双侧各一实现，路径均为 guest 给定（path/path_len），无生成路径、无 http_client 自动调用（request_header/store_response 只做内存 jar 操作）：
| 面 | 入口 | 现门状态 |
|---|---|---|
| 原生 load | src/runtime/sa_cookie.zig:1416 sa_cookie_jar_load，cwd().openFile 按名读 | 无门 |
| 原生 save | src/runtime/sa_cookie.zig:1364 sa_cookie_jar_save，cwd().createFile(truncate) 按名写 | 无门 |
| JS load | src/emit_js/shims_cookie.zig:231，fs.readFileSync 按名读 | 无门 |
| JS save | src/emit_js/shims_cookie.zig:296，fs.writeFileSync 按名写 | 无门 |
| emit_c | binding_emit_cookie_jar_fmt.zig 转发原生符号 | 随原生门 |
| wasm/Windows | cookie 不在 sa_std_windows 闭包（docs/runtime_abi_windows_unsupported.txt 列 sa_cookie_*）；wasm 随 sa_std 根 | 见残差 |

复用关系：原生 read bound 采集已有 scoped_file.acquire/readBytes（55532，路由同 55272：allow/audit ambient、allow-list openBoundRead 父fd+叶名 no_symlinks/no_xdev/exact 身份、deny/ask token 身份校验、denial=PolicyDenied→10）；write bound 采集在 std_fs.openWriteFileForPath/writeWholeFile（55322，openBoundWrite/openAmbientVerifiedWrite），但 std_fs 经 sa_std.zig 聚合根与 sa_cookie 互引，cookie 直引成环，故在 scoped_file 补 write 对应物复用同一 bound_scope 原语。JS 侧 __sa_policy_fs 已是 bound 走查（55630 fsBoundAllows/boundWithinGrant），deno read/write 另有 fd 身份叶校验手法可镜像（限 allow-list，不误伤 allow/audit 链接语义）。
错误口径：cookie 现有 OK=0/INVALID=1/HANDLE=2/NOT_FOUND=3/NOMEM=5/IO=6，无 10；双侧 denial 统一回 10（SA_STD_ERR_PERMISSION_DENIED，与既有链一致），其余 IO 仍 6、参数仍 1、句柄仍 2。
单测面：sa_cookie.zig netscape round-trip 单测在 sa-std-unit 内直接 save/load，门后须装 TestPolicy fs-allow（test_policy.zig 既有模式，同 TLS 段）；tests/http_cookie.sla 用 /tmp 路径，legacy 下将 denial（行为变化登记）。

## 验证
- fail-before（cookie_probe_55666.py，原生 C 探针链本树 libsa_std.a + JS 真 shim 函数抽取运行，probe-before.log）：71/140，fails=69。原生 legacy/deny/ask 各 0/7、allow-list 7/16、exact 2/5、read-only 1/3、write-only 2/3；JS legacy/deny/ask 各 0/6、allow-list 6/15、exact 2/5、read-only 1/3、write-only 2/3。对照 allow/audit/allow-all 双侧各 8/8 全过。双侧无门实证成立。

- pass-after（probe-after.log，最终探针绝对路径口径；fail-before 同探针 stash 实现复跑 71/140 fails=69 不变）：140/140，fails=0。原生 legacy/deny/ask 各 7/7、allow/audit/allow-all 各 8/8、allow-list 16/16（链接目录/叶链接逃逸、grant 外 denial=10 且无副作用、grant 内缺失 load 仍 IO=6、exact/read-only/write-only 不对称正确）；JS 同口径 6/6、8/8、15/15、5/5、3/3、3/3。
- JS 既有探针：tools/policy/js-gate.py 4/4 PASS（js_gate_rc=0）；js_probe_55630.py 29/29 fails=0。
- Windows 交叉编译门：check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。cookie 不在 Windows 闭包，scoped_file writeBytes 的 Windows 臂（checkCreateTarget/checkHandle）随闭包分析通过，Windows 运行时未验，明说。
- sa-std-unit no-env：352/364（12 failed；基线 55630 为 11 failed + 1 crashed，同 352），失败名 12 名与 55630 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0。cookie persistence 单测装 TestPolicy fs-allow 后通过。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log 与 55630 同 3276 字节）。
- checkpoint 纪律：探针+普查 d2e9b3f9（fail-before），实现 3c6fb02b，终版提交含本 RESULT。探针中途修正：相对路径+绝对 grant 在门词法层即 denial（全 fs 面既有语义），探针改绝对路径口径，fail-before 同探针复跑读数不变。

## 范围（cookie 双侧门）
- 原生 load：sa_cookie.zig 改走 scoped_file.readBytesCapped（新增 cap 参数，历史 16 MiB 上限保留），read bound 采集（allow/audit ambient、allow-list 父fd+叶名 no_symlinks/no_xdev/exact 身份、deny/ask token 身份校验），denial=10，其余失败仍 ERR_IO=6。
- 原生 save：scoped_file 新增 writeBytes（write bound 对应物，复用 bound_scope openBoundWrite/openAmbientVerifiedWrite，父fd+叶名、exact 身份校验后才 truncate、deny/ask token 身份校验、新文件不可 token 授权；Windows checkCreateTarget 预检+checkHandle 后写），sa_cookie save 改走之，denial=10，其余 ERR_IO=6。WRONLY 采集保留只写文件可 save 语义。
- JS load/save：shims_cookie.zig 先 __sa_policy_fs(path, read/write) 门（55630 bound 走查），denial=10；allow-list 下再走 fd 身份叶校验（load open r 后 fstat/lstat 比对；save 既有文件 O_WRONLY 不截断打开、校验后 ftruncate 写，新文件 O_EXCL 独占创建），关叶 check-use 竞态；allow/audit/allow-all 保持原 readFileSync/writeFileSync 链接语义不误伤。
- 未发明新规则、未放宽 allow-list、未单侧改；emit_c 转发随原生门自动生效。

## 残差登记（未做，明说）
- JS 父目录组件 check-use 竞态仍在（Node 无 dirfd 相对打开，grant 树可写攻击者可在门走查与 open 之间换父组件；叶竞态已由 fd 身份关闭）。弱于 Linux openat2，同 55630 登记层级，不冒充同等强度。
- Windows：cookie 不在 sa_std_windows 闭包（既有 unsupported 登记未动）；writeBytes Windows 臂只有交叉编译分析证据，运行时未验，check-to-use 窗口同 55604 登记。
- wasm：cookie 随 sa_std 根，scoped_file 非 Linux 臂走 gate+ambient，wasm 运行时未验。
- 硬链接进 grant、bind mount 同 dev 不可区分（固有边界，同原生既有登记）。
- 行为变化明说：legacy/deny/ask 下 cookie load/save 由放行变 denial=10（双侧）；allow-list 下 grant 内链接（含指向内部）load/save denial=10、grant 外 denial=10、read/write grant 不对称分别生效；原生 load 非普通文件（fifo/目录）由可能阻塞/IO 变 ERR_IO 不阻塞；tests/http_cookie.sla 的 /tmp 路径在 legacy 下将 denial（须 allow/allow-all 或 grant 覆盖）；allow/audit/allow-all 语义不变（探针含叶链接 load、写链接 save 对照）。

## 总判定
cookie 双侧门落地：原生 load/save 走既有 read/write bound 采集，JS load/save 走 __sa_policy_fs bound 走查+allow-list fd 叶身份，denial 双侧统一=10，allow/audit/allow-all 不变；探针 fail-before 71/140 fails=69 → pass-after 140/140，js-gate 4/4、js_probe_55630 29/29、Windows 交叉 PASS、unit 失败名集与 55630 基线逐名一致、allow-all 364/364。JS 父组件竞态与 Windows/wasm 运行时未验如上登记。段末清自有段缓存（.zig-cache/zig-out/probe 树约 871M）后 /media/vdb 可用 38G（开工 41G，他线占用增长，非本段可清范围，明说）。

## 提交与待代推
- 分支 policy-cookie-55666，checkpoint d2e9b3f9 + 实现 3c6fb02b + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55666/（prerequisite 6fd076ba），md5 见汇报。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，待 muse 代推整链 …→55630→本段。
