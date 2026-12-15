# RESULT-55532 ruili 实现段（2026-12-16，muse relay 55532 派单）

派单：dl/TLS bound 段。用户已放行 exact scope（relay 55556 清单）。按 DESIGN-55204 分期第 4 期：dl 维持 unconfined 门不放宽，TLS cert/key/CA 文件采集 bound 化，tree_sitter grammar 加载只登记。Windows/JS 只登记不实现。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符，开工 /media/vdb 可用 41G。
- 段树 /media/vdb/ruili/55532/sci，分支 policy-bound-dltls-55532 叠 ac002963（55457 元数据 bound 终版），工作树干净。55457 及更早段树只读未动。
- sa-std-unit no-env 基线（55457 unit-noenv-fails.txt 现核）：352/364，失败名 12 名（fs watch x2、mysql client、pty x3、net poll、mkdir_p、open_create_excl、tcp/udp setters、tcp accept_addr、tcp send_file）。

## 普查表（现核，基线 ac002963）
| 入口 | 文件:行 | 现门状态 |
|---|---|---|
| sa_dl_open / sa_dl_sym | sa_std/dlopen.zig:40/78 | 已有 allowsUnconfinedHostInterop 门（trusted_native+全 allow 才放行）；维持不放宽，allow-list 内 .so 亦拒绝 |
| tree_sitter core/grammar 加载 | sa_tree_sitter.zig:185/192/248/256 | DynLib.open 环境加载无门；只登记（本段不实现，见残差） |
| sa_std_tls_server_ctx_create cert/key | sa_tls_server.zig:364 | 词法门 read 后 OpenSSL 环境打开；grant 内 dir/inner/leaf link 逃逸 |
| sa_std_tls_server_ctx_require_client_cert ca | sa_tls_server.zig:685 | 无门，OpenSSL 环境打开逃逸 |
| sa_std_dtls_server_ctx_create cert/key | sa_dtls.zig:210 | 无门，OpenSSL 环境打开逃逸 |
| sa_std_tls_client_add_ca_file | sa_tls_client.zig:263 | 无门，bundle 环境打开逃逸（ws 转发 sa_ws_client.zig:386 同面） |
| sa_std_tls_client_config_add_ca_file | sa_tls_client_config.zig:56 | 无门存路径，握手时 handshake.zig:57 环境打开逃逸 |
| shaped profile ca_file / cert_file+key_file | sa_tls_shaped_connect.zig:74/99 | 无门，OpenSSL 环境打开逃逸 |
| quic server cert/key、client ca | sa_quic/q02.zig:555/499 | 无门，gnutls 文件 API 环境打开逃逸（本机 ngtcp2 不可用，探针 skip） |
| http v2 ca_bundle | sa_http_client/core.zig:273 | 无门 realpath+环境打开逃逸；状态族 io_error=6 |
| ctx_create_memory / ca_pem / add_ca_memory | 各内存入口 | 无路径面，不在 bound 面 |
| JS http shim ca_bundle | emit_js/shims_http_client.zig:167 | JS 弱面，登记不实现 |

## 验证
- fail-before（probe_55532.zig 286 行 57 例+quic skip 3，probe-before.log）：rc=1，25/57，fails=32。tls-server 词法门后 link 逃逸（dir/leaf link 因 cert/key 不匹配回 -5、inner link 回 0，均非拒绝）、require-ca/dtls/tls-client/config/shaped/http 全逃逸、exact sibling/rootlink 逃逸、noctx 除 tls-server/dl 外全放行。dl allow-list/noctx 拒绝、grant 内正常、allow-all 全 ok（对照成立）。
- pass-after（probe-after.log）：rc=0 PROBE PASS 57/57，skips=3（quic 本机 unsupported，代码路径已编译、运行时未验，明说）。逃逸全回 denial=10（http io_error=6），grant/sub/exact 正常，rootlink 拒绝，noctx 全拒绝，allow-all 含 dl sym 不变。
- checkpoint：探针 d11df655（fail-before 25/57），实现 e605caee（探针 57/57）后跑回归。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh rc=0，windows closure analysis: PASS（win-check.log）。Windows 运行时未验（无 wine/Windows 主机），Windows bound 单独立项未做：scoped_file 在 Windows 保留词法门+环境路径（登记残差，同元数据面口径）。
- sa-std-unit no-env：352/364（11 fail + 1 crash），失败名 12 名与 55457 基线 unit-noenv-fails.txt 逐名 diff 空（FAILSET_IDENTICAL），新增 0、消失 0。
- SA_POLICY_ALLOW_ALL=1：rc=0、error 行 0，364/364 口径不变（unit-allowall.log）。

## 范围（dl/TLS bound 采集）
- 新增 src/runtime/scoped_file.zig（轻量采集层，复用 fs_read_scope 原语不发明新规则）：acquire() 单次过门——allow/audit 环境打开（Linux 亦取 fd 校验普通文件）、allow-list openBoundRead（beneath|no_magic|no_symlinks|no_xdev 钉住 grant fd、exact-file 身份校验）、deny/ask 身份 token 预捕获+openAmbientVerified 校验、无上下文拒绝；Linux 交 C 文件 API 的是 /proc/self/fd/N（已采集描述符本身，非 guest 路径名重查）。readBytes() 从采集 fd 整读（64MiB 上限，超限响亮报错不截断）供纯 Zig bundle。
- 路由：tls_server ctx_create cert/key + require_client_cert ca、dtls cert/key、shaped ca/cert/key、quic server cert/key + client ca 走 acquire→OpenSSL/gnutls 文件 API；tls_client add_ca（ws 转发同面）、http ca_bundle 走 readBytes→addCertsFromMemory（allocator 参数化，http bundle 分配器一致）；config add_ca 改 add 时采集存 PEM 字节（ca_files 路径表删除，握手只见字节）。
- dl 维持 allowsUnconfinedHostInterop 门，未动 dlopen.zig；tree_sitter 只登记未动。
- denial：TLS/DTLS/QUIC/shaped/config = PERMISSION_DENIED 10（dtls/quic 此前无门，本段引入 +10，明说）；http 状态族 io_error=6（既有 net 门先例，登记）。shaped 采集保持在 dial 之后（拒绝仍关已连 stream，同此前文件加载失败形态）；quic server 采集在 port 校验之前（拒绝不被无关参数错误掩盖）。
- 测试随改一处：sa_tls_client add_ca_file 坏路径例改在授权上下文下测（入口已设门，noctx 缺文件由 IO 变 denial=10 是本段语义；授权下缺文件仍 IO）。

## 残差登记（未做，明说）
- tree_sitter core/grammar DynLib.open 无门：登记待裁定（原生代码加载面，同 dl 性质，是否入 unconfined 门未定）。
- QUIC 运行时未验：本机 ngtcp2/gnutls 栈 unsupported，探针 3 例 skip；采集代码已编译进探针与 unit，gnutls 读 /proc/self/fd/N 未实测。
- Windows bound、JS 弱面：登记未做。Windows scoped_file 词法门+环境路径，allow-list link 逃逸面仍在（同前段登记）。
- 行为变化明说：allow-list 下 grant 内链接（含指向内部）cert/key/CA 拒绝；install-root link grant 拒绝；config add_ca 缺文件/拒绝在 add 时报（此前 add 成功、握手才失败）；cert/key/CA 为目录/fifo/设备回 IO（此前 OpenSSL 环境打开或阻塞）；文件 >64MiB 回 IO；allow/audit 下 Linux 亦经 fd+/proc/self/fd/N（普通文件校验）；http use_tls=0 时 ca_bundle 仍忽略、shaped insecure_skip_verify 时 ca_file 仍忽略（既有语义未动）；exact-file grant 不要求 broker fd（openBoundRead 身份校验口径，同读面流式入口）。
- 硬链接、bind mount 同 mount 进 grant 不可区分：固有边界（同前段）；no_xdev 拒跨 mount 后代。
- 系统信任库 rescan/default verify paths 为宿主配置面，不在本段（无 guest 路径）。

## 提交与待代推
- 分支 policy-bound-dltls-55532，checkpoint d11df655 + e605caee + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55532/（prerequisite ac002963），md5 见汇报与段目录 BUNDLE.md5。
- ruili 无 GitHub 合规凭证，未推 GitHub、未提取盒上 token，待 muse 代推整链 …→55457→本段。
