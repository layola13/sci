# RESULT-55630 ruili 实现段（2026-12-16，muse relay 55630 派单）

派单原文：「ruili Windows bound验收，下一段JS bound残差。」

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS1 入口）。开工 /media/vdb 可用 40G（df -h），复制段树后 39G，清自有已完工段 win-check 目录与探针二进制约 63M，未回 40G；JS 段为 node 轻量探针，先行并持续监控，重构建前再核。
- 段树 /media/vdb/ruili/55630/sci 自 55604 树复制（排除 .zig-cache/zig-out/target/.sa_cache/node_modules），头 f4319e4182a3e8bec2f195cd6317f4e8bc815904、工作树干净；新分支 policy-bound-js-55630 叠 f4319e41。55604 及更早段树只读未动（仅清上述自有缓存）。

## 普查（现核，基线 f4319e41）
JS policy 实现：src/emit_js/runtime_policy.zig 嵌入 chunk（307 行），词法门 fsListAllows（55177 归一化）+ run 正常形（55204）；decide allow/deny/audit/ask/allow-list，legacy 无 policy 拒绝。无 bound 校验：grant 内 symlink 逃逸词法放行（探针实证）。
| 面 | 入口 | 现门状态 |
|---|---|---|
| deno mkdir/read_text/remove/write_text | shims_misc_deno_math_sync_task.zig:212/228/243/261 | __sa_policy_fs 词法门，denial=10，采集按名（check-use 窗口） |
| sa_std_fs_exists | shims_std_fs_compress_multipart.zig:141 | 无门（原生 std_fs.zig:197 已 bound 门，denied=10） |
| sa_std_tls_client_add_ca_file | shims_std_udp_ssh_tls.zig:356 | 无门（原生 55532 scoped_file bound，denial=10） |
| tls config caFiles 采集 | runtime_net_sockets_tls.zig:423 tlsResolveCas | 无门（同上，config add 只存路径） |
| cookie jar load/save | shims_cookie.zig:231/293 | 无门；原生 sa_cookie.zig 同样无门——双侧残差，登记不单侧改 |
| http ca_bundle | shims_http_client.zig:167 | JS shim 忽略路径不采集，无 fs 面（原生 55532 已 bound） |
| policy file / audit sink | runtime_policy.zig:100/118 | 宿主配置面，非 guest 路径 |
| run/env/net/time/random | runtime_policy decide | 无 fs 采集面；run 词法等值同原生登记 |

与 Zig bound 差距：no_symlinks/no_xdev、grant root 链接拒绑、exact-file 身份、打开后校验、token 绑身份，JS 全无；Node fs 无 dirfd 相对打开（DESIGN-55204 §4）。

## 验证（中间态）
- fail-before（js_probe_55630.py 29 例，probe-before.log）：rc=1，17/29，fails=12。9 例链接逃逸/exact 子路径/rootlink/相对 grant 逃逸词法放行，3 例 exists/TLS 门缺失。对照成立：grant 内正常、missing leaf、deny/ask/allow/audit/allow-all/legacy 均符合预期。
