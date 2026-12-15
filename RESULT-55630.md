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

## 范围（JS bound 采集）
- src/emit_js/runtime_policy.zig：allow-list fs 判定由词法 fsListAllows 升级 fsBoundAllows——词法放行后 boundWithinGrant：grant 根须存在且非链接（install-root 规则，原生 unavailable roots grant nothing 同口径）、根下每级既有组件 lstat 走查、symlink 组件拒绝（no_symlinks 等价，含指向 grant 内部）、dev 变化拒绝（no_xdev）、exact-file grant 只授权自身、缺失尾段放行由操作自身报 not-found/create（exists missing 仍回 3、create 仍可建）。allow/audit 不 bound、deny/ask/legacy 不变，denial 仍由 shim 回 10。
- 未门控入口对齐原生：sa_std_fs_exists 加 fs read 门（denial=10，missing 仍 3）；sa_std_tls_client_add_ca_file 与 config_add_ca_file 加门回 10（原生 55532 denial=10；JS 既有 -22/-5 族未动）；tlsResolveCas 采集前复检，拒绝 err=10 传播为 status 10。
- deno read/write fd 身份：open 后 fstat 与 lstat dev/ino 比对、叶为链接拒绝，关叶 check-use 竞态；write 既有文件 r+ 校验后才 truncate（换链不伤目标）、新文件 wx 独占创建。deno remove recursive 在 allow-list 拒绝（镜像原生递归删 bound 拒绝），allow/audit 不变。
- 未改 Zig 原生语义、未放宽 allow-list、未新增失败名；cookie 双侧无门只登记，http ca_bundle JS 不采集。

## 验证
- fail-before（checkpoint c42715f0，probe-before.log）：17/29，fails=12。
- pass-after（probe-after.log）：rc=0，29/29。链接逃逸 dir/leaf/inner/write、exact 子路径、rootlink、相对 grant 逃逸全拒绝；grant 内正常、create、missing leaf、deny/ask/allow/audit/allow-all/legacy 对照不变；exists/TLS 三门在位。
- JS 既有探针：tools/policy/js-gate.py 4/4 PASS；js_probe_55204（run/env）9/9；js_probe_55177 词法例以真实 grant 适配重跑 6/6（原例 grant /srv/data 不存在，bound 口径下不可用根不授权，与原生一致，明说）。
- 嵌入 JS 语法：改动 5 文件抽 chunk node --check，4 文件 rc=0；runtime_net_sockets_tls.zig 片段抽取 rc=1 为既有（HEAD 同样 rc=1，IIFE 开头在另一 chunk），本段 1 行已目检。
- Windows 交叉编译门：check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。本段未动 Windows 原生面，JS Windows 语义（大小写/盘符归一化）沿 55177 词法层，bound 走查在 Windows Node 上未实测，明说。
- sa-std-unit no-env：352/364（11 fail + 1 crash），失败名 12 名与 55604 基线 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log）。
- checkpoint 纪律：探针 c42715f0（fail-before），实现 d22fc0d1 后跑回归，终版提交含本 RESULT。

## 残差登记（未做，明说）
- check-to-use 竞态：Node 无 dirfd 相对打开，mkdir/remove/exists/TLS CA/cookie 按名采集仍有窗口（grant 树可写攻击者可赢）；deno read/write 叶竞态已由 fd 身份关闭，父目录组件竞态仍在。弱于 Linux openat2，同 Windows final-path 层级明说，不冒充同等强度。
- grant 根祖先链接不检：grant 拼写为宿主 policy 配置，根自身链接拒绝、根下组件全检；祖先为链接时授权其指向树（宿主自写 grant 的语义）。
- 硬链接进 grant、bind mount 同 dev 不可区分（固有边界，同原生）；跨 dev 子 mount 拒绝（no_xdev 误拒面同原生）。
- cookie jar load/save 双侧（原生 sa_cookie.zig + JS）无 fs 门：登记待裁定，未单侧改 JS 造成双侧分叉。
- run 程序链接逃逸、bare 名 PATH 解析同原生登记；JS 无 token 机制，deny/ask 仍全拒绝（无 broker 授权面）。
- 行为变化明说：allow-list 下 grant 内链接（含指向内部）fs 拒绝；grant 根不存在/为链接时该 grant 不授权（mkdir 建 grant 根自身被拒，须宿主预建）；exists/TLS CA 在 legacy/allow-list 外由放行变 denial=10（对齐原生）；deno recursive remove allow-list 拒绝；deno write 既有只读文件仍回 1。
- wasm 面不在本段（JS emit 目标为 Node）。

## 总判定
JS bound 残差落地：fs 词法门升级 bound 走查（no_symlinks/no_xdev/rootlink/exact-file），exists/TLS CA 对齐原生门，deno 叶 fd 身份，逃逸 denial=10，allow/audit/allow-all 不变；探针 29/29、js-gate 4/4、Windows 交叉 PASS、unit 失败名集与基线一致、allow-all 364/364。check-use 竞态与 cookie 双侧无门如上登记。

## 提交与待代推
- 分支 policy-bound-js-55630，checkpoint c42715f0 + 实现 d22fc0d1 + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55630/（prerequisite f4319e41），md5 见汇报。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，待 muse 代推整链 …→55604→本段。
