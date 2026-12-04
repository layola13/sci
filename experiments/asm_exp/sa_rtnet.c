/* ASM 直出路径的网络族 sa_std 运行时（本段 41f-rtnet）。
 *
 * 只被 asm 路的链接模型使用：prep() 把本文件编成 sa_rtnet.o 并放进
 * libsa_std_asm.a，于是 emit_x86 -> as --64 -> ld -static -> run 的每条
 * 链路上这些符号都会从归档里被解析出来。程序本身仍完全走 asm 发射器。
 *
 * 纪律（与 sa_std 声明 / LLVM 路的既有行为一致）：
 *   - 网络收发一律 SYS_socket/SYS_connect/SYS_bind/SYS_listen/SYS_accept/
 *     SYS_sendto/SYS_recvfrom/SYS_setsockopt/SYS_getsockopt 真系统调用，
 *     无伪造成功；失败写 stderr（响亮报错）并返回 sa_std 约定的错误码。
 *   - HTTP 状态码遵 src/runtime/sa_http_client/core.zig::AbiStatus：0=ok,2=failed；
 *     cookie 遵 sa_cookie.zig::OK/ERR_*；TLS 遵 SA_STD_OK/-22/-12。
 *   - HTTPS 的 TLS 握手不在本段能力范围：use_tls!=0 时 loud fail（见 RESULT）。
 */
#define _GNU_SOURCE
#include <stdint.h>
#include <stddef.h>
#include <stdarg.h>
#include <sys/syscall.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <arpa/inet.h>

#define HTTP_OK 0u
#define HTTP_FAIL 2u
#define CK_OK 0
#define CK_INVALID 1
#define CK_HANDLE 2
#define CK_NOTFOUND 3
#define CK_REJECTED 4u
#define TLS_OK 0
#define TLS_INVALID (-22)
#define TLS_NOMEM (-12)

#define MAGIC_CLIENT 0x5341434c49454e54ULL
#define MAGIC_REQ    0x5341524551303031ULL
#define MAGIC_RESP   0x5341524550323032ULL
#define MAGIC_READER 0x5341524552333033ULL
#define MAGIC_SRV    0x5341535256000001ULL
#define MAGIC_SREQ   0x5341535251000002ULL
#define MAGIC_SRESP  0x5341535250000003ULL
#define MAGIC_JAR    0x53414a4152000001ULL
#define MAGIC_CFG    0x5341434647000001ULL
#define MAGIC_UDP    0x5341554450000001ULL


/* ---- 自包含原语：不引用 libc，避免静态链入 libc.a 时拖入 crt/unwind 依赖 ----
 * 链接形状由 emit_x86 -> as -> ld -static -> -lc 固定，不能为宿主对象单独改；
 * 因此本对象对 libc 的 undefined 集合必须为空。分配用静态 bump 竞技场
 * （与 asm 路 sa_mem_* 同纪律，free 为 no-op，短命测试进程足够）。
 */
static char rt_arena[1 << 22];
static size_t rt_off;

void *malloc(size_t n)
{
    size_t base = (rt_off + 15) & ~(size_t)15;
    if (n == 0) n = 1;
    if (base + n > sizeof rt_arena) return NULL;
    rt_off = base + n;
    return rt_arena + base;
}
void *calloc(size_t a, size_t b)
{
    void *p;
    if (b && a > (size_t)-1 / b) return NULL;
    p = malloc(a * b);
    if (p) { size_t total = a * b, i; unsigned char *q = p; for (i = 0; i < total; ++i) q[i] = 0; }
    return p;
}
void free(void *p) { (void)p; }
void *memcpy(void *d, const void *s, size_t n)
{
    unsigned char *x = d; const unsigned char *y = s; size_t i;
    for (i = 0; i < n; ++i) x[i] = y[i];
    return d;
}
void *memset(void *d, int c, size_t n)
{
    unsigned char *x = d; size_t i;
    for (i = 0; i < n; ++i) x[i] = (unsigned char)c;
    return d;
}
int memcmp(const void *a, const void *b, size_t n)
{
    const unsigned char *x = a, *y = b; size_t i;
    for (i = 0; i < n; ++i) if (x[i] != y[i]) return (int)x[i] - (int)y[i];
    return 0;
}
void *memmove(void *d, const void *s, size_t n)
{
    unsigned char *x = d; const unsigned char *y = s; size_t i;
    if (x > y) { for (i = n; i > 0; --i) x[i - 1] = y[i - 1]; }
    else for (i = 0; i < n; ++i) x[i] = y[i];
    return d;
}
size_t strlen(const char *s) { size_t n = 0; while (s[n]) ++n; return n; }
int strcmp(const char *a, const char *b)
{
    while (*a && *a == *b) { ++a; ++b; }
    return (unsigned char)*a - (unsigned char)*b;
}
char *strchr(const char *s, int c)
{
    while (*s) { if (*s == (char)c) return (char *)s; ++s; }
    return c == 0 ? (char *)s : NULL;
}
char *strstr(const char *h, const char *n)
{
    size_t i;
    if (!*n) return (char *)h;
    for (i = 0; h[i]; ++i) {
        size_t j = 0;
        while (n[j] && h[i + j] == n[j]) ++j;
        if (!n[j]) return (char *)h + i;
    }
    return NULL;
}
int64_t strtoll(const char *s, char **end, int base)
{
    int neg = 0; uint64_t v = 0;
    (void)base;
    if (end) *end = (char *)s;
    while (*s == ' ' || *s == '\t' || *s == '-' || *s == '+') { if (*s == '-') neg = !neg; ++s; }
    while (*s >= '0' && *s <= '9') { v = v * 10 + (uint64_t)(*s - '0'); ++s; }
    if (end) *end = (char *)s;
    return neg ? -(int64_t)v : (int64_t)v;
}
unsigned long strtoul(const char *s, char **end, int base) { return (unsigned long)strtoll(s, end, base); }

long syscall(long nr, ...)
{
    va_list ap;
    long a1, a2, a3, a4, a5, a6, ret;
    register long r10 __asm__("r10");
    register long r8 __asm__("r8");
    register long r9 __asm__("r9");
    va_start(ap, nr);
    a1 = va_arg(ap, long); a2 = va_arg(ap, long); a3 = va_arg(ap, long);
    a4 = va_arg(ap, long); a5 = va_arg(ap, long); a6 = va_arg(ap, long);
    va_end(ap);
    r10 = a4; r8 = a5; r9 = a6;
    __asm__ volatile("syscall" : "=a"(ret) : "a"(nr), "D"(a1), "S"(a2), "d"(a3),
                     "r"(r10), "r"(r8), "r"(r9) : "rcx", "r11", "memory");
    return ret;
}

static void u64dec(uint64_t v, char *out)
{
    char t[24]; int n = 0;
    if (!v) t[n++] = '0';
    while (v) { t[n++] = (char)('0' + v % 10); v /= 10; }
    while (n) *out++ = t[--n];
    *out = 0;
}
static void u64hex(uint64_t v, char *out)
{
    char t[24]; int n = 0;
    if (!v) t[n++] = '0';
    while (v) { unsigned d = (unsigned)(v & 15); t[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10); v >>= 4; }
    while (n) *out++ = t[--n];
    *out = 0;
}
static int parse_ipv4(const char *s, uint32_t *out)
{
    uint32_t v = 0, acc = 0; int part = 0; unsigned digits = 0;
    for (;; ++s) {
        if (*s >= '0' && *s <= '9') {
            if (++digits > 3) return -1;
            v = v * 10 + (uint32_t)(*s - '0');
            if (v > 255) return -1;
        } else if (*s == '.') {
            if (!digits || part == 3) return -1;
            acc = (acc << 8) | v; ++part; v = 0; digits = 0;
        } else if (*s == 0) {
            if (!digits || part != 3) return -1;
            *out = (acc << 8) | v;
            return 0;
        } else return -1;
    }
}

/* ---------------- 基础设施 ---------------- */

static void loud(const char *sym, const char *why)
{
    char msg[256];
    size_t n = 0;
    const char *p;
    for (p = "[sa_rtnet] "; *p && n + 1 < sizeof msg; ++p) msg[n++] = *p;
    for (p = sym; *p && n + 1 < sizeof msg; ++p) msg[n++] = *p;
    for (p = ": "; *p && n + 1 < sizeof msg; ++p) msg[n++] = *p;
    for (p = why; *p && n + 1 < sizeof msg; ++p) msg[n++] = *p;
    if (n + 1 < sizeof msg) msg[n++] = '\n';
    syscall(SYS_write, 2, msg, n, 0, 0);
}

static uint32_t loud_u32(const char *sym, const char *why, uint32_t code)
{
    loud(sym, why);
    return code;
}

static int32_t loud_i32(const char *sym, const char *why, int32_t code)
{
    loud(sym, why);
    return code;
}

static char *dupn(const uint8_t *p, uint64_t n)
{
    char *q;
    if (!p || n > (1u << 20)) return NULL;
    q = (char *)malloc((size_t)n + 1);
    if (!q) return NULL;
    if (n) memcpy(q, p, (size_t)n);
    q[n] = 0;
    return q;
}

static size_t find_bytes(const uint8_t *hay, size_t hn, const char *ndl, size_t nn)
{
    size_t i;
    if (!hay || nn == 0 || nn > hn) return hn;
    for (i = 0; i + nn <= hn; ++i)
        if (memcmp(hay + i, ndl, nn) == 0) return i;
    return hn;
}

static int ci_eq_n(const char *a, size_t an, const char *b, size_t bn)
{
    size_t i;
    if (an != bn) return 0;
    for (i = 0; i < an; ++i) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = (char)(x + 32);
        if (y >= 'A' && y <= 'Z') y = (char)(y + 32);
        if (x != y) return 0;
    }
    return 1;
}
static int ci_eq(const char *a, size_t an, const char *b) { return ci_eq_n(a, an, b, strlen(b)); }

typedef struct { uint8_t *p; size_t len, cap; } Buf;

static int buf_append(Buf *b, const void *src, size_t n)
{
    size_t need;
    uint8_t *np;
    if (!n) return 0;
    if (n > (1u << 20) || b->len > (1u << 20) - n) return -1;
    need = b->len + n;
    if (need > b->cap) {
        size_t cap = need + 256;
        np = (uint8_t *)malloc(cap);
        if (!np) return -1;
        if (b->len) memcpy(np, b->p, b->len);
        b->p = np;
        b->cap = cap;
    }
    memcpy(b->p + b->len, src, n);
    b->len = need;
    return 0;
}

static void buf_free(Buf *b) { free(b->p); b->p = NULL; b->len = b->cap = 0; }

/* 把主机名解析成 IPv4。只认点分十进制与 localhost，不做 DNS（回环验收足够）。 */
static int host_inet(const uint8_t *p, uint64_t n, uint32_t *out)
{
    char tmp[64];
    struct in_addr a;
    if (!p || n == 0 || n >= sizeof tmp) return -1;
    memcpy(tmp, p, (size_t)n);
    tmp[n] = 0;
    if (ci_eq(tmp, (size_t)n, "localhost")) {
        *out = htonl(0x7f000001u);
        return 0;
    }
    if (parse_ipv4(tmp, &a.s_addr) != 0) return -1;
    *out = htonl(a.s_addr);   /* parse_ipv4 得到主机序， sockaddr 需网络序 */
    return 0;
}

static long sock_stream_connect(const uint8_t *host, uint64_t hn, uint16_t port)
{
    uint32_t ip;
    struct sockaddr_in sa;
    struct timeval tv;
    long fd;
    if (host_inet(host, hn, &ip) != 0) return -1;
    fd = syscall(SYS_socket, AF_INET, SOCK_STREAM, 0, 0, 0);
    if (fd < 0) return -1;
    tv.tv_sec = 5; tv.tv_usec = 0;
    syscall(SYS_setsockopt, fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    syscall(SYS_setsockopt, fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    sa.sin_addr.s_addr = ip;
    if (syscall(SYS_connect, fd, &sa, sizeof sa, 0, 0) < 0) {
        syscall(SYS_close, fd, 0, 0, 0, 0);
        return -1;
    }
    return fd;
}

static int send_all(long fd, const uint8_t *p, size_t n)
{
    size_t off = 0;
    while (off < n) {
        long r = syscall(SYS_sendto, fd, p + off, n - off, 0, NULL, 0);
        if (r <= 0) return -1;
        off += (size_t)r;
    }
    return 0;
}

static int recv_all(long fd, Buf *b)
{
    uint8_t chunk[4096];
    for (;;) {
        long r = syscall(SYS_recvfrom, fd, chunk, sizeof chunk, 0, NULL, NULL);
        if (r < 0) return b->len ? 0 : -1;
        if (r == 0) return 0;
        if (buf_append(b, chunk, (size_t)r) != 0) return -1;
        if (b->len > (1u << 19)) return 0;
    }
}

/* ---------------- HTTP 客户端 ---------------- */

typedef struct { char *key, *val; } Header;

typedef struct {
    uint64_t magic;
    uint8_t use_tls;
    char *host, *path;
    uint16_t port;
    const char *method;
    Header hdr[16];
    int nhdr;
    Buf body;
} Req;

typedef struct {
    uint64_t magic;
    uint16_t status;
    Buf body;
    size_t off;
} Resp;

typedef struct { uint64_t magic; int fd; } Srv;

typedef struct {
    uint64_t magic;
    int fd;
    char *target, *path, *body;
    size_t body_len;
    Header hdr[16];
    int nhdr;
} SReq;

typedef struct {
    uint64_t magic;
    SReq *req;
    uint16_t status;
    Buf chunks;
    int ended;
    int sent_header;
} SResp;

static int url_parts(const uint8_t *url, uint64_t un, char **host, uint16_t *port, char **path)
{
    const uint8_t *s = url, *e = url + un;
    const uint8_t *hs, *he, *ps;
    uint16_t p = 80;
    if (!url || un == 0) return -1;
    if (un >= 8 && memcmp(url, "https://", 8) == 0) { s = url + 8; p = 443; }
    else if (un >= 7 && memcmp(url, "http://", 7) == 0) s = url + 7;
    else return -1;
    hs = s;
    while (s < e && *s != '/' && *s != ':') ++s;
    he = s;
    if (he == hs) return -1;
    if (s < e && *s == ':') {
        uint32_t v = 0;
        ++s;
        while (s < e && *s >= '0' && *s <= '9') { v = v * 10 + (uint32_t)(*s - '0'); ++s; }
        if (v == 0 || v > 65535) return -1;
        p = (uint16_t)v;
    }
    ps = s;
    while (s < e && *s != '?') ++s;
    *host = dupn(hs, (uint64_t)(he - hs));
    *path = dupn(ps, (uint64_t)(s - ps));
    if (*path && (*path)[0] == 0) { free(*path); *path = dupn((const uint8_t *)"/", 1); }
    *port = p;
    return (*host && *path) ? 0 : -1;
}

static const char *method_name(uint8_t m)
{
    switch (m) {
    case 1: return "GET";
    case 2: return "POST";
    case 3: return "PUT";
    case 4: return "DELETE";
    case 5: return "HEAD";
    case 6: return "PATCH";
    case 7: return "OPTIONS";
    case 8: return "TRACE";
    case 9: return "CONNECT";
    default: return NULL;
    }
}

static int dechunk(const Buf *src, Buf *out)
{
    size_t i = 0;
    while (i < src->len) {
        size_t j = i, k, sz = 0;
        int any = 0;
        while (j + 1 < src->len && !(src->p[j] == '\r' && src->p[j + 1] == '\n')) ++j;
        if (j + 1 >= src->len) break;
        k = i;
        while (k < j && src->p[k] != ';') {
            unsigned c = src->p[k];
            unsigned v;
            if (c >= '0' && c <= '9') v = c - '0';
            else if (c >= 'a' && c <= 'f') v = c - 'a' + 10;
            else if (c >= 'A' && c <= 'F') v = c - 'A' + 10;
            else break;
            sz = sz * 16 + v; any = 1; ++k;
        }
        if (!any || sz == 0) break;
        i = j + 2;
        if (i + sz > src->len) break;
        if (buf_append(out, src->p + i, sz) != 0) return -1;
        i += sz;
        if (i + 1 < src->len && src->p[i] == '\r' && src->p[i + 1] == '\n') i += 2;
        else if (i < src->len && src->p[i] == '\n') ++i;
    }
    return 0;
}

uint32_t sa_http_client_new(uint8_t use_tls, void **out_client)
{
    Req dummy;
    Req *c;
    (void)dummy;
    if (!out_client) return loud_u32("sa_http_client_new", "null out_client", HTTP_FAIL);
    c = (Req *)calloc(1, sizeof(Req));
    if (!c) return loud_u32("sa_http_client_new", "oom", HTTP_FAIL);
    c->magic = MAGIC_CLIENT;
    c->use_tls = use_tls;
    *out_client = c;
    return HTTP_OK;
}

uint32_t sa_http_client_req_new(void *client, uint8_t method, const uint8_t *url,
                                uint64_t url_len, void **out_req)
{
    Req *c = (Req *)client;
    Req *r;
    if (!c || c->magic != MAGIC_CLIENT || !out_req || !url)
        return loud_u32("sa_http_client_req_new", "invalid arg", HTTP_FAIL);
    r = (Req *)calloc(1, sizeof(Req));
    if (!r) return loud_u32("sa_http_client_req_new", "oom", HTTP_FAIL);
    if (url_parts(url, url_len, &r->host, &r->port, &r->path) != 0 ||
        !(r->method = method_name(method))) {
        free(r->host); free(r->path); free(r);
        return loud_u32("sa_http_client_req_new", "bad url/method", HTTP_FAIL);
    }
    r->magic = MAGIC_REQ;
    r->use_tls = c->use_tls;
    *out_req = r;
    return HTTP_OK;
}

uint32_t sa_http_client_req_add_header(void *req, const uint8_t *key, uint64_t klen,
                                       const uint8_t *val, uint64_t vlen)
{
    Req *r = (Req *)req;
    if (!r || r->magic != MAGIC_REQ || !key || !val)
        return loud_u32("sa_http_client_req_add_header", "invalid arg", HTTP_FAIL);
    if (r->nhdr >= 16) return loud_u32("sa_http_client_req_add_header", "too many headers", HTTP_FAIL);
    r->hdr[r->nhdr].key = dupn(key, klen);
    r->hdr[r->nhdr].val = dupn(val, vlen);
    if (!r->hdr[r->nhdr].key || !r->hdr[r->nhdr].val)
        return loud_u32("sa_http_client_req_add_header", "oom", HTTP_FAIL);
    ++r->nhdr;
    return HTTP_OK;
}

uint32_t sa_http_client_req_set_body(void *req, const uint8_t *body, uint64_t len)
{
    Req *r = (Req *)req;
    if (!r || r->magic != MAGIC_REQ || (!body && len))
        return loud_u32("sa_http_client_req_set_body", "invalid arg", HTTP_FAIL);
    buf_free(&r->body);
    if (len && buf_append(&r->body, body, (size_t)len) != 0)
        return loud_u32("sa_http_client_req_set_body", "oom", HTTP_FAIL);
    return HTTP_OK;
}

uint32_t sa_http_client_req_send(void *req, void **out_resp)
{
    Req *r = (Req *)req;
    Buf wire = {0}, raw = {0}, body = {0};
    char num[64];
    long fd;
    size_t he, i;
    uint16_t status = 0;
    Resp *resp;
    if (!r || r->magic != MAGIC_REQ || !out_resp)
        return loud_u32("sa_http_client_req_send", "invalid arg", HTTP_FAIL);
    if (r->use_tls || (r->path && strstr(r->path, "https:")))
        return loud_u32("sa_http_client_req_send", "TLS handshake unavailable in asm runtime", HTTP_FAIL);
    fd = sock_stream_connect((const uint8_t *)r->host, (uint64_t)strlen(r->host), r->port);
    if (fd < 0) return loud_u32("sa_http_client_req_send", "connect failed", HTTP_FAIL);

    if (buf_append(&wire, r->method, strlen(r->method)) || buf_append(&wire, " ", 1) ||
        buf_append(&wire, r->path, strlen(r->path)) || buf_append(&wire, " HTTP/1.1\r\nHost: ", 17) ||
        buf_append(&wire, r->host, strlen(r->host))) {
        loud("sa_http_client_req_send", "oom building request");
        goto fail;
    }
    if (r->port != 80) {
        num[0] = ':';
        u64dec(r->port, num + 1);
        if (buf_append(&wire, num, strlen(num))) goto fail;
    }
    if (buf_append(&wire, "\r\n", 2)) goto fail;
    for (i = 0; i < (size_t)r->nhdr; ++i) {
        if (buf_append(&wire, r->hdr[i].key, strlen(r->hdr[i].key)) ||
            buf_append(&wire, ": ", 2) ||
            buf_append(&wire, r->hdr[i].val, strlen(r->hdr[i].val)) ||
            buf_append(&wire, "\r\n", 2)) goto fail;
    }
    if (r->body.len) {
        memcpy(num, "Content-Length: ", 16);
        u64dec(r->body.len, num + 16);
        {
            size_t nl = strlen(num + 16);
            num[16 + nl] = '\r'; num[17 + nl] = '\n'; num[18 + nl] = 0;
            if (buf_append(&wire, num, 18 + nl)) goto fail;
        }
    }
    if (buf_append(&wire, "Connection: close\r\n\r\n", 21)) goto fail;
    if (r->body.len && buf_append(&wire, r->body.p, r->body.len)) goto fail;

    if (send_all(fd, wire.p, wire.len) != 0) {
        loud("sa_http_client_req_send", "send failed");
        goto fail;
    }
    if (recv_all(fd, &raw) != 0 || raw.len == 0) {
        loud("sa_http_client_req_send", "recv failed");
        goto fail;
    }
    syscall(SYS_close, fd, 0, 0, 0, 0);
    buf_free(&wire);

    he = find_bytes(raw.p, raw.len, "\r\n\r\n", 4);
    if (he == raw.len) {
        loud("sa_http_client_req_send", "malformed response");
        buf_free(&raw);
        return HTTP_FAIL;
    }
    for (i = 0; i + 12 <= he; ++i) {
        if (memcmp(raw.p + i, "HTTP/1.", 7) == 0 &&
            (raw.p[i + 7] == '0' || raw.p[i + 7] == '1') && raw.p[i + 8] == ' ' &&
            raw.p[i + 9] >= '0' && raw.p[i + 9] <= '9') {
            status = (uint16_t)(raw.p[i + 9] - '0');
            if (raw.p[i + 10] >= '0' && raw.p[i + 10] <= '9')
                status = (uint16_t)((status * 10) + (uint16_t)(raw.p[i + 10] - '0'));
            if (raw.p[i + 11] >= '0' && raw.p[i + 11] <= '9')
                status = (uint16_t)((status * 10) + (uint16_t)(raw.p[i + 11] - '0'));
            break;
        }
    }
    if (he + 4 < raw.len) {
        const uint8_t *bp = raw.p + he + 4;
        size_t bl = raw.len - he - 4;
        if (find_bytes(raw.p, he, "transfer-encoding: chunked", 26) < he ||
            find_bytes(raw.p, he, "Transfer-Encoding: chunked", 26) < he) {
            Buf src = { (uint8_t *)bp, bl, bl };
            if (dechunk(&src, &body) != 0) { loud("sa_http_client_req_send", "dechunk failed"); buf_free(&raw); return HTTP_FAIL; }
        } else if (buf_append(&body, bp, bl) != 0) {
            loud("sa_http_client_req_send", "oom body"); buf_free(&raw); return HTTP_FAIL;
        }
    }
    buf_free(&raw);
    resp = (Resp *)calloc(1, sizeof(Resp));
    if (!resp) { buf_free(&body); return loud_u32("sa_http_client_req_send", "oom resp", HTTP_FAIL); }
    resp->magic = MAGIC_RESP;
    resp->status = status;
    resp->body = body;
    *out_resp = resp;
    return HTTP_OK;

fail:
    syscall(SYS_close, fd, 0, 0, 0, 0);
    buf_free(&wire); buf_free(&raw);
    return HTTP_FAIL;
}

uint16_t sa_http_client_resp_status(void *resp)
{
    Resp *r = (Resp *)resp;
    if (!r || r->magic != MAGIC_RESP) { loud("sa_http_client_resp_status", "invalid resp"); return 0; }
    return r->status;
}

uint32_t sa_http_client_resp_body_reader(void *resp, void **out_reader)
{
    Resp *r = (Resp *)resp;
    Resp *rd;
    if (!r || r->magic != MAGIC_RESP || !out_reader)
        return loud_u32("sa_http_client_resp_body_reader", "invalid arg", HTTP_FAIL);
    rd = (Resp *)calloc(1, sizeof(Resp));
    if (!rd) return loud_u32("sa_http_client_resp_body_reader", "oom", HTTP_FAIL);
    rd->magic = MAGIC_READER;
    rd->body = r->body;   /* 零拷贝读视图；owner 仍是 resp */
    rd->off = 0;
    *out_reader = rd;
    return HTTP_OK;
}

uint32_t sa_http_client_resp_read_chunk(void *reader, uint8_t *buf, uint64_t cap, uint64_t *out_len)
{
    Resp *rd = (Resp *)reader;
    size_t n;
    if (!rd || rd->magic != MAGIC_READER || !buf || !out_len)
        return loud_u32("sa_http_client_resp_read_chunk", "invalid arg", HTTP_FAIL);
    *out_len = 0;
    if (rd->off >= rd->body.len) return HTTP_OK;
    n = rd->body.len - (size_t)rd->off;
    if (n > (size_t)cap) n = (size_t)cap;
    memcpy(buf, rd->body.p + rd->off, n);
    rd->off += n;
    *out_len = n;
    return HTTP_OK;
}

uint32_t sa_http_client_body_reader_free(void *reader)
{
    Resp *rd = (Resp *)reader;
    if (!rd || rd->magic != MAGIC_READER) return loud_u32("sa_http_client_body_reader_free", "invalid reader", HTTP_FAIL);
    rd->magic = 0; rd->body.p = NULL; rd->body.len = rd->body.cap = 0; /* 视图不拥有 body */
    free(rd);
    return HTTP_OK;
}

uint32_t sa_http_client_resp_free(void *resp)
{
    Resp *r = (Resp *)resp;
    if (!r || r->magic != MAGIC_RESP) return loud_u32("sa_http_client_resp_free", "invalid resp", HTTP_FAIL);
    buf_free(&r->body);
    r->magic = 0;
    free(r);
    return HTTP_OK;
}

uint32_t sa_http_client_req_free(void *req)
{
    Req *r = (Req *)req;
    int i;
    if (!r || r->magic != MAGIC_REQ) return loud_u32("sa_http_client_req_free", "invalid req", HTTP_FAIL);
    for (i = 0; i < r->nhdr; ++i) { free(r->hdr[i].key); free(r->hdr[i].val); }
    free(r->host); free(r->path); buf_free(&r->body);
    r->magic = 0;
    free(r);
    return HTTP_OK;
}

uint32_t sa_http_client_free(void *client)
{
    Req *c = (Req *)client;
    if (!c || c->magic != MAGIC_CLIENT) return loud_u32("sa_http_client_free", "invalid client", HTTP_FAIL);
    c->magic = 0;
    free(c);
    return HTTP_OK;
}

/* ---------------- HTTP 服务端 ---------------- */


static size_t find_ci(const uint8_t *hay, size_t hn, const char *ndl)
{
    size_t i, nn = strlen(ndl);
    if (!hay || nn > hn) return hn;
    for (i = 0; i + nn <= hn; ++i) {
        size_t j;
        for (j = 0; j < nn; ++j) {
            char x = (char)hay[i + j], y = ndl[j];
            if (x >= 'A' && x <= 'Z') x = (char)(x + 32);
            if (y >= 'A' && y <= 'Z') y = (char)(y + 32);
            if (x != y) break;
        }
        if (j == nn) return i;
    }
    return hn;
}

/* 读到请求头结束且 Content-Length 字节取齐即返回，不等对端关闭：
 * 否则「客户端发完请求后等响应」会与服务端等 EOF 互锁。 */
static int recv_request(long fd, Buf *b)
{
    uint8_t chunk[4096];
    for (;;) {
        size_t he = find_bytes(b->p, b->len, "\r\n\r\n", 4);
        if (he < b->len) {
            size_t want = 0, at = find_ci(b->p, he, "content-length:");
            if (at < he) {
                const uint8_t *q = b->p + at + strlen("content-length:");
                while (q < b->p + he && *q == ' ') ++q;
                while (q < b->p + he && *q >= '0' && *q <= '9') {
                    want = want * 10 + (size_t)(*q - '0'); ++q;
                }
            }
            if (b->len >= he + 4 + want) return 0;
        }
        {
            long r = syscall(SYS_recvfrom, fd, chunk, sizeof chunk, 0, 0, 0);
            if (r <= 0) return b->len ? 0 : -1;
            if (buf_append(b, chunk, (size_t)r) != 0) return -1;
        }
        if (b->len > (1u << 19)) return 0;
    }
}

uint32_t sa_http_server_new(void **out_server)
{
    Srv *s;
    if (!out_server) return loud_u32("sa_http_server_new", "null out", HTTP_FAIL);
    s = (Srv *)calloc(1, sizeof(Srv));
    if (!s) return loud_u32("sa_http_server_new", "oom", HTTP_FAIL);
    s->magic = MAGIC_SRV;
    s->fd = -1;
    *out_server = s;
    return HTTP_OK;
}

uint32_t sa_http_server_start(void *server, const uint8_t *host, uint64_t hn, uint16_t port)
{
    Srv *s = (Srv *)server;
    uint32_t ip;
    struct sockaddr_in sa;
    long fd;
    int one = 1;
    if (!s || s->magic != MAGIC_SRV) return loud_u32("sa_http_server_start", "invalid server", HTTP_FAIL);
    if (host_inet(host, hn, &ip) != 0) return loud_u32("sa_http_server_start", "bad host", HTTP_FAIL);
    fd = syscall(SYS_socket, AF_INET, SOCK_STREAM, 0, 0, 0);
    if (fd < 0) return loud_u32("sa_http_server_start", "socket failed", HTTP_FAIL);
    syscall(SYS_setsockopt, fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    sa.sin_addr.s_addr = ip;
    if (syscall(SYS_bind, fd, &sa, sizeof sa, 0, 0) < 0 || syscall(SYS_listen, fd, 8, 0, 0, 0) < 0) {
        syscall(SYS_close, fd, 0, 0, 0, 0);
        return loud_u32("sa_http_server_start", "bind/listen failed", HTTP_FAIL);
    }
    s->fd = (int)fd;
    return HTTP_OK;
}

static char *trim_dup(const uint8_t *p, size_t n)
{
    while (n && (*p == ' ' || *p == '\t')) { ++p; --n; }
    while (n && (p[n - 1] == ' ' || p[n - 1] == '\t')) --n;
    return dupn(p, (uint64_t)n);
}

uint32_t sa_http_server_accept(void *server, void **out_req)
{
    Srv *s = (Srv *)server;
    SReq *q;
    Buf raw = {0};
    struct timeval tv;
    long fd, he;
    size_t hs;
    if (!s || s->magic != MAGIC_SRV || !out_req)
        return loud_u32("sa_http_server_accept", "invalid arg", HTTP_FAIL);
    fd = syscall(SYS_accept, s->fd, NULL, NULL, 0, 0);
    if (fd < 0) return loud_u32("sa_http_server_accept", "accept failed", HTTP_FAIL);
    tv.tv_sec = 5; tv.tv_usec = 0;
    syscall(SYS_setsockopt, fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    if (recv_request(fd, &raw) != 0 || raw.len == 0) {
        syscall(SYS_close, fd, 0, 0, 0, 0); buf_free(&raw);
        return loud_u32("sa_http_server_accept", "recv failed", HTTP_FAIL);
    }
    he = (long)find_bytes(raw.p, raw.len, "\r\n\r\n", 4);
    if (he == (long)raw.len) {
        syscall(SYS_close, fd, 0, 0, 0, 0); buf_free(&raw);
        return loud_u32("sa_http_server_accept", "malformed request", HTTP_FAIL);
    }
    q = (SReq *)calloc(1, sizeof(SReq));
    if (!q) { syscall(SYS_close, fd, 0, 0, 0, 0); buf_free(&raw); return loud_u32("sa_http_server_accept", "oom", HTTP_FAIL); }
    q->magic = MAGIC_SREQ;
    q->fd = (int)fd;

    /* 请求行：METHOD target HTTP/1.1 */
    hs = 0;
    while (hs < (size_t)he && raw.p[hs] != ' ') ++hs;
    ++hs;
    {
        size_t te = hs;
        while (te < (size_t)he && raw.p[te] != ' ') ++te;
        q->target = trim_dup(raw.p + hs, te - hs);
    }
    q->path = q->target;
    {
        char *question = q->path ? strchr(q->path, '?') : NULL;
        if (question) *question = 0;
    }
    /* 头部 */
    {
        size_t line = 0;
        while (line + 2 < (size_t)he) {
            size_t le = line;
            while (le < (size_t)he && !(raw.p[le] == '\r' && raw.p[le + 1] == '\n')) ++le;
            if (le + 1 >= (size_t)he) break;
            if (le > line && q->nhdr < 16) {
                size_t colon = line;
                while (colon < le && raw.p[colon] != ':') ++colon;
                if (colon < le) {
                    q->hdr[q->nhdr].key = trim_dup(raw.p + line, colon - line);
                    q->hdr[q->nhdr].val = trim_dup(raw.p + colon + 1, le - colon - 1);
                    if (q->hdr[q->nhdr].key && q->hdr[q->nhdr].val) ++q->nhdr;
                }
            }
            line = le + 2;
        }
    }
    /* 请求体：Content-Length（接收超时内取齐） */
    {
        size_t want = 0, i2;
        for (i2 = 0; i2 < (size_t)q->nhdr; ++i2)
            if (ci_eq(q->hdr[i2].key, strlen(q->hdr[i2].key), "content-length"))
                want = (size_t)strtoul(q->hdr[i2].val, NULL, 10);
        if (want) {
            size_t have = raw.len - ((size_t)he + 4);
            while (have < want) {
                uint8_t chunk[4096];
                long r = syscall(SYS_recvfrom, fd, chunk, sizeof chunk, 0, NULL, NULL);
                if (r <= 0) break;
                if (buf_append(&raw, chunk, (size_t)r) != 0) break;
                have += (size_t)r;
            }
        }
        q->body_len = raw.len - ((size_t)he + 4);
        if (q->body_len) q->body = dupn(raw.p + (size_t)he + 4, (uint64_t)q->body_len);
    }
    buf_free(&raw);
    *out_req = q;
    return HTTP_OK;
}

uint32_t sa_http_server_req_get_path(void *req, const uint8_t **out_path, uint64_t *out_len)
{
    SReq *q = (SReq *)req;
    if (!q || q->magic != MAGIC_SREQ || !out_path || !out_len)
        return loud_u32("sa_http_server_req_get_path", "invalid arg", HTTP_FAIL);
    *out_path = (const uint8_t *)(q->path ? q->path : "");
    *out_len = q->path ? (uint64_t)strlen(q->path) : 0;
    return HTTP_OK;
}

uint32_t sa_http_server_req_get_header(void *req, const uint8_t *key, uint64_t klen,
                                       const uint8_t **out_val, uint64_t *out_len)
{
    SReq *q = (SReq *)req;
    int i;
    if (!q || q->magic != MAGIC_SREQ || !key || !out_val || !out_len)
        return loud_u32("sa_http_server_req_get_header", "invalid arg", HTTP_FAIL);
    *out_val = NULL; *out_len = 0;
    for (i = 0; i < q->nhdr; ++i)
        if (ci_eq_n(q->hdr[i].key, strlen(q->hdr[i].key), (const char *)key, klen)) {
            *out_val = (const uint8_t *)q->hdr[i].val;
            *out_len = (uint64_t)strlen(q->hdr[i].val);
            return HTTP_OK;
        }
    return HTTP_FAIL;
}

uint32_t sa_http_server_req_get_body(void *req, const uint8_t **out_body, uint64_t *out_len)
{
    SReq *q = (SReq *)req;
    if (!q || q->magic != MAGIC_SREQ || !out_body || !out_len)
        return loud_u32("sa_http_server_req_get_body", "invalid arg", HTTP_FAIL);
    *out_body = (const uint8_t *)(q->body ? q->body : "");
    *out_len = q->body_len;
    return HTTP_OK;
}

uint32_t sa_http_server_resp_stream_new(void *req, uint16_t status, void **out_resp)
{
    SReq *q = (SReq *)req;
    SResp *r;
    if (!q || q->magic != MAGIC_SREQ || !out_resp)
        return loud_u32("sa_http_server_resp_stream_new", "invalid arg", HTTP_FAIL);
    r = (SResp *)calloc(1, sizeof(SResp));
    if (!r) return loud_u32("sa_http_server_resp_stream_new", "oom", HTTP_FAIL);
    r->magic = MAGIC_SRESP;
    r->req = q;
    r->status = status;
    *out_resp = r;
    return HTTP_OK;
}

uint32_t sa_http_server_resp_stream_write(void *resp, const uint8_t *body, uint64_t len)
{
    SResp *r = (SResp *)resp;
    char hdr[64];
    if (!r || r->magic != MAGIC_SRESP || r->ended || (!body && len))
        return loud_u32("sa_http_server_resp_stream_write", "invalid arg", HTTP_FAIL);
    u64hex((uint64_t)len, hdr);
    {
        size_t hl = strlen(hdr);
        hdr[hl] = '\r'; hdr[hl + 1] = '\n'; hdr[hl + 2] = 0;
    }
    if (buf_append(&r->chunks, hdr, strlen(hdr)) ||
        buf_append(&r->chunks, body, (size_t)len) ||
        buf_append(&r->chunks, "\r\n", 2))
        return loud_u32("sa_http_server_resp_stream_write", "oom", HTTP_FAIL);
    return HTTP_OK;
}

static int sresp_flush(SResp *r)
{
    Buf wire = {0};
    int rc = 0;
    if (!r->sent_header) {
        char head[128];
        static const char tail[] = " OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n";
        size_t hl;
        memcpy(head, "HTTP/1.1 ", 9);
        u64dec(r->status, head + 9);
        hl = strlen(head + 9);
        memcpy(head + 9 + hl, tail, sizeof tail - 1);
        head[9 + hl + sizeof tail - 1] = 0;
        if (buf_append(&wire, head, strlen(head))) rc = -1;
    }
    if (!rc && r->chunks.len && buf_append(&wire, r->chunks.p, r->chunks.len)) rc = -1;
    if (!rc && send_all(r->req->fd, wire.p, wire.len) != 0) rc = -1;
    if (!rc) { r->chunks.len = 0; r->sent_header = 1; }
    buf_free(&wire);
    return rc;
}

uint32_t sa_http_server_resp_stream_flush(void *resp)
{
    SResp *r = (SResp *)resp;
    if (!r || r->magic != MAGIC_SRESP || r->ended)
        return loud_u32("sa_http_server_resp_stream_flush", "invalid arg", HTTP_FAIL);
    if (sresp_flush(r) != 0) return loud_u32("sa_http_server_resp_stream_flush", "send failed", HTTP_FAIL);
    return HTTP_OK;
}

uint32_t sa_http_server_resp_stream_end(void *resp)
{
    SResp *r = (SResp *)resp;
    if (!r || r->magic != MAGIC_SRESP || r->ended)
        return loud_u32("sa_http_server_resp_stream_end", "invalid arg", HTTP_FAIL);
    if (sresp_flush(r) != 0 || send_all(r->req->fd, (const uint8_t *)"0\r\n\r\n", 5) != 0)
        return loud_u32("sa_http_server_resp_stream_end", "send failed", HTTP_FAIL);
    syscall(SYS_close, r->req->fd, 0, 0, 0, 0);
    r->req->fd = -1;
    r->ended = 1;
    return HTTP_OK;
}

uint32_t sa_http_server_resp_stream_free(void *resp)
{
    SResp *r = (SResp *)resp;
    if (!r || r->magic != MAGIC_SRESP) return loud_u32("sa_http_server_resp_stream_free", "invalid resp", HTTP_FAIL);
    buf_free(&r->chunks);
    r->magic = 0;
    free(r);
    return HTTP_OK;
}

uint32_t sa_http_server_req_free(void *req)
{
    SReq *q = (SReq *)req;
    int i;
    if (!q || q->magic != MAGIC_SREQ) return loud_u32("sa_http_server_req_free", "invalid req", HTTP_FAIL);
    if (q->fd >= 0) syscall(SYS_close, q->fd, 0, 0, 0, 0);
    for (i = 0; i < q->nhdr; ++i) { free(q->hdr[i].key); free(q->hdr[i].val); }
    free(q->target); free(q->body);
    q->magic = 0;
    free(q);
    return HTTP_OK;
}

uint32_t sa_http_server_free(void *server)
{
    Srv *s = (Srv *)server;
    if (!s || s->magic != MAGIC_SRV) return loud_u32("sa_http_server_free", "invalid server", HTTP_FAIL);
    if (s->fd >= 0) syscall(SYS_close, s->fd, 0, 0, 0, 0);
    s->magic = 0;
    free(s);
    return HTTP_OK;
}

/* ---------------- cookie jar ---------------- */

typedef struct {
    char *name, *value, *domain, *path;
    int64_t expires;
    int secure, http_only, host_only;
    uint64_t seq;
} Cookie;

typedef struct {
    uint64_t magic;
    Cookie *e;
    size_t n, cap;
    uint64_t seq;
    char *header;
} Jar;

static void url_split(const uint8_t *u, uint64_t un, char **host, char **path)
{
    const uint8_t *s = u, *e = u + un, *hs, *he, *ps;
    if (un >= 8 && memcmp(u, "https://", 8) == 0) s = u + 8;
    else if (un >= 7 && memcmp(u, "http://", 7) == 0) s = u + 7;
    hs = s;
    while (s < e && *s != '/' && *s != ':') ++s;
    he = s;
    if (s < e && *s == ':') while (s < e && *s != '/') ++s;
    ps = s;
    if (ps >= e) ps = (const uint8_t *)"/";
    *host = dupn(hs, (uint64_t)(he - hs));
    *path = dupn(ps, (uint64_t)(e - ps));
    if (*path && (*path)[0] == 0) { free(*path); *path = dupn((const uint8_t *)"/", 1); }
}

static int host_match(const Cookie *c, const char *host)
{
    size_t ch, hh;
    if (!c->domain || !host) return 0;
    ch = strlen(c->domain); hh = strlen(host);
    if (c->host_only) return ch == hh && ci_eq(c->domain, ch, host);
    if (ch == hh) return ci_eq(c->domain, ch, host);
    if (ch > hh + 1 || ch <= 1) return 0;
    if (c->domain[0] == '.') return ci_eq(c->domain + 1, ch - 1, host + (hh - (ch - 1)));
    return 0;
}

static int path_match(const Cookie *c, const char *path)
{
    size_t cp, pp;
    if (!c->path || !path) return 0;
    cp = strlen(c->path); pp = strlen(path);
    if (cp == 0 || c->path[0] != '/' || pp == 0 || path[0] != '/') return 0;
    if (cp == 1) return 1;
    if (pp < cp || memcmp(c->path, path, cp) != 0) return 0;
    return pp == cp || path[cp] == '/' || c->path[cp - 1] == '/';
}

static Cookie *jar_find(Jar *j, const char *name, const char *domain, const char *path)
{
    size_t i;
    for (i = 0; i < j->n; ++i) {
        Cookie *c = &j->e[i];
        if (c->name && name && strcmp(c->name, name) == 0 &&
            c->domain && domain && strcmp(c->domain, domain) == 0 &&
            c->path && path && strcmp(c->path, path) == 0) return c;
    }
    return NULL;
}

static void cookie_free_fields(Cookie *c)
{
    free(c->name); free(c->value); free(c->domain); free(c->path);
    memset(c, 0, sizeof *c);
}

uint64_t sa_cookie_jar_new(void)
{
    Jar *j = (Jar *)calloc(1, sizeof(Jar));
    if (!j) { loud("sa_cookie_jar_new", "oom"); return 0; }
    j->magic = MAGIC_JAR;
    j->seq = 1;
    return (uint64_t)(uintptr_t)j;
}

int32_t sa_cookie_jar_store(uint64_t jar, const uint8_t *url, uint64_t url_len,
                            const uint8_t *sc, uint64_t sc_len, int64_t now, uint32_t *out_result)
{
    Jar *j = (Jar *)(uintptr_t)jar;
    char *host = NULL, *path = NULL, *pair = NULL, *name = NULL, *value = NULL;
    char *domain = NULL, *cpath = NULL;
    int64_t expires = 0, max_age = 0;
    int host_only = 1, secure = 0, http_only = 0;
    Cookie *slot;
    size_t i, first;
    if (!out_result) return loud_i32("sa_cookie_jar_store", "null out_result", CK_INVALID);
    *out_result = CK_REJECTED;
    if (!j || j->magic != MAGIC_JAR) return loud_i32("sa_cookie_jar_store", "invalid jar", CK_HANDLE);
    if (!url || !sc || url_len == 0 || sc_len == 0)
        return loud_i32("sa_cookie_jar_store", "invalid arg", CK_INVALID);
    url_split(url, url_len, &host, &path);
    if (!host || !path) { free(host); free(path); return loud_i32("sa_cookie_jar_store", "bad url", CK_INVALID); }

    first = 0;
    while (first < (size_t)sc_len && sc[first] != ';') ++first;
    pair = trim_dup(sc, first);
    if (!pair) { free(host); free(path); return loud_i32("sa_cookie_jar_store", "oom", CK_INVALID); }
    {
        char *eq = strchr(pair, '=');
        if (!eq || eq == pair) { free(pair); free(host); free(path); return CK_OK; }
        *eq = 0;
        name = trim_dup((const uint8_t *)pair, (size_t)(eq - pair));
        value = trim_dup((const uint8_t *)(eq + 1), (size_t)strlen(eq + 1));
    }
    if (!name || !value || !*name) {
        free(pair); free(host); free(path); free(name); free(value);
        return loud_i32("sa_cookie_jar_store", "bad name=value", CK_INVALID);
    }
    free(pair);
    domain = dupn((const uint8_t *)host, (uint64_t)strlen(host));
    cpath = dupn((const uint8_t *)"/", 1);
    for (i = first + 1; i < (size_t)sc_len;) {
        size_t a = i, z = i;
        while (z < (size_t)sc_len && sc[z] != ';') ++z;
        {
            char *attr = trim_dup(sc + a, z - a);
            char *eq;
            if (attr && (eq = strchr(attr, '='))) {
                *eq = 0;
                {
                    char *k = trim_dup((const uint8_t *)attr, (size_t)(eq - attr));
                    char *v = trim_dup((const uint8_t *)(eq + 1), (size_t)strlen(eq + 1));
                    if (k && v) {
                        if (ci_eq(k, strlen(k), "path")) { free(cpath); cpath = v; v = NULL; }
                        else if (ci_eq(k, strlen(k), "domain")) {
                            free(domain);
                            domain = dupn((const uint8_t *)v, (uint64_t)strlen(v));
                            if (domain && domain[0] == '.') memmove(domain, domain + 1, strlen(domain));
                            host_only = 0;
                        } else if (ci_eq(k, strlen(k), "max-age")) max_age = (int64_t)strtoll(v, NULL, 10);
                    }
                    free(k); free(v);
                }
            } else if (attr) {
                if (ci_eq(attr, strlen(attr), "secure")) secure = 1;
                else if (ci_eq(attr, strlen(attr), "httponly")) http_only = 1;
            }
            free(attr);
        }
        i = z + 1;
    }
    if (max_age != 0) expires = max_age > 0 ? now + max_age : now - 1;
    if (expires && expires <= now) {
        free(name); free(value); free(domain); free(cpath); free(host); free(path);
        *out_result = CK_REJECTED;
        return CK_OK;
    }

    slot = jar_find(j, name, domain, cpath);
    if (!slot) {
        if (j->n == j->cap) {
            size_t nc = j->cap ? j->cap * 2 : 8;
            Cookie *ne = (Cookie *)malloc(nc * sizeof(Cookie));
            if (!ne) {
                free(name); free(value); free(domain); free(cpath); free(host); free(path);
                return loud_i32("sa_cookie_jar_store", "oom", CK_INVALID);
            }
            if (j->cap) memcpy(ne, j->e, j->cap * sizeof(Cookie));
            memset(ne + j->cap, 0, (nc - j->cap) * sizeof(Cookie));
            j->e = ne; j->cap = nc;
        }
        slot = &j->e[j->n++];
    } else cookie_free_fields(slot);
    slot->name = name; slot->value = value; slot->domain = domain; slot->path = cpath;
    slot->expires = expires; slot->secure = secure; slot->http_only = http_only;
    slot->host_only = host_only; slot->seq = j->seq++;
    free(host); free(path);
    *out_result = 0;   /* STORED */
    return CK_OK;
}

int32_t sa_cookie_jar_count(uint64_t jar, uint64_t *out_count)
{
    Jar *j = (Jar *)(uintptr_t)jar;
    if (!out_count) return loud_i32("sa_cookie_jar_count", "null out", CK_INVALID);
    *out_count = 0;
    if (!j || j->magic != MAGIC_JAR) return loud_i32("sa_cookie_jar_count", "invalid jar", CK_HANDLE);
    *out_count = j->n;
    return CK_OK;
}

int32_t sa_cookie_jar_header(uint64_t jar, const uint8_t *url, uint64_t url_len, int64_t now,
                             const uint8_t **out_ptr, uint64_t *out_len)
{
    Jar *j = (Jar *)(uintptr_t)jar;
    char *host = NULL, *path = NULL;
    Buf list = {0};
    size_t i;
    int found = 0;
    if (!out_ptr || !out_len) return loud_i32("sa_cookie_jar_header", "null out", CK_INVALID);
    *out_ptr = NULL; *out_len = 0;
    if (!j || j->magic != MAGIC_JAR) return loud_i32("sa_cookie_jar_header", "invalid jar", CK_HANDLE);
    if (!url || url_len == 0) return loud_i32("sa_cookie_jar_header", "bad url", CK_INVALID);
    url_split(url, url_len, &host, &path);
    if (!host || !path) { free(host); free(path); return loud_i32("sa_cookie_jar_header", "bad url", CK_INVALID); }
    for (i = 0; i < j->n; ++i) {
        Cookie *c = &j->e[i];
        if (c->expires && c->expires <= now) continue;
        if (!host_match(c, host) || !path_match(c, path)) continue;
        if (buf_append(&list, found ? "; " : "", found ? 2 : 0) ||
            buf_append(&list, c->name, strlen(c->name)) ||
            buf_append(&list, "=", 1) ||
            buf_append(&list, c->value, strlen(c->value))) {
            buf_free(&list); free(host); free(path);
            return loud_i32("sa_cookie_jar_header", "oom", CK_INVALID);
        }
        found = 1;
    }
    free(host); free(path);
    if (!found) { buf_free(&list); return CK_NOTFOUND; }
    free(j->header);
    j->header = (char *)list.p;
    *out_ptr = (const uint8_t *)j->header;
    *out_len = list.len;
    return CK_OK;
}

int32_t sa_cookie_jar_free(uint64_t jar)
{
    Jar *j = (Jar *)(uintptr_t)jar;
    size_t i;
    if (!j || j->magic != MAGIC_JAR) {
        if (jar == 0) return CK_OK;
        return loud_i32("sa_cookie_jar_free", "invalid jar", CK_HANDLE);
    }
    for (i = 0; i < j->n; ++i) cookie_free_fields(&j->e[i]);
    free(j->e); free(j->header);
    j->magic = 0;
    free(j);
    return CK_OK;
}

/* ---------------- TLS 客户端配置 ---------------- */

typedef struct { uint64_t magic; char *pem; size_t pem_len; } TlsCfg;

static int pem_valid(const uint8_t *p, uint64_t n)
{
    static const char begin[] = "-----BEGIN CERTIFICATE-----";
    static const char end[] = "-----END CERTIFICATE-----";
    size_t bs = find_bytes(p, (size_t)n, begin, sizeof(begin) - 1);
    size_t es;
    const uint8_t *q;
    size_t i, len = 0;
    if (bs == (size_t)n) return 0;
    es = find_bytes(p + bs + sizeof(begin) - 1, (size_t)n - bs - (sizeof(begin) - 1), end, sizeof(end) - 1);
    if (es == (size_t)n - bs - (sizeof(begin) - 1)) return 0;
    q = p + bs + sizeof(begin) - 1;
    for (i = 0; i < es; ++i) {
        unsigned char c = q[i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '=' ||
            (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
            (c >= '0' && c <= '9') || c == '+' || c == '/') ++len;
        else return 0;
    }
    if (len < 32) return 0;   /* 至少能装下一个 DER SEQUENCE */
    return 1;
}

long sa_std_tls_client_config_new(uint64_t *out_config)
{
    TlsCfg *c;
    if (!out_config) return loud_i32("sa_std_tls_client_config_new", "null out", TLS_INVALID);
    *out_config = 0;
    c = (TlsCfg *)calloc(1, sizeof(TlsCfg));
    if (!c) return loud_i32("sa_std_tls_client_config_new", "oom", TLS_NOMEM);
    c->magic = MAGIC_CFG;
    *out_config = (uint64_t)(uintptr_t)c;
    return TLS_OK;
}

long sa_std_tls_client_config_add_ca_memory(uint64_t config, const uint8_t *pem, uint64_t pem_len)
{
    TlsCfg *c = (TlsCfg *)(uintptr_t)config;
    char *copy;
    if (!c || c->magic != MAGIC_CFG || !pem || pem_len == 0)
        return loud_i32("sa_std_tls_client_config_add_ca_memory", "invalid arg", TLS_INVALID);
    if (!pem_valid(pem, pem_len))
        return loud_i32("sa_std_tls_client_config_add_ca_memory", "invalid certificate PEM", TLS_INVALID);
    copy = dupn(pem, pem_len);
    if (!copy) return loud_i32("sa_std_tls_client_config_add_ca_memory", "oom", TLS_NOMEM);
    free(c->pem);
    c->pem = copy; c->pem_len = pem_len;
    return TLS_OK;
}

long sa_std_tls_client_config_free(uint64_t config)
{
    TlsCfg *c = (TlsCfg *)(uintptr_t)config;
    if (config == 0) return TLS_OK;   /* 与 LLVM 路 configFromU64(0) 一致 */
    if (!c || c->magic != MAGIC_CFG)
        return loud_i32("sa_std_tls_client_config_free", "invalid config", TLS_INVALID);
    free(c->pem);
    c->magic = 0;
    free(c);
    return TLS_OK;
}

/* ---------------- UDP / socket options ---------------- */

typedef struct { uint64_t magic; long fd; } UdpSock;

long sa_std_net_udp_bind(const uint8_t *host, uint64_t host_len, uint32_t port, uint64_t *out_handle)
{
    uint32_t ip;
    struct sockaddr_in sa;
    long fd, syscall_ret;
    int one = 1;
    UdpSock *u;
    if (!out_handle) return loud_i32("sa_std_net_udp_bind", "null out", -22);
    *out_handle = 0;
    if (host_inet(host, host_len, &ip) != 0 || port > 65535)
        return loud_i32("sa_std_net_udp_bind", "bad host/port", -22);
    fd = syscall(SYS_socket, AF_INET, SOCK_DGRAM, IPPROTO_UDP, 0, 0);
    if (fd < 0) return loud_i32("sa_std_net_udp_bind", "socket failed", (int32_t)fd);
    syscall(SYS_setsockopt, fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons((uint16_t)port);
    sa.sin_addr.s_addr = ip;
    syscall_ret = syscall(SYS_bind, fd, (long)&sa, (long)sizeof sa, 0, 0, 0);
    if (syscall_ret < 0) {
        syscall(SYS_close, fd, 0, 0, 0, 0);
        return loud_i32("sa_std_net_udp_bind", "bind failed", (int32_t)syscall_ret);
    }
    u = (UdpSock *)calloc(1, sizeof(UdpSock));
    if (!u) { syscall(SYS_close, fd, 0, 0, 0, 0); return loud_i32("sa_std_net_udp_bind", "oom", -12); }
    u->magic = MAGIC_UDP; u->fd = fd;
    *out_handle = (uint64_t)(uintptr_t)u;
    return 0;
}

static long udp_fd(uint64_t handle, const char *sym)
{
    UdpSock *u = (UdpSock *)(uintptr_t)handle;
    if (!u || u->magic != MAGIC_UDP || u->fd < 0) {
        loud(sym, "invalid socket handle");
        return -1;
    }
    return u->fd;
}

long sa_std_net_socket_setsockopt_int(uint64_t handle, int32_t level, uint32_t optname, int32_t value)
{
    long fd = udp_fd(handle, "sa_std_net_socket_setsockopt_int");
    int v = value;
    if (fd < 0) return -22;
    {
        long r = syscall(SYS_setsockopt, fd, (long)level, (long)optname, (long)&v, (long)sizeof v, 0);
        if (r != 0) return loud_i32("sa_std_net_socket_setsockopt_int", "setsockopt failed", (int32_t)r);
    }
    return 0;
}

long sa_std_net_socket_getsockopt_int(uint64_t handle, int32_t level, uint32_t optname, int32_t *out_value)
{
    long fd = udp_fd(handle, "sa_std_net_socket_getsockopt_int");
    int v = 0;
    socklen_t len = sizeof v;
    if (fd < 0 || !out_value) return loud_i32("sa_std_net_socket_getsockopt_int", "invalid arg", -22);
    {
        long r = syscall(SYS_getsockopt, fd, (long)level, (long)optname, (long)&v, (long)&len, 0);
        if (r != 0) return loud_i32("sa_std_net_socket_getsockopt_int", "getsockopt failed", (int32_t)r);
    }
    *out_value = v;
    return 0;
}
