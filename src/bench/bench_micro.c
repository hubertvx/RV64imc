/*
 Microbenchmark for CV-Wally (mcycle equals the instruction count).

 A small matrix multiply (M=8, N=16, K=192: 4.6 KB of operands, all in the D-cache) is run once to warm the caches
 and then measured, so it shows the peak speed of a kernel without cache misses.
 It links the same gemm_s8 and requant as the layer benchmark, so the configuration is chosen by which kernel files are linked.
 */
#include "runtime.h"
#include "../kernels/kernels.h"

#define M 8
#define N 16
#define K 192

static int8_t x[M * K] __attribute__((aligned(8))), w[N * K] __attribute__((aligned(8)));
static int32_t bias[N], mult[N], shift[N], acc[M * N] __attribute__((aligned(8)));
static int8_t out[M * N] __attribute__((aligned(8)));

static inline uint64_t rt_cycle(void)
{
    uint64_t v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

int main(void)
{
    uint64_t seed = 0x9E3779B97F4A7C15ULL;
    for (int i = 0; i < N * K; i++)
    {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        w[i] = (int8_t)seed;
        if (i < M * K)
            x[i] = (int8_t)(seed >> 8);
    }
    for (int n = 0; n < N; n++)
    {
        bias[n] = n;
        mult[n] = 1 << 30;
        shift[n] = 8;
    }

    gemm_s8(x, w, bias, acc, M, N, K);
    requant(acc, mult, shift, out, M, N);
    uint64_t c0 = rt_cycle();
    gemm_s8(x, w, bias, acc, M, N, K);
    uint64_t c1 = rt_cycle();
    requant(acc, mult, shift, out, M, N);
    uint64_t c2 = rt_cycle();

    int bad = 0; /* plain scalar  */
    for (int m = 0; m < M; m++)
        for (int n = 0; n < N; n++)
        {
            int32_t s = bias[n];
            for (int k = 0; k < K; k++)
                s += (int32_t)x[m * K + k] * w[n * K + k];
            bad += (s != acc[m * N + n]);
        }

    rt_report("MACS", (uint64_t)M * N * K);
    rt_report("GEMM_CYCLES", c1 - c0);
    rt_report("OUTPUTS", (uint64_t)M * N);
    rt_report("REQUANT_CYCLES", c2 - c1);
    rt_report("MISMATCH", bad);

#ifdef HAS_QMAC8
    /* qmac8 latency and throughput: 64 where each one reads the result of the one before (as rs1), against 64 that read
       only the constant operand and write two registers in turn. The second pass is measured, with the code already
       in the I-cache. */
    uint64_t ones = 0x0101010101010101ULL, s0 = 0, s1 = 0, t0, t1, t2;
    for (int rep = 0; rep < 2; rep++) {
        s0 = ones;                    /* the sum of its 8 lanes is 8, and of the lanes of 8 it is 8 again */
        s1 = 0;
        /* aligned, so no 4-byte instruction straddles a cache line and adds fetch stalls */
        __asm__ volatile(".balign 64\n"
                         "csrr %0, mcycle\n"
                         ".rept 64\n .insn r 0x0b, 0, 0, %3, %3, %4\n .endr\n"
                         "csrr %1, mcycle\n"
                         ".rept 32\n .insn r 0x0b, 0, 0, %3, %4, %4\n .insn r 0x0b, 0, 0, %5, %4, %4\n .endr\n"
                         "csrr %2, mcycle\n"
                         : "=&r"(t0), "=&r"(t1), "=&r"(t2), "+&r"(s0), "+&r"(ones), "+&r"(s1));
    }
    rt_report("QMAC8_DEPENDENT_64_CYCLES", t1 - t0);
    rt_report("QMAC8_INDEPENDENT_64_CYCLES", t2 - t1);
    bad += (s0 != 8) + (s1 != 8);
#endif
    rt_puts(bad ? "FAIL\n" : "PASS\n");
    return bad != 0;
}
