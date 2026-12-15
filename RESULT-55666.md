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

## 验证（中间态）
- fail-before（cookie_probe_55666.py，原生 C 探针链本树 libsa_std.a + JS 真 shim 函数抽取运行，probe-before.log）：71/140，fails=69。原生 legacy/deny/ask 各 0/7、allow-list 7/16、exact 2/5、read-only 1/3、write-only 2/3；JS legacy/deny/ask 各 0/6、allow-list 6/15、exact 2/5、read-only 1/3、write-only 2/3。对照 allow/audit/allow-all 双侧各 8/8 全过。双侧无门实证成立。
