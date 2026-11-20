/*
 Small kernel benchmark for CV-Wally RTL simulation
 */
#include "runtime.h"
#include "model.h"
#include "../kernels/kernels.h"

#ifndef BENCH_M
#define BENCH_M 4
#endif
#define MAX_N 1000

static int32_t acc[BENCH_M * MAX_N] __attribute__((aligned(8)));
static int8_t out[BENCH_M * MAX_N] __attribute__((aligned(8)));

#define CSRR(name) ({ uint64_t v_; __asm__ volatile("csrr %0, " #name : "=r"(v_)); v_; })
#define EVENTS(X) X(11) X(12) X(13) X(14) X(15) X(16) X(17) X(18) X(6)
enum
{
    CYC,
    INS,
#define E(i) EV##i,
    EVENTS(E)
#undef E
    NCNT
};
static const char *const names[NCNT] = {"CYCLES", "INSTRET", "LOAD_STALL", "STORE_STALL", "DC_ACCESS", "DC_MISS",
                                        "DC_STALL_CYC", "IC_ACCESS", "IC_MISS", "IC_STALL_CYC", "BP_WRONG"};

static inline void snap(uint64_t *c)
{
    c[CYC] = CSRR(mcycle);
    c[INS] = CSRR(minstret);
#define E(i) c[EV##i] = CSRR(mhpmcounter##i);
    EVENTS(E)
#undef E
}

static void report(const char *tag, const uint64_t *a, const uint64_t *b)
{
    rt_puts("-- ");
    rt_puts(tag);
    rt_putc('\n');
    for (int i = 0; i < NCNT; i++)
        rt_report(names[i], b[i] - a[i]);
}

int main(void)
{
    int failed = 0;
    /* CV-Wally counts an event only when mhpmevent register is non-zero */
#define E(i) __asm__ volatile("csrw mhpmevent" #i ", %0" : : "r"(1UL));
    EVENTS(E)
#undef E

    for (int v = 0; v < NUM_VECTORS; v++)
    {
        const vector_t *t = &vectors[v];
        const layer_t *l = &layers[t->layer];
        const int N = l->N, K = l->K, M = BENCH_M;
        const int8_t *w = (const int8_t *)(weights_blob + l->w_off);
        const int32_t *bias = (const int32_t *)(weights_blob + l->b_off);
        const int32_t *mult = (const int32_t *)(weights_blob + l->m_off);
        const int32_t *shift = (const int32_t *)(weights_blob + l->s_off);
        const int8_t *x = (const int8_t *)(vectors_blob + t->x_off);
        const int32_t *acc_expected = (const int32_t *)(vectors_blob + t->acc_off);
        const int8_t *out_expected = (const int8_t *)(vectors_blob + t->out_off);
        uint64_t c0[NCNT], c1[NCNT], c2[NCNT];

        snap(c0);
        gemm_s8(x, w, bias, acc, M, N, K);
        snap(c1);
        requant(acc, mult, shift, out, M, N);
        snap(c2);

        uint64_t bad = 0;
        for (int i = 0; i < M * N; i++)
            bad += (acc[i] != acc_expected[i]) + (out[i] != out_expected[i]);
        failed |= (bad != 0);

        rt_puts("== ");
        rt_puts(t->name);
        rt_putc('\n');
        rt_report("M", M);
        rt_report("MACS", (uint64_t)M * N * K);
        rt_report("MISMATCH", bad);
        report("gemm", c0, c1);
        report("requant", c1, c2);
    }
    rt_puts(failed ? "FAIL\n" : "PASS\n");
    return failed;
}
