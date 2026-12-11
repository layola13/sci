/*
 * sa_rtrest.c -- ASM 路 41g：sa_std 运行时符号面剩余 34 枚的真实语义。
 *
 * 纪律：编译成纯可重定位对象（cc -O2 -fno-stack-protector -ffreestanding -c），
 * 并入 libsa_std_asm.a；nm -u 必须为空，避免 -lc 静态链拖入 crt/unwind 对象。
 * 分配/字符串/系统调用全部在本文件自包含；数学用 SSE/x87 指令，不链接 libm。
 */
typedef unsigned long u64;
typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned char u8;
typedef signed long i64;
typedef signed int i32;

#define SYS_read 0
#define SYS_write 1
#define SYS_lseek 8
#define SYS_close 3
#define SYS_fsync 74
#define SYS_openat 257
#define SYS_getpid 39
#define SYS_getrandom 318
#define SYS_exit_group 231

#define AT_FDCWD (-100)
#define O_RDONLY 0
#define O_WRONLY 1
#define O_CREAT 0100
#define O_TRUNC 01000

/* ---------------- self-contained primitives ---------------- */

static long sys6(long n, long a, long b, long c, long d, long e, long f)
{
    long r;
    /* syscall 把返回值写进 %rax，故输出必须用 "=a"，否则 GCC 可能把
       "=r" 分配到别的寄存器并读到陈旧值。 */
    /* Linux syscall 第 4 参走 %r10（不是 SysV 的 %rcx）：用局部寄存器变量绑定。 */
    register long a4 __asm__("r10") = d;
    register long a5 __asm__("r8")  = e;
    register long a6 __asm__("r9")  = f;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(n), "D"(a), "S"(b), "d"(c), "r"(a4), "r"(a5), "r"(a6)
                     : "rcx", "r11", "memory");
    return r;
}
#define sys5(n,a,b,c,d,e) sys6((n),(a),(b),(c),(d),(e),0)
#define sys4(n,a,b,c,d)   sys6((n),(a),(b),(c),(d),0,0)
#define sys3(n,a,b,c)     sys6((n),(a),(b),(c),0,0,0)
#define sys2(n,a,b)       sys6((n),(a),(b),0,0,0,0)
#define sys1(n)           sys6((n),0,0,0,0,0,0)

static u64 slen(const char *s) { u64 n = 0; while (s[n]) n++; return n; }

static void *scopy(void *dst, const void *src, u64 n)
{
    u8 *d = (u8 *)dst;
    const u8 *s = (const u8 *)src;
    while (n--) *d++ = *s++;
    return dst;
}
static void *sset(void *dst, int c, u64 n)
{
    u8 *d = (u8 *)dst;
    while (n--) *d++ = (u8)c;
    return dst;
}
static int scmpn(const void *a, const void *b, u64 n)
{
    const u8 *x = (const u8 *)a, *y = (const u8 *)b;
    while (n--) {
        if (*x != *y) return (int)*x - (int)*y;
        x++; y++;
    }
    return 0;
}

/* 响亮报错：写 stderr，不返回伪成功。 */
static void loud(const char *fn, const char *why)
{
    char buf[320];
    u64 n = 0;
    const char pre[] = "[sa_rtrest] ";
    scopy(buf + n, pre, slen(pre)); n += slen(pre);
    scopy(buf + n, fn, slen(fn));   n += slen(fn);
    const char mid[] = ": ";
    scopy(buf + n, mid, slen(mid)); n += slen(mid);
    scopy(buf + n, why, slen(why)); n += slen(why);
    buf[n++] = '\n';
    sys3(SYS_write, 2, (long)buf, (long)n);
}

/* 单调 bump 竞技场：宿主层对象不使用 libc malloc。 */
#define ARENA_SZ (8u << 20)
static u8 arena[ARENA_SZ];
static u64 arena_off = 0;

static void *aalloc(u64 n)
{
    if (n == 0) n = 1;
    u64 base = (arena_off + 7) & ~7ULL;
    if (base + n > ARENA_SZ) {
        loud("aalloc", "arena exhausted");
        return (void *)0;
    }
    arena_off = base + n;
    return arena + base;
}

static char *astrdup(const void *p, u64 n)
{
    char *s = (char *)aalloc(n + 1);
    if (!s) return (char *)0;
    scopy(s, p, n);
    s[n] = 0;
    return s;
}

static char *u64dec(u64 v, char *end)
{
    char *p = end;
    *--p = 0;
    if (v == 0) { *--p = '0'; return p; }
    while (v) { *--p = (char)('0' + (v % 10)); v /= 10; }
    return p;
}

/* ---------------- status codes（与 sa_std 对齐） ---------------- */
#define OK 0
#define ERR_INVALID 1
#define ERR_HANDLE 2
#define ERR_NOT_FOUND 3
#define ERR_NOMEM 5
#define ERR_IO 6
#define ERR_UNSUPPORTED 8
#define ERR_UNKNOWN 9

/* ---------------- escape / chan_select / process_id ---------------- */

u64 sa_esc_html(const u8 *in, u64 len, u8 *out)
{
    if (!in || !out) { loud("sa_esc_html", "null pointer"); return 0; }
    u64 w = 0;
    for (u64 i = 0; i < len; i++) {
        u8 c = in[i];
        const char *rep = (const char *)0;
        switch (c) {
        case '<': rep = "&lt;";   break;
        case '>': rep = "&gt;";   break;
        case '&': rep = "&amp;";  break;
        case '"': rep = "&quot;"; break;
        case '\'': rep = "&#39;"; break;
        default: break;
        }
        if (rep) {
            u64 n = slen(rep);
            scopy(out + w, rep, n);
            w += n;
        } else {
            out[w++] = c;
        }
    }
    return w;
}

/* 与 link_model.py::RUNTIME_STUB 的单槽 chan 寄存器同纪律：只通过
   已导出的 sa_chan_send/recv 访问，不引用 .lcomm 局部符号。 */
extern i64 sa_chan_send(u64 handle, u64 value);
extern i64 sa_chan_recv(u64 handle, u64 *out_value, u32 *out_closed);

i32 sa_chan_select(const u64 *cases, const u32 *ops, void *slots,
                   u64 count, u32 has_default, i64 timeout_ns,
                   i64 *out_index, u32 *out_closed)
{
    if (!out_index || !out_closed) {
        loud("sa_chan_select", "null out");
        return ERR_INVALID;
    }
    if (count > 0 && (!cases || !ops || !slots)) {
        loud("sa_chan_select", "null case array");
        return ERR_INVALID;
    }
    *out_closed = 0;
    *out_index = -3;
    u8 *slot_base = (u8 *)slots;
    for (u64 i = 0; i < count; i++) {
        if (ops[i] == 0) { /* recv arm：读单槽寄存器，非 0 即就绪 */
            u64 v = 0;
            /* RUNTIME_STUB 的 sa_chan_recv 对 out_closed 写 movq（8 字节），
               故这里必须给 8 字节槽，否则会越界踩掉相邻的 v。 */
            u64 cl = 0;
            sa_chan_recv(cases[i], &v, (u32 *)&cl);
            if (v != 0) {
                scopy(slot_base + i * 16, &v, 8);
                sa_chan_send(cases[i], 0); /* 消费 */
                *out_closed = (u32)cl;
                *out_index = (i64)i;
                return OK;
            }
        } else { /* send arm：单槽寄存器永远可写 */
            u64 v = 0;
            scopy(&v, slot_base + i * 16, 8);
            sa_chan_send(cases[i], v);
            *out_index = (i64)i;
            return OK;
        }
    }
    if (has_default) {
        *out_index = -1;
        return OK;
    }
    /* 无就绪臂、无 default：staged chan 无等待队列，响亮超时/拒绝。 */
    loud("sa_chan_select", timeout_ns < 0 ? "no ready arm" : "select timeout");
    return ERR_UNKNOWN;
}

u32 sa_std_process_id(void)
{
    long r = sys1(SYS_getpid);
    if (r < 0) { loud("sa_std_process_id", "getpid failed"); return 0; }
    return (u32)r;
}

/* sa_sys_exit -- the asm-route implementation behind the @extern in
   sa_std/os/process.sai. Mirrors the libsa_std.a export
   (src/runtime/sa_std/std_process.zig) and native sys_exit: the code is
   truncated to u8 before exit_group, and the call never returns. Pure
   freestanding syscall: no libc/crt objects enter the link. */
void sa_sys_exit(i32 code)
{
    sys6(SYS_exit_group, (long)(u8)(u32)code, 0, 0, 0, 0, 0);
    __builtin_unreachable();
}

/* ---------------- coop 协作调度协议 ---------------- */

typedef struct {
    void (*entry)(void *);
    void *arg;
    i32 pending;
    int has_pending;
    int done;
} CoopCtx;

static CoopCtx coop_ctx[64];
static int coop_used = 0;
static CoopCtx *coop_cur = (CoopCtx *)0;
static int coop_active = 0;

i32 sa_coop_take_result(i32 *out_status)
{
    if (!out_status || !coop_cur) return 0;
    if (coop_cur->has_pending) {
        *out_status = coop_cur->pending;
        coop_cur->has_pending = 0;
        return 1;
    }
    return 0;
}

void sa_coop_finish(void)
{
    if (!coop_cur) {
        loud("sa_coop_finish", "outside a task step");
        return;
    }
    coop_cur->done = 1;
}

i64 sa_coop_run_main(void *entry, void *arg)
{
    if (coop_active) { loud("sa_coop_run_main", "driver already active"); return ERR_INVALID; }
    if (!entry) { loud("sa_coop_run_main", "null entry"); return ERR_INVALID; }
    if (coop_used >= 64) { loud("sa_coop_run_main", "task table full"); return ERR_NOMEM; }
    CoopCtx *root = &coop_ctx[coop_used++];
    sset(root, 0, sizeof(*root));
    root->entry = (void (*)(void *))entry;
    root->arg = arg;
    coop_active = 1;
    /* 根状态机在同一帧上反复进入，直到 finish；staged task 原语同步完成，
       故 ready 队列退化为根步。步未自报完成即停滞，响亮报错。 */
    int steps = 0;
    while (!root->done) {
        if (++steps > 4096) {
            loud("sa_coop_run_main", "driver stalled: root step never finished");
            coop_active = 0;
            return ERR_UNKNOWN;
        }
        coop_cur = root;
        root->entry(root->arg);
        coop_cur = (CoopCtx *)0;
    }
    coop_active = 0;
    return OK;
}

/* ---------------- math（f64，SSE/x87，不链接 libm） ---------------- */

/* 立即数必须字面给出，避免 -O0 下 "i"(mode) 约束不成立。 */
#define DEF_ROUND(name, imm)                                    \
    static double name(double x) {                              \
        double r;                                               \
        __asm__("roundsd $" #imm ", %1, %0" : "=x"(r) : "x"(x)); \
        return r;                                               \
    }
DEF_ROUND(floor_d, 1)
DEF_ROUND(ceil_d, 2)
DEF_ROUND(trunc_d, 3)

/* asm 发射器对 extern f64 的 ABI：实参按原始 bit pattern 放 %rdi/%rsi，
   返回值按 bit pattern 放 %rax（不是 SysV 的 xmm0）。宿主层做位搬运适配，
   数学语义仍与 src/runtime/sa_std/math.zig 一致。 */
static double bits2d(u64 b) { double d; __asm__("movq %1, %0" : "=x"(d) : "r"(b)); return d; }
static u64 d2bits(double d) { u64 b; __asm__("movq %1, %0" : "=r"(b) : "x"(d)); return b; }

u64 sa_math_floor(u64 xb) { return d2bits(floor_d(bits2d(xb))); }
u64 sa_math_ceil(u64 xb)  { return d2bits(ceil_d(bits2d(xb))); }

u64 sa_math_sqrt(u64 xb)
{
    double x = bits2d(xb), r;
    __asm__("sqrtsd %1, %0" : "=x"(r) : "x"(x));
    return d2bits(r);
}

u64 sa_math_sin(u64 xb)
{
    double x = bits2d(xb), r;
    __asm__ volatile("fldl %1\n\tfsin\n\tfstpl %0"
                     : "=m"(r) : "m"(x) : "memory");
    return d2bits(r);
}

u64 sa_math_cos(u64 xb)
{
    double x = bits2d(xb), r;
    __asm__ volatile("fldl %1\n\tfcos\n\tfstpl %0"
                     : "=m"(r) : "m"(x) : "memory");
    return d2bits(r);
}

static double pow_double(double base, double exp)
{
    if (exp == 0.0) return 1.0;
    if (base == 0.0) {
        if (exp < 0.0) { loud("sa_math_pow", "zero base, negative exponent"); return 0.0; }
        return 0.0;
    }
    int neg = 0;
    if (base < 0.0) {
        /* 仅整数指数有实数结果；奇数整数取负。 */
        double ip;
        ip = trunc_d(exp);
        if (ip != exp) {
            loud("sa_math_pow", "negative base, non-integer exponent");
            return 0.0;
        }
        neg = (ip != floor_d(ip / 2.0) * 2.0);
        base = -base;
    }
    /* f2xm1 要求 |x|<=1，故先把 exp*log2(base) 拆成整数 n 与小数 frac，
       2^frac 由 f2xm1 算出，再乘 2^n（直接构造 IEEE754 指数位）。 */
    double lg;
    /* fyl2x = st(1)*log2(st(0))：先压 1 再压 base，得 1*log2(base)。 */
    __asm__ volatile("fld1\n\tfldl %1\n\tfyl2x\n\tfstpl %0"
                     : "=m"(lg) : "m"(base) : "memory");
    double x = lg * exp;
    double n = floor_d(x);
    double frac = x - n;
    double pf;
    __asm__ volatile("fldl %1\n\tf2xm1\n\tfld1\n\tfaddp %%st, %%st(1)\n\tfstpl %0"
                     : "=m"(pf) : "m"(frac) : "memory");
    i64 ni = (i64)n;
    double scale;
    if (ni > 1023) scale = 1.0 / 0.0;       /* +inf */
    else if (ni < -1074) scale = 0.0;
    else if (ni < -1022) {
        u64 bits = (u64)(ni + 52 + 1023) << 52;
        __asm__("movq %1, %0" : "=x"(scale) : "r"(bits));
        scale *= 1.0 / 4503599627370496.0;  /* 2^-52 */
    } else {
        u64 bits = (u64)(ni + 1023) << 52;
        __asm__("movq %1, %0" : "=x"(scale) : "r"(bits));
    }
    double r = pf * scale;
    return neg ? -r : r;
}

u64 sa_math_pow(u64 bb, u64 eb)
{
    return d2bits(pow_double(bits2d(bb), bits2d(eb)));
}

u64 sa_math_random(void)
{
    u64 v = 0;
    long r = sys3(SYS_getrandom, (long)&v, 8, 0);
    if (r != 8) {
        loud("sa_math_random", "getrandom failed");
        return 0;
    }
    /* 53 位网格：u >> 11，与 src/runtime/sa_std/math.zig:29-32 一致。 */
    double d = (double)(v >> 11);
    return d2bits(d * (1.0 / 9007199254740992.0));
}

/* ---------------- sa_global_u64_add ---------------- */

typedef struct { u8 name[48]; u64 nlen; u64 value; int used; } GCell;
static GCell globals[128];

i32 sa_global_u64_add(const u8 *name, u64 name_len, i64 delta, u64 *out)
{
    if (!out || !name || name_len == 0 || name_len > 48) {
        loud("sa_global_u64_add", "invalid argument");
        return ERR_INVALID;
    }
    *out = 0;
    GCell *slot = (GCell *)0;
    for (int i = 0; i < 128; i++) {
        if (globals[i].used && globals[i].nlen == name_len &&
            scmpn(globals[i].name, name, name_len) == 0) {
            slot = &globals[i];
            break;
        }
    }
    if (!slot) {
        for (int i = 0; i < 128; i++) {
            if (!globals[i].used) {
                slot = &globals[i];
                slot->used = 1;
                slot->nlen = name_len;
                scopy(slot->name, name, name_len);
                slot->value = 0;
                break;
            }
        }
    }
    if (!slot) { loud("sa_global_u64_add", "global table full"); return ERR_NOMEM; }
    slot->value += (u64)delta; /* 二进制回绕，与 Zig +% 一致 */
    *out = slot->value;
    return OK;
}

/* ---------------- compress：gzip / zlib / raw deflate ---------------- */

typedef struct { u8 *p; u64 n; } Buf;
static Buf cbuf[64];
static u64 cnext = 1;

static u64 cbuf_put(u8 *p, u64 n)
{
    if (cnext >= 64) { loud("compress buffer", "registry full"); return 0; }
    u64 h = cnext++;
    cbuf[h].p = p;
    cbuf[h].n = n;
    return h;
}

u8 *sa_std_compress_buffer_data(u64 handle)
{
    if (handle == 0 || handle >= cnext) return (u8 *)0;
    return cbuf[handle].p;
}

u64 sa_std_compress_buffer_len(u64 handle)
{
    if (handle == 0 || handle >= cnext) return 0;
    return cbuf[handle].n;
}

i32 sa_std_compress_buffer_free(u64 handle)
{
    if (handle == 0 || handle >= cnext || !cbuf[handle].p) return ERR_HANDLE;
    cbuf[handle].p = (u8 *)0;
    cbuf[handle].n = 0;
    return OK;
}

static u32 crc32(const u8 *p, u64 n)
{
    u32 c = 0xffffffffu;
    for (u64 i = 0; i < n; i++) {
        c ^= p[i];
        for (int k = 0; k < 8; k++)
            c = (c >> 1) ^ (0xedb88320u & (u32)-(i32)(c & 1u));
    }
    return ~c;
}

static u32 adler32(const u8 *p, u64 n)
{
    u32 s1 = 1, s2 = 0;
    for (u64 i = 0; i < n; i++) {
        s1 = (s1 + p[i]) % 65521u;
        s2 = (s2 + s1) % 65521u;
    }
    return (s2 << 16) | s1;
}

typedef struct { u8 *p; u64 n; u64 bit; } BitWriter;

static void bw_bits(BitWriter *w, u32 v, int n)
{
    for (int i = 0; i < n; i++) {
        if ((w->bit >> 3) >= w->n) { loud("deflate", "output overflow"); return; }
        w->p[w->bit >> 3] |= (u8)(((v >> i) & 1u) << (w->bit & 7));
        w->bit++;
    }
}

/* BFINAL/BTYPE=00 的 stored 块：真实 deflate 流（不压缩，但可被任意
   inflate 实现读回），格式合法性与 LLVM 路一致。 */
static void deflate_store(BitWriter *w, const u8 *data, u64 len)
{
    u64 pos = 0;
    do {
        u64 chunk = len - pos;
        if (chunk > 65535) chunk = 65535;
        int final = (pos + chunk == len) ? 1 : 0;
        bw_bits(w, (u32)final, 1);
        bw_bits(w, 0, 2); /* BTYPE=00 */
        w->bit = (w->bit + 7) & ~7ULL;
        bw_bits(w, (u32)chunk, 16);
        bw_bits(w, (u32)(~chunk & 0xffff), 16);
        u64 byte = w->bit >> 3;
        if (byte + chunk > w->n) { loud("deflate", "output overflow"); return; }
        scopy(w->p + byte, data + pos, chunk);
        w->bit += chunk * 8;
        pos += chunk;
    } while (pos < len);
}

typedef struct { const u8 *p; u64 n; u64 bit; } BitReader;

static int br_bit(BitReader *b)
{
    if (b->bit >= b->n * 8) { loud("inflate", "truncated bit stream"); return 0; }
    int v = (b->p[b->bit >> 3] >> (b->bit & 7)) & 1;
    b->bit++;
    return v;
}

static u32 br_bits(BitReader *b, int n)
{
    u32 v = 0;
    for (int i = 0; i < n; i++) v |= (u32)br_bit(b) << i;
    return v;
}

typedef struct { u16 count[16]; u16 symbol[288]; } Huff;

static void huff_init(Huff *h, const u8 *len, int n)
{
    u16 offs[16];
    for (int i = 0; i < 16; i++) { h->count[i] = 0; offs[i] = 0; }
    for (int i = 0; i < n; i++) {
        if (len[i] > 15) { loud("inflate", "bad huffman length"); continue; }
        h->count[len[i]]++;
    }
    u16 sum = 0;
    for (int i = 1; i < 16; i++) { offs[i] = sum; sum += h->count[i]; }
    for (int i = 0; i < n; i++)
        if (len[i]) h->symbol[offs[len[i]]++] = (u16)i;
}

static int huff_sym(BitReader *b, const Huff *h)
{
    int code = 0, first = 0, index = 0;
    for (int len = 1; len <= 15; len++) {
        code |= br_bit(b);
        int count = h->count[len];
        if (code - first < count) return h->symbol[index + (code - first)];
        index += count;
        first = (first + count) << 1;
        code <<= 1;
    }
    loud("inflate", "invalid huffman code");
    return -1;
}

static const u16 LBASE[29] = {
    3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,
    67,83,99,115,131,163,195,227,258
};
static const u8 LEXTRA[29] = {
    0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0
};
static const u16 DBASE[30] = {
    1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,
    1025,1537,2049,3073,4097,6145,8193,12289,16385,24577
};
static const u8 DEXTRA[30] = {
    0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
};

#define INFLATE_CAP (8u << 20)
static u8 inflate_out[INFLATE_CAP];
static u64 inflate_len;

static int inflate_block(BitReader *br, const Huff *lit, const Huff *dist)
{
    for (;;) {
        int final = br_bit(br);
        int type = (int)br_bits(br, 2);
        if (type == 0) {
            br->bit = (br->bit + 7) & ~7ULL;
            u64 byte = br->bit >> 3;
            if (byte + 4 > br->n) { loud("inflate", "truncated stored header"); return -1; }
            u32 len = (u32)br->p[byte] | ((u32)br->p[byte + 1] << 8);
            u32 nlen = (u32)br->p[byte + 2] | ((u32)br->p[byte + 3] << 8);
            if ((len ^ 0xffffu) != nlen) { loud("inflate", "stored block length mismatch"); return -1; }
            br->bit += 32;
            byte += 4;
            if (byte + len > br->n || inflate_len + len > INFLATE_CAP) {
                loud("inflate", "stored block overflow");
                return -1;
            }
            scopy(inflate_out + inflate_len, br->p + byte, len);
            inflate_len += len;
            br->bit += len * 8;
        } else if (type == 1 || type == 2) {
            Huff lh, dh;
            const Huff *l = lit, *d = dist;
            if (type == 2) {
                int hlit = (int)br_bits(br, 5) + 257;
                int hdist = (int)br_bits(br, 5) + 1;
                int hclen = (int)br_bits(br, 4) + 4;
                static const u8 order[19] = {
                    16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
                };
                u8 clen[19];
                for (int i = 0; i < 19; i++) clen[i] = 0;
                for (int i = 0; i < hclen; i++) clen[order[i]] = (u8)br_bits(br, 3);
                Huff ch;
                huff_init(&ch, clen, 19);
                u8 lengths[320];
                int k = 0;
                while (k < hlit + hdist) {
                    int s = huff_sym(br, &ch);
                    if (s < 0) return -1;
                    if (s < 16) lengths[k++] = (u8)s;
                    else if (s == 16) {
                        if (k == 0) { loud("inflate", "repeat without previous"); return -1; }
                        u8 prev = lengths[k - 1];
                        int rep = (int)br_bits(br, 2) + 3;
                        while (rep-- && k < 320) lengths[k++] = prev;
                    } else if (s == 17) {
                        int rep = (int)br_bits(br, 3) + 3;
                        while (rep-- && k < 320) lengths[k++] = 0;
                    } else {
                        int rep = (int)br_bits(br, 7) + 11;
                        while (rep-- && k < 320) lengths[k++] = 0;
                    }
                }
                huff_init(&lh, lengths, hlit);
                huff_init(&dh, lengths + hlit, hdist);
                l = &lh; d = &dh;
            }
            for (;;) {
                int s = huff_sym(br, l);
                if (s < 0) return -1;
                if (s < 256) {
                    if (inflate_len >= INFLATE_CAP) { loud("inflate", "output overflow"); return -1; }
                    inflate_out[inflate_len++] = (u8)s;
                } else if (s == 256) {
                    break;
                } else {
                    if (s > 285) { loud("inflate", "bad length code"); return -1; }
                    int li = s - 257;
                    u64 len = LBASE[li] + br_bits(br, LEXTRA[li]);
                    int ds = huff_sym(br, d);
                    if (ds < 0 || ds > 29) { loud("inflate", "bad distance code"); return -1; }
                    u64 dd = DBASE[ds] + br_bits(br, DEXTRA[ds]);
                    if (dd > inflate_len || inflate_len + len > INFLATE_CAP) {
                        loud("inflate", "distance out of window");
                        return -1;
                    }
                    for (u64 i = 0; i < len; i++)
                        inflate_out[inflate_len] = inflate_out[inflate_len - dd];
                    inflate_len += len;
                }
            }
        } else {
            loud("inflate", "reserved block type");
            return -1;
        }
        if (final) return 0;
    }
}

static int inflate_stream(const u8 *p, u64 n, int kind)
{
    inflate_len = 0;
    BitReader br;
    u64 off = 0;
    if (kind == 1) { /* gzip */
        if (n < 18 || p[0] != 0x1f || p[1] != 0x8b || p[2] != 8) {
            loud("gzip decode", "bad gzip header");
            return ERR_IO;
        }
        u8 flg = p[3];
        off = 10;
        if (flg & 4) { if (off + 2 > n) return ERR_IO; u16 x = (u16)(p[off] | (p[off+1]<<8)); off += 2 + x; }
        if (flg & 8) { while (off < n && p[off]) off++; off++; }
        if (flg & 16) { while (off < n && p[off]) off++; off++; }
        if (flg & 2) off += 2;
        if (off >= n) { loud("gzip decode", "truncated header"); return ERR_IO; }
    } else if (kind == 2) { /* zlib */
        if (n < 6 || (p[0] & 0x0f) != 8 || (((u32)p[0] << 8 | p[1]) % 31u) != 0) {
            loud("zlib decode", "bad zlib header");
            return ERR_IO;
        }
        off = 2;
        if (p[1] & 0x20) off += 4;
    }
    if (off >= n) { loud("inflate", "no deflate payload"); return ERR_IO; }
    br.p = p + off; br.n = n - off; br.bit = 0;

    u8 fixed_l[288], fixed_d[32];
    for (int i = 0; i < 288; i++) fixed_l[i] = (u8)(i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8);
    for (int i = 0; i < 32; i++) fixed_d[i] = 5;
    Huff lh, dh;
    huff_init(&lh, fixed_l, 288);
    huff_init(&dh, fixed_d, 32);
    if (inflate_block(&br, &lh, &dh) != 0) return ERR_IO;

    u8 *out = (u8 *)aalloc(inflate_len ? inflate_len : 1);
    if (!out) return ERR_NOMEM;
    scopy(out, inflate_out, inflate_len);
    u64 h = cbuf_put(out, inflate_len);
    if (!h) return ERR_NOMEM;
    /* trailer 校验：坏流响亮报错，不伪造成功。 */
    if (kind == 1 && off + (br.bit + 7) / 8 + 8 <= n) {
        u64 t = off + (br.bit + 7) / 8;
        u32 want = (u32)p[t] | ((u32)p[t+1]<<8) | ((u32)p[t+2]<<16) | ((u32)p[t+3]<<24);
        if (want != crc32(out, inflate_len)) { loud("gzip decode", "CRC32 mismatch"); return ERR_IO; }
    } else if (kind == 2 && off + (br.bit + 7) / 8 + 4 <= n) {
        u64 t = off + (br.bit + 7) / 8;
        u32 want = ((u32)p[t]<<24) | ((u32)p[t+1]<<16) | ((u32)p[t+2]<<8) | p[t+3];
        if (want != adler32(out, inflate_len)) { loud("zlib decode", "adler32 mismatch"); return ERR_IO; }
    }
    return OK;
}

i32 sa_std_compress_supported(u32 *out_flags)
{
    if (!out_flags) { loud("sa_std_compress_supported", "null out_flags"); return ERR_INVALID; }
    *out_flags = 1; /* bit0 = flate；brotli 在 freestanding 宿主不存在 */
    return OK;
}

i32 sa_std_compress_encode(u32 format, const u8 *data, u64 data_len, u64 *out_handle)
{
    if (!out_handle) { loud("sa_std_compress_encode", "null out_handle"); return ERR_INVALID; }
    *out_handle = 0;
    if (format != 1 && format != 2 && format != 3) {
        loud("sa_std_compress_encode", format == 4 ? "brotli unavailable" : "unsupported format");
        return format == 4 ? ERR_UNSUPPORTED : ERR_INVALID;
    }
    if (!data && data_len) { loud("sa_std_compress_encode", "null data"); return ERR_INVALID; }
    u64 cap = data_len + 65536 + 64;
    u8 *out = (u8 *)aalloc(cap);
    if (!out) return ERR_NOMEM;
    sset(out, 0, cap);
    BitWriter w;
    w.p = out; w.n = cap; w.bit = 0;
    if (format == 1) {
        static const u8 hdr[10] = {0x1f,0x8b,8,0,0,0,0,0,0,3};
        scopy(out, hdr, 10);
        w.bit = 80;
    } else if (format == 2) {
        out[0] = 0x78; out[1] = 0x01;
        w.bit = 16;
    }
    deflate_store(&w, data, data_len);
    u64 n = w.bit >> 3;
    if (format == 1) {
        u32 crc = crc32(data, data_len);
        for (int i = 0; i < 4; i++) out[n+i] = (u8)(crc >> (8*i));
        for (int i = 0; i < 4; i++) out[n+4+i] = (u8)((u64)data_len >> (8*i));
        n += 8;
    } else if (format == 2) {
        u32 a = adler32(data, data_len);
        out[n] = (u8)(a>>24); out[n+1] = (u8)(a>>16); out[n+2] = (u8)(a>>8); out[n+3] = (u8)a;
        n += 4;
    }
    u64 h = cbuf_put(out, n);
    if (!h) return ERR_NOMEM;
    *out_handle = h;
    return OK;
}

i32 sa_std_compress_decode(u32 format, const u8 *data, u64 data_len, u64 *out_handle)
{
    if (!out_handle) { loud("sa_std_compress_decode", "null out_handle"); return ERR_INVALID; }
    *out_handle = 0;
    if (format != 1 && format != 2 && format != 3) {
        loud("sa_std_compress_decode", format == 4 ? "brotli unavailable" : "unsupported format");
        return format == 4 ? ERR_UNSUPPORTED : ERR_INVALID;
    }
    if (!data && data_len) { loud("sa_std_compress_decode", "null data"); return ERR_INVALID; }
    i32 rc = inflate_stream(data, data_len, (int)format);
    if (rc == OK) {
        /* inflate_stream 已登记 handle；把最新 handle 交出 */
        *out_handle = cnext - 1;
    }
    return rc;
}

/* ---------------- multipart/form-data ---------------- */

typedef struct {
    const u8 *name;   u64 nlen;
    const u8 *file;   u64 flen;
    const u8 *ctype;  u64 clen;
    const u8 *body;   u64 blen;
} MPart;

typedef struct { MPart parts[32]; u64 n; } MParse;
static MParse mparsed[32];
static u64 mpnext = 1;

static Buf mbuf[64];
static u64 mbufnext = 1;

static u64 mbuf_put(u8 *p, u64 n)
{
    if (mbufnext >= 64) { loud("multipart buffer", "registry full"); return 0; }
    u64 h = mbufnext++;
    mbuf[h].p = p; mbuf[h].n = n;
    return h;
}

static u64 find_from(const u8 *hay, u64 hn, const u8 *ndl, u64 nn, u64 from)
{
    if (nn == 0 || from > hn || nn > hn) return hn;
    for (u64 i = from; i + nn <= hn; i++)
        if (scmpn(hay + i, ndl, nn) == 0) return i;
    return hn;
}

static int lower(int c) { return c >= 'A' && c <= 'Z' ? c + 32 : c; }
static int ieq(const u8 *a, u64 n, const char *b)
{
    for (u64 i = 0; i < n; i++) if (lower(a[i]) != lower((u8)b[i])) return 0;
    return b[n] == 0;
}

static const u8 *trim(const u8 *p, u64 *n)
{
    while (*n && (*p == ' ' || *p == '\t')) { p++; (*n)--; }
    while (*n && (p[*n-1] == ' ' || p[*n-1] == '\t')) (*n)--;
    return p;
}

static const u8 *header_value(const u8 *headers, u64 hlen, const char *name, u64 *value_len)
{
    u64 pos = 0;
    *value_len = 0;
    while (pos < hlen) {
        u64 end = find_from(headers, hlen, (const u8 *)"\r\n", 2, pos);
        if (end > hlen) end = hlen;
        u64 line = end - pos;
        u64 colon = 0;
        while (colon < line && headers[pos + colon] != ':') colon++;
        if (colon < line) {
            u64 klen = colon;
            const u8 *key = trim(headers + pos, &klen);
            if (ieq(key, klen, name)) {
                u64 vpos = pos + colon + 1;
                u64 vlen = end - vpos;
                const u8 *v = trim(headers + vpos, &vlen);
                *value_len = vlen;
                return v;
            }
        }
        if (end == hlen) break;
        pos = end + 2;
    }
    return (const u8 *)0;
}

/* 从 Content-Disposition 值中取 name= / filename= 的 quoted 参数。 */
static const u8 *disposition_param(const u8 *disp, u64 dlen, const char *key, u64 *out_len)
{
    *out_len = 0;
    if (!disp) return (const u8 *)0;
    u64 klen = slen(key);
    for (u64 i = 0; i + 1 < dlen; i++) {
        if (disp[i] != ';') continue;
        u64 p = i + 1;
        while (p < dlen && (disp[p] == ' ' || disp[p] == '\t')) p++;
        u64 kn = 0;
        while (kn < klen && p + kn < dlen && lower(disp[p+kn]) == lower((u8)key[kn])) kn++;
        if (kn != klen || p + kn >= dlen || disp[p + kn] != '=') continue;
        u64 v = p + kn + 1;
        while (v < dlen && (disp[v] == ' ' || disp[v] == '\t')) v++;
        if (v < dlen && disp[v] == '"') {
            u64 s = ++v;
            while (v < dlen && disp[v] != '"') v++;
            *out_len = v - s;
            return disp + s;
        }
        u64 s = v;
        while (v < dlen && disp[v] != ';' && disp[v] != ' ' && disp[v] != '\t' && disp[v] != '\r' && disp[v] != '\n') v++;
        *out_len = v - s;
        return disp + s;
    }
    return (const u8 *)0;
}

static const u8 *extract_boundary(const u8 *ct, u64 ctlen, u64 *out_len)
{
    *out_len = 0;
    static const char key[] = "boundary=";
    for (u64 i = 0; i + sizeof(key) - 1 <= ctlen; i++) {
        int ok = 1;
        for (u64 j = 0; j < sizeof(key) - 1; j++)
            if (lower(ct[i+j]) != lower((u8)key[j])) { ok = 0; break; }
        if (!ok) continue;
        u64 p = i + sizeof(key) - 1;
        if (p < ctlen && ct[p] == '"') {
            p++;
            u64 s = p;
            while (p < ctlen && ct[p] != '"') p++;
            *out_len = p - s;
            return ct + s;
        }
        u64 s = p;
        while (p < ctlen && ct[p] != ';' && ct[p] != ' ' && ct[p] != '\t' && ct[p] != '\r' && ct[p] != '\n') p++;
        *out_len = p - s;
        return ct + s;
    }
    return (const u8 *)0;
}

i32 sa_std_multipart_parse(const u8 *body, u64 body_len, const u8 *ct, u64 ct_len, u64 *out_handle)
{
    if (!out_handle) { loud("sa_std_multipart_parse", "null out"); return ERR_INVALID; }
    *out_handle = 0;
    if (!body || !ct || body_len == 0) { loud("sa_std_multipart_parse", "invalid argument"); return ERR_INVALID; }
    u64 bn = 0;
    const u8 *b = extract_boundary(ct, ct_len, &bn);
    if (!b || bn == 0 || bn > 200) { loud("sa_std_multipart_parse", "no boundary"); return ERR_INVALID; }
    if (mpnext >= 32) { loud("sa_std_multipart_parse", "registry full"); return ERR_NOMEM; }
    char *owned = astrdup(body, body_len);
    char *boundary = astrdup(b, bn);
    if (!owned || !boundary) return ERR_NOMEM;
    char delim[220];
    delim[0] = '-'; delim[1] = '-';
    scopy(delim + 2, boundary, bn);
    delim[bn + 2] = 0;
    MParse *p = &mparsed[mpnext];
    sset(p, 0, sizeof(*p));
    u64 cursor = find_from((u8 *)owned, body_len, (u8 *)delim, bn + 2, 0);
    if (cursor == body_len) { loud("sa_std_multipart_parse", "no first delimiter"); return ERR_INVALID; }
    cursor += bn + 2;
    for (;;) {
        if (cursor + 2 <= body_len && owned[cursor] == '-' && owned[cursor+1] == '-') break;
        if (cursor + 2 > body_len || owned[cursor] != '\r' || owned[cursor+1] != '\n') {
            loud("sa_std_multipart_parse", "bad delimiter line"); return ERR_INVALID;
        }
        cursor += 2;
        u64 he = find_from((u8 *)owned, body_len, (u8 *)"\r\n\r\n", 4, cursor);
        if (he == body_len) { loud("sa_std_multipart_parse", "unterminated headers"); return ERR_INVALID; }
        u64 dlen = 0;
        const u8 *disp = header_value((u8 *)owned + cursor, he - cursor, "content-disposition", &dlen);
        if (!disp) { loud("sa_std_multipart_parse", "no content-disposition"); return ERR_INVALID; }
        u64 nl = 0, fl = 0, cl = 0;
        const u8 *name = disposition_param(disp, dlen, "name", &nl);
        const u8 *file = disposition_param(disp, dlen, "filename", &fl);
        const u8 *ctype = header_value((u8 *)owned + cursor, he - cursor, "content-type", &cl);
        if (!name || nl == 0) { loud("sa_std_multipart_parse", "part without name"); return ERR_INVALID; }
        u64 cs = he + 4;
        u64 nd = find_from((u8 *)owned, body_len, (u8 *)delim, bn + 2, cs);
        if (nd == body_len) { loud("sa_std_multipart_parse", "unterminated part"); return ERR_INVALID; }
        u64 ce = nd;
        if (ce >= cs + 2 && owned[ce-2] == '\r' && owned[ce-1] == '\n') ce -= 2;
        if (p->n >= 32) { loud("sa_std_multipart_parse", "too many parts"); return ERR_INVALID; }
        MPart *part = &p->parts[p->n++];
        part->name = name; part->nlen = nl;
        part->file = file; part->flen = fl;
        part->ctype = ctype; part->clen = cl;
        part->body = (u8 *)owned + cs; part->blen = ce - cs;
        cursor = nd + bn + 2;
    }
    u64 h = mpnext++;
    *out_handle = h;
    return OK;
}

u64 sa_std_multipart_count(u64 handle)
{
    if (handle == 0 || handle >= mpnext) return 0;
    return mparsed[handle].n;
}

static int part_at(u64 handle, u64 index, MPart **out)
{
    if (handle == 0 || handle >= mpnext) { loud("multipart part", "bad handle"); return ERR_HANDLE; }
    if (index >= mparsed[handle].n) { loud("multipart part", "index out of range"); return ERR_NOT_FOUND; }
    *out = &mparsed[handle].parts[index];
    return OK;
}

static i32 write_out(const u8 *src, u64 len, u8 *out, u64 cap, u64 *out_len)
{
    if (!out || !out_len) { loud("multipart write_out", "null out"); return ERR_INVALID; }
    *out_len = len;
    u64 n = len < cap ? len : cap;
    if (src) scopy(out, src, n);
    return OK;
}

i32 sa_std_multipart_part_name(u64 handle, u64 index, u8 *out, u64 cap, u64 *out_len)
{
    MPart *p; i32 rc = part_at(handle, index, &p); if (rc) return rc;
    return write_out(p->name, p->nlen, out, cap, out_len);
}

i32 sa_std_multipart_part_filename(u64 handle, u64 index, u8 *out, u64 cap, u64 *out_len)
{
    MPart *p; i32 rc = part_at(handle, index, &p); if (rc) return rc;
    return write_out(p->file, p->flen, out, cap, out_len);
}

i32 sa_std_multipart_part_content_type(u64 handle, u64 index, u8 *out, u64 cap, u64 *out_len)
{
    MPart *p; i32 rc = part_at(handle, index, &p); if (rc) return rc;
    return write_out(p->ctype, p->clen, out, cap, out_len);
}

i32 sa_std_multipart_part_body(u64 handle, u64 index, const u8 **out_ptr, u64 *out_len)
{
    MPart *p; i32 rc = part_at(handle, index, &p); if (rc) return rc;
    if (!out_ptr || !out_len) { loud("sa_std_multipart_part_body", "null out"); return ERR_INVALID; }
    *out_ptr = p->body;
    *out_len = p->blen;
    return OK;
}

typedef struct {
    u8 boundary[128];
    u64 blen;
    u8 body[1 << 20];
    u64 n;
    int used;
    int finished;
} MBuilder;

static MBuilder builders[16];
static u64 bnext = 1;
static u64 boundary_counter = 0;

i32 sa_std_multipart_builder_new(u64 *out_handle)
{
    if (!out_handle) { loud("sa_std_multipart_builder_new", "null out"); return ERR_INVALID; }
    *out_handle = 0;
    if (bnext >= 16) { loud("sa_std_multipart_builder_new", "registry full"); return ERR_NOMEM; }
    MBuilder *b = &builders[bnext];
    sset(b, 0, sizeof(*b));
    b->used = 1;
    char tmp[32];
    char *q = tmp + sizeof(tmp);
    char *s = u64dec(boundary_counter++, q);
    u64 pid = (u64)sa_std_process_id();
    char tmp2[32];
    char *q2 = tmp2 + sizeof(tmp2);
    char *s2 = u64dec(pid, q2);
    static const char pre[] = "----sa-std-multipart-";
    scopy(b->boundary, pre, slen(pre));
    b->blen = slen(pre);
    scopy(b->boundary + b->blen, s2, slen(s2)); b->blen += slen(s2);
    b->boundary[b->blen++] = '-';
    scopy(b->boundary + b->blen, s, slen(s)); b->blen += slen(s);
    *out_handle = bnext++;
    return OK;
}

static MBuilder *get_builder(u64 handle)
{
    if (handle == 0 || handle >= bnext || !builders[handle].used) {
        loud("multipart builder", "bad handle");
        return (MBuilder *)0;
    }
    return &builders[handle];
}

static void bappend(MBuilder *b, const void *p, u64 n)
{
    if (b->n + n > sizeof(b->body)) { loud("multipart builder", "body overflow"); return; }
    scopy(b->body + b->n, p, n);
    b->n += n;
}

static void escape_quoted(MBuilder *b, const u8 *p, u64 n)
{
    for (u64 i = 0; i < n; i++) {
        u8 c = p[i];
        if (c == '"' || c == '\\') bappend(b, &c, 1);
        if (c == '\r' || c == '\n') continue;
        bappend(b, &c, 1);
    }
}

i32 sa_std_multipart_builder_add_field(u64 handle, const u8 *name, u64 nlen, const u8 *value, u64 vlen)
{
    MBuilder *b = get_builder(handle);
    if (!b) return ERR_HANDLE;
    if (b->finished || !name || !value) { loud("builder_add_field", "invalid argument"); return ERR_INVALID; }
    bappend(b, "--", 2); bappend(b, b->boundary, b->blen);
    bappend(b, "\r\nContent-Disposition: form-data; name=\"", 40);
    escape_quoted(b, name, nlen);
    bappend(b, "\"\r\n\r\n", 5);
    bappend(b, value, vlen);
    bappend(b, "\r\n", 2);
    return OK;
}

i32 sa_std_multipart_builder_add_file(u64 handle, const u8 *name, u64 nlen,
                                       const u8 *filename, u64 flen,
                                       const u8 *ctype, u64 clen,
                                       const u8 *data, u64 dlen)
{
    MBuilder *b = get_builder(handle);
    if (!b) return ERR_HANDLE;
    if (b->finished || !name || !filename || !data) { loud("builder_add_file", "invalid argument"); return ERR_INVALID; }
    static const char dflt[] = "application/octet-stream";
    if (!ctype) { ctype = (const u8 *)dflt; clen = slen(dflt); }
    bappend(b, "--", 2); bappend(b, b->boundary, b->blen);
    bappend(b, "\r\nContent-Disposition: form-data; name=\"", 40);
    escape_quoted(b, name, nlen);
    bappend(b, "\"; filename=\"", 13);
    escape_quoted(b, filename, flen);
    bappend(b, "\"\r\nContent-Type: ", 17);
    bappend(b, ctype, clen);
    bappend(b, "\r\n\r\n", 4);
    bappend(b, data, dlen);
    bappend(b, "\r\n", 2);
    return OK;
}

i32 sa_std_multipart_builder_content_type(u64 handle, u8 *out, u64 cap, u64 *out_len)
{
    MBuilder *b = get_builder(handle);
    if (!b) return ERR_HANDLE;
    u8 buf[256];
    u64 n = 0;
    static const char pre[] = "multipart/form-data; boundary=";
    scopy(buf, pre, slen(pre)); n = slen(pre);
    scopy(buf + n, b->boundary, b->blen); n += b->blen;
    return write_out(buf, n, out, cap, out_len);
}

i32 sa_std_multipart_builder_boundary(u64 handle, u8 *out, u64 cap, u64 *out_len)
{
    MBuilder *b = get_builder(handle);
    if (!b) return ERR_HANDLE;
    return write_out(b->boundary, b->blen, out, cap, out_len);
}

i32 sa_std_multipart_builder_finish(u64 handle, u64 *out_handle)
{
    MBuilder *b = get_builder(handle);
    if (!b) return ERR_HANDLE;
    if (!out_handle) { loud("builder_finish", "null out"); return ERR_INVALID; }
    *out_handle = 0;
    if (b->finished) { loud("builder_finish", "already finished"); return ERR_INVALID; }
    b->finished = 1;
    bappend(b, "--", 2);
    bappend(b, b->boundary, b->blen);
    bappend(b, "--\r\n", 4);
    u8 *copy = (u8 *)aalloc(b->n ? b->n : 1);
    if (!copy) return ERR_NOMEM;
    scopy(copy, b->body, b->n);
    u64 h = mbuf_put(copy, b->n);
    if (!h) return ERR_NOMEM;
    *out_handle = h;
    return OK;
}

u8 *sa_std_multipart_buffer_data(u64 handle)
{
    if (handle == 0 || handle >= mbufnext) return (u8 *)0;
    return mbuf[handle].p;
}

u64 sa_std_multipart_buffer_len(u64 handle)
{
    if (handle == 0 || handle >= mbufnext) return 0;
    return mbuf[handle].n;
}

i32 sa_std_multipart_buffer_free(u64 handle)
{
    if (handle == 0 || handle >= mbufnext || !mbuf[handle].p) return ERR_HANDLE;
    mbuf[handle].p = (u8 *)0; mbuf[handle].n = 0;
    return OK;
}

/* ---------------- fs：真 open/read 系统调用 ---------------- */

i32 sa_std_fs_open_write(const u8 *path, u64 path_len, u32 truncate, u64 *out_handle)
{
    if (!out_handle) { loud("sa_std_fs_open_write", "null out"); return ERR_INVALID; }
    *out_handle = 0;
    if (!path || path_len == 0 || path_len > 4096) { loud("sa_std_fs_open_write", "invalid path"); return ERR_INVALID; }
    char *p = astrdup(path, path_len);
    if (!p) return ERR_NOMEM;
    int flags = O_WRONLY | O_CREAT | (truncate ? O_TRUNC : 0);
    long fd = sys4(SYS_openat, AT_FDCWD, (long)p, flags, 0644);
    if (fd < 0) { loud("sa_std_fs_open_write", "open failed"); return (i32)fd; }
    *out_handle = (u64)(fd + 1);
    return OK;
}

i32 sa_std_fs_open_read(const u8 *path, u64 path_len, u64 *out_handle)
{
    if (!out_handle) { loud("sa_std_fs_open_read", "null out"); return ERR_INVALID; }
    *out_handle = 0;
    if (!path || path_len == 0 || path_len > 4096) { loud("sa_std_fs_open_read", "invalid path"); return ERR_INVALID; }
    char *p = astrdup(path, path_len);
    if (!p) return ERR_NOMEM;
    long fd = sys4(SYS_openat, AT_FDCWD, (long)p, O_RDONLY, 0);
    if (fd < 0) { loud("sa_std_fs_open_read", "open failed"); return (i32)fd; }
    *out_handle = (u64)(fd + 1);
    return OK;
}

i32 sa_std_read(u64 handle, u8 *out, u64 cap, u64 *out_read)
{
    if (!out || !out_read) { loud("sa_std_read", "null out"); return ERR_INVALID; }
    *out_read = 0;
    if (handle == 0) { loud("sa_std_read", "bad handle"); return ERR_INVALID; }
    long r = sys3(SYS_read, (long)handle - 1, (long)out, cap);
    if (r < 0) { loud("sa_std_read", "read failed"); return (i32)r; }
    *out_read = (u64)r;
    return OK;
}
