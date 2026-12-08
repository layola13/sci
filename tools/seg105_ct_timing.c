/* SEG105 timing smoke check (amended contract).
 *
 * Models the exact emitted ct_eq body shape from sa_std/crypto/ct.sa:
 *   for i in 0..n: acc |= a[i] ^ b[i];  return acc == 0;
 * i.e. xor-accumulate + one final test, with the only branch on the public
 * index. Two input classes (equal vs differing first byte), 1e6 samples each
 * after warm-up. Welch t-test: |t| <= 4.5 is the acceptance bound.
 *
 * Also times the two ct_select shapes (cmovne vs mask arithmetic) with equal
 * vs secret-dependent selectors, so the amendment's "cmov failure falls back
 * to mask arithmetic" rule has numbers to act on.
 *
 * IMPORTANT: this container is NOT bare metal. The amended contract says
 * verdicts are bare-metal only; these numbers are reported as measured, with
 * no constant-time verdict claimed from them.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define N 32
#define SAMPLES 1000000
#define WARMUP 10000

static inline uint64_t rdtsc_serialized(void) {
    unsigned lo, hi;
    __asm__ __volatile__("lfence\n\trdtsc\n\tlfence" : "=a"(lo), "=d"(hi));
    return ((uint64_t)hi << 32) | lo;
}

/* Emitted ct_eq shape. */
static volatile uint64_t sink_eq;
static uint64_t ct_eq_shape(const volatile uint8_t *a, const volatile uint8_t *b, int n) {
    uint64_t acc = 0;
    for (int i = 0; i < n; ++i) acc |= (uint64_t)(a[i] ^ b[i]);
    return (acc == 0);
}

/* Emitted ct_select shapes. */
static volatile uint64_t sink_sel;
static uint64_t sel_cmov(uint64_t cond, uint64_t a, uint64_t b) {
    uint64_t r = a;
    __asm__ __volatile__("testq %[c], %[c]\n\tcmovne %[b], %[r]"
                         : [r] "+r"(r)
                         : [c] "r"(cond), [b] "r"(b)
                         : "cc");
    return r;
}
static uint64_t sel_mask(uint64_t cond, uint64_t a, uint64_t b) {
    uint64_t m = -(uint64_t)(cond != 0);
    return (m & b) | (~m & a);
}

typedef struct { double mean, var; uint64_t n; } stats_t;

static stats_t measure_eq(int differ_first_byte) {
    volatile uint8_t a[N], b[N];
    for (int i = 0; i < N; ++i) { a[i] = (uint8_t)(i * 7 + 1); b[i] = a[i]; }
    if (differ_first_byte) b[0] ^= 1;
    for (int i = 0; i < WARMUP; ++i) sink_eq = ct_eq_shape(a, b, N);
    double sum = 0.0, sum2 = 0.0;
    for (uint64_t i = 0; i < SAMPLES; ++i) {
        uint64_t t0 = rdtsc_serialized();
        sink_eq = ct_eq_shape(a, b, N);
        uint64_t t1 = rdtsc_serialized();
        double d = (double)(t1 - t0);
        sum += d; sum2 += d * d;
    }
    stats_t s;
    s.n = SAMPLES;
    s.mean = sum / SAMPLES;
    s.var = (sum2 - sum * sum / SAMPLES) / (SAMPLES - 1);
    return s;
}

static stats_t measure_sel(int cmov, int secret_selector) {
    volatile uint64_t a = 11, b = 29;
    for (int i = 0; i < WARMUP; ++i)
        sink_sel = cmov ? sel_cmov((uint64_t)(i & 1), a, b) : sel_mask((uint64_t)(i & 1), a, b);
    double sum = 0.0, sum2 = 0.0;
    for (uint64_t i = 0; i < SAMPLES; ++i) {
        uint64_t cond = secret_selector ? (uint64_t)(i & 1) : 0;
        uint64_t t0 = rdtsc_serialized();
        sink_sel = cmov ? sel_cmov(cond, a, b) : sel_mask(cond, a, b);
        uint64_t t1 = rdtsc_serialized();
        double d = (double)(t1 - t0);
        sum += d; sum2 += d * d;
    }
    stats_t s;
    s.n = SAMPLES;
    s.mean = sum / SAMPLES;
    s.var = (sum2 - sum * sum / SAMPLES) / (SAMPLES - 1);
    return s;
}

static double welch_t(stats_t x, stats_t y) {
    double se2 = x.var / x.n + y.var / y.n;
    if (se2 <= 0.0) return 0.0;
    return (x.mean - y.mean) / sqrt(se2);
}

int main(void) {
    stats_t eq_equal = measure_eq(0);
    stats_t eq_diff = measure_eq(1);
    stats_t cmov_fixed = measure_sel(1, 0);
    stats_t cmov_secret = measure_sel(1, 1);
    stats_t mask_fixed = measure_sel(0, 0);
    stats_t mask_secret = measure_sel(0, 1);
    double t_eq = welch_t(eq_equal, eq_diff);
    double t_cmov = welch_t(cmov_fixed, cmov_secret);
    double t_mask = welch_t(mask_fixed, mask_secret);
    printf("{\"samples_per_class\":%d,\"warmup\":%d,\"bytes\":%d,\n", SAMPLES, WARMUP, N);
    printf(" \"ct_eq\":{\"equal\":{\"mean\":%.4f,\"var\":%.4f},\"diff\":{\"mean\":%.4f,\"var\":%.4f},\"t\":%.4f,\"pass\":%s},\n",
           eq_equal.mean, eq_equal.var, eq_diff.mean, eq_diff.var, t_eq,
           (t_eq >= -4.5 && t_eq <= 4.5) ? "true" : "false");
    printf(" \"ct_select\":{\"cmov\":{\"fixed\":%.4f,\"secret\":%.4f,\"t\":%.4f,\"pass\":%s},\"mask\":{\"fixed\":%.4f,\"secret\":%.4f,\"t\":%.4f,\"pass\":%s}},\n",
           cmov_fixed.mean, cmov_secret.mean, t_cmov,
           (t_cmov >= -4.5 && t_cmov <= 4.5) ? "true" : "false",
           mask_fixed.mean, mask_secret.mean, t_mask,
           (t_mask >= -4.5 && t_mask <= 4.5) ? "true" : "false");
    printf(" \"environment\":\"container (not bare metal); no verdict claimed\"}\n");
    return 0;
}
