# ASM 队列 41f：网络族 sa_std 运行时符号补真实语义（分支 `asm-host`，基点 `a6ac49dc`）

纪律：只走 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM**。
发射器由当前 HEAD 的 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建到
`/tmp/asm_emit_rtnet`；全部语料逐个串行，包在 `ulimit -v 8000000`（8 GB）
地址空间护栏内，未见进程异常膨胀。

## 1. 本段名单（普查登记为准，36 枚，一枚不漏、不夹带别段）

名单逐枚抄自 `RESULT-ASM-HOST.md` §4「真缺宿主符号：符号名与所属簇」的
`sa_std 运行时/插件符号` 簇，范围行 2139–2163（HTTP）、2169–2173（cookie）、
2174–2176（TLS）、2177–2179（UDP）。验收器 `verify_host_symbols.py` 只提供
asm 路链接口径，不另立符号表。

| 族 | 枚数 | 符号（逐枚） | 普查行 |
| --- | ---: | --- | --- |
| HTTP 客户端 | 12 | `sa_http_client_new`, `sa_http_client_req_new`, `sa_http_client_req_add_header`, `sa_http_client_req_set_body`, `sa_http_client_req_send`, `sa_http_client_resp_status`, `sa_http_client_resp_body_reader`, `sa_http_client_resp_read_chunk`, `sa_http_client_body_reader_free`, `sa_http_client_resp_free`, `sa_http_client_req_free`, `sa_http_client_free` | 2139–2150 |
| HTTP 服务端 | 13 | `sa_http_server_new`, `sa_http_server_start`, `sa_http_server_accept`, `sa_http_server_req_get_path`, `sa_http_server_req_get_header`, `sa_http_server_req_get_body`, `sa_http_server_resp_stream_new`, `sa_http_server_resp_stream_write`, `sa_http_server_resp_stream_flush`, `sa_http_server_resp_stream_end`, `sa_http_server_resp_stream_free`, `sa_http_server_req_free`, `sa_http_server_free` | 2151–2163 |
| cookie | 5 | `sa_cookie_jar_new`, `sa_cookie_jar_store`, `sa_cookie_jar_count`, `sa_cookie_jar_header`, `sa_cookie_jar_free` | 2169–2173 |
| TLS | 3 | `sa_std_tls_client_config_new`, `sa_std_tls_client_config_add_ca_memory`, `sa_std_tls_client_config_free` | 2174–2176 |
| UDP / socket 选项 | 3 | `sa_std_net_udp_bind`, `sa_std_net_socket_setsockopt_int`, `sa_std_net_socket_getsockopt_int` | 2177–2179 |
| **合计** | **36** | | |

**明确排除（别段/别族，不在本段名单）**：`sa_chan_recv`、`sa_chan_select`、
`sa_sync_mutex_*`、`sa_esc_html`（task/sync 族）、`sa_std_process_id`（进程族，
行 2178）、`sa_std_multipart_*`（multipart 族）、`sa_std_compress_*`、
`sa_math_*`、`sa_coop_*`、`sa_std_fs_*`。本段没有为它们补任何符号。

## 2. 实现落点

- 全部 36 枚实现在 `experiments/asm_exp/sa_rtnet.c`（新增），`prep()` 以
  `cc -O2 -fno-stack-protector -ffreestanding` 编成 `out_t5_link/sa_rtnet.o`
  并作为首个成员并入 `libsa_std_asm.a`。`link_model.py::do_link`（以及
  `verify_host_symbols.py`、`verify_sla_imports.py`、`census_host814.py`
  各自固定的链接命令）本来就链接该归档，因此**不改任何链接命令**即可在
  所有 asm 路验收中解析这些符号；被验收的程序仍完全由 `emit_x86` 发射。
- 该对象对 libc 的 undefined 集合必须为**空**：否则 `-lc` 会拖入 `iofputs.o`
  等对象，其 `.cold` 段引用 `_Unwind_Resume`/`__gcc_personality_v0`，而固定
  链接形状不带 `crti.o`/`crtn.o`/`libgcc_eh`，链接会失败。故分配/字符串/
  系统调用全部在 `sa_rtnet.c` 内自包含实现（静态 bump 竞技场、手写
  `memcpy/memset/str*`、内联 `syscall` 包装），`nm -u sa_rtnet.o` 为空。
- 网络收发与选项一律真系统调用：`SYS_socket/SYS_bind/SYS_listen/SYS_accept/
  SYS_connect/SYS_sendto/SYS_recvfrom/SYS_setsockopt/SYS_getsockopt/SYS_close`；
  失败写 stderr（`[sa_rtnet] <符号>: <原因>`）并返回错误码，无静默空壳、
  无伪造成功。

### 逐族语义与依据

| 族 | 语义要点 | 依据 |
| --- | --- | --- |
| HTTP 客户端 | URL 解析（http/https、host、port、path）；方法码 1=GET…9=CONNECT；真 TCP connect + `send` HTTP/1.1 请求（Host/自定义头/Content-Length/Connection: close）+ `recv` 响应；解析状态行与正文（支持 chunked 解码）；body reader 为零拷贝视图；失败返回 `AbiStatus.failed=2` | `src/runtime/sa_http_client/v2_core.zig:139`（`methodFromCode`）、`core.zig:8`（`ok=0, failed=2`）、`sa_std/http/client/http_client.sai` |
| HTTP 服务端 | 真 `socket/bind/listen/accept`；请求读取到 `\r\n\r\n` + Content-Length 齐即止（不与等响应的客户端互锁）；解析请求行/头/体；分块响应经真 `send` 发出，headers 只发一次，`end` 发送 `0\r\n\r\n` 并 close | `src/runtime/sa_http_server/h04.zig:226-407`、extern 声明见 `zig-out/include/sa_std.h` |
| cookie | 真 Set-Cookie 解析（`name=value` + Path/Domain/Max-Age/Secure/HttpOnly），按 domain/path/到期筛选，生成 `Cookie:` 头；状态码对齐 `OK=0/ERR_INVALID=1/ERR_HANDLE=2/ERR_NOT_FOUND=3/STORE_REJECTED=4` | `src/runtime/sa_cookie.zig:67-87,1127-1330` |
| TLS | 配置对象分配与释放；`add_ca_memory` 真校验 PEM（BEGIN/END 标记 + base64 字符集 + 最小长度），坏 PEM 响亮返回 `-22`（`SA_STD_ERR_INVALID_ARGUMENT`），良构 PEM 收纳；OOM 返回 `-12` | `src/runtime/sa_tls_client_config.zig:22-115`、`sa_tls_client.zig:53-55` |
| UDP / socket 选项 | `udp_bind` 真 `SOCK_DGRAM` socket + `bind(127.0.0.1:port)`（port=0 用内核分配）；`setsockopt_int/getsockopt_int` 真 `SYS_setsockopt/SYS_getsockopt`，返回 0 或负 errno | `src/runtime/sa_std/std_net_udp.zig:120`、`sa_std/net/socket/net.sai:131,191-192` |

ABI 适配（与 `RESULT-ASM-SYMBOLS.md` §2 的 fmt packing 同类）：SA 侧把 i32
返回值直接存进 u64 槽再比较，`add_ca_memory` 的 `-22` 必须以符号扩展的 64 位
值落到 `%rax`（C/LLVM 路 `int32→u64` 亦为符号扩展），故 TLS/net 的 i32 状态
入口在宿主层以 `long` 返回；`sa_cookie_jar_free(^jar)` 的 `^` 在调用点就是
句柄值本身（见 `demos/c/964` 生成汇编 `movq -8(%rbp), %rdi`）。

## 3. 端到端行为测试（每族至少一枚，全部 asm 路编译运行）

验收器 `experiments/asm_exp/verify_rtnet_symbols.py`；HTTP 两侧用本机回环，
端口由验收器动态分配后写回语料，不依赖外网。结果逐字节核对：

| 族 / 语料 | 覆盖符号 | 核对点 | 期望 stdout | 实测 | asm 编译 (ms) |
| --- | --- | --- | --- | --- | ---: |
| UDP `programs/sy_rtnet_udp.sa` | 3 枚全测 | bind(127.0.0.1:0) → 非空句柄 → SO_REUSEADDR 设为 1 → 回读为 1 | `UDP_OK\n` | 逐字节一致，rc=0 | 14.797 |
| cookie `programs/sy_rtnet_cookie.sa` | 5 枚全测 | store 结果 0、count=1、header 长度>0 且首两字节 `SI`、free=0 | `COOKIE_OK\n` | 逐字节一致，rc=0 | 12.461 |
| TLS `programs/sy_rtnet_tls.sa` | 3 枚全测 | 坏 PEM 返回 -22（u64 符号扩展）、良构 PEM 收纳返回 0、free=0 | `TLS_OK\n` | 逐字节一致，rc=0 | 59.549 |
| HTTP 客户端 `programs/sy_rtnet_http_client.sa` | 12 枚全测 | 对回环 Python HTTP 服务发 POST；status=200、读回 16 字节且首三字节 `hel`、各释放=0 | `CLIENT_OK\n` | 逐字节一致，rc=0 | 14.291 |
| HTTP 服务端 `programs/sy_rtnet_http_server.sa` | 13 枚全测 | 回环客户端 POST `/stream`（content-type: text/plain，body `ping`）；路径/头/体核对，分块响应正文为 `data: first\n\ndata: second\n\n` | `SRV_OK\n` | 逐字节一致，rc=0 | 82.936 |

`verify_rtnet_symbols.py` 退出码 0，五行 `match=true`。
TLS 行的 stderr 含一条 `[sa_rtnet] sa_std_tls_client_config_add_ca_memory:
invalid certificate PEM` —— 那是坏 PEM 用例期望的**响亮报错**，不是缺陷。

## 4. 未做成真实语义的登记

| 符号 / 路径 | 状态 | 原因 | 处理 |
| --- | --- | --- | --- |
| HTTPS 握手的 `sa_http_client_req_send`（`use_tls!=0` 或 `https://` URL） | **未做成真实 TLS 握手** | 本段名单里没有 TLS 握手符号（只有 config 三枚）；asm 运行时对象必须 freestanding、零 libc undefined，无法链入 OpenSSL/自实现 X.509 握手 | `loud("sa_http_client_req_send", "TLS handshake unavailable in asm runtime")` 并返回 `HTTP_FAIL=2`，**不伪造成功**；HTTP 客户端端到端测试用 `use_tls=0` 的回环 HTTP |
| PEM 内容 | 部分真实 | 校验 PEM 标记 + base64 字符集 + 最小长度，但未做 X.509 DER 解析（zig 路 `addCertsFromMemory` 会 `parseCert`） | 良构 PEM 收纳、坏 PEM 返回 -22；若上层依赖证书内容解析，本实现不覆盖 |
| `demos/c/966_sockopt_loopback/main.sa` | 仍 HOST | 只余 `sa_std_process_id`（进程族，普查行 2178，不属本段四族） | 未补、未伪造；该 demo 的失败名字集合相对基线**减少**了 3 枚（本段三枚已解析） |

## 5. 既有测试/语料失败名字集合核对（asm 验收）

- 全量 2256 项 asm 路扫描（`link_model.py --all`，同一 emit/`as`/`ld`）：
  改动前 **PASS_LINK 1924 / HOST 331 / GAP 0 / GAP_ASM 1 / GAP_LD 0**；
  改动后 **PASS_LINK 1926 / HOST 329 / GAP 0 / GAP_ASM 1 / GAP_LD 0**。
  失败集合**无新增**，且 `demos/c/964_cookie_jar`、`demos/c/965_tls_config`
  由 HOST 转为 PASS_LINK。扫完已还原被脚本重写的 `RESULT_T5_LINK.md`。
- `verify_simd_symbols.py` 四个语料全部 `match=True`（与改动前一致）。
- 网络 demo 逐个复验：964/965 PASS_LINK 且 stdout 为 `COOKIE_OK\n`/`TLS_OK\n`；
  966 仅余 `sa_std_process_id`；301/302/js/rosetta 的 301 均不再是 undefined
  HOST（301 无回环服务时响亮报 `connect failed` 并输出 `error\n`，302 等客户端
  连接，均非新增失败名字）。

## 6. 纪律声明

- 全程只测 asm 路；未跑 LLVM，未做 asm/LLVM 对拍。
- 改动只涉及 `link_model.py::prep` 的归档构建、新增 `sa_rtnet.c`、五个
  `programs/sy_rtnet_*.sa` 与 `verify_rtnet_symbols.py`；未改发射器、未改
  `.sa` 源码语义、未改任何链接命令。
- 工作区残留 `experiments/sa2/` 属他人/主会话，全程未碰、未纳入本段提交；
  `out_t5_link/` 下产物为生成物，不提交。
- 撞墙即停：遇到 libc 静态链 `_Unwind_Resume`/crt 依赖、SA `i32!` 返回指针、
  `@const` 无 NUL 导致头匹配失败三处，均定位根因后定点修复，未换形态自磨。
