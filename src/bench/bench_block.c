/*
 complete DeiT-Tiny Transformer block (block 0), integer only, on Spike or CVw
 */
#include "runtime.h"
#include "block.h"
#include "block_ops.h"
#include "kernels.h"

extern const uint8_t block_blob[];
#define AT(type, name) ((const type *)(block_blob + OFF_##name))

#define A8 __attribute__((aligned(8)))
static int32_t acc[TOKENS * HIDDEN] A8;
static int8_t b_ln1[TOKENS * DIM] A8, b_qkv[TOKENS * 3 * DIM] A8, b_attn[TOKENS * DIM] A8, b_proj[TOKENS * DIM] A8;
static int8_t b_add1[TOKENS * DIM] A8, b_ln2[TOKENS * DIM] A8, b_fc1[TOKENS * HIDDEN] A8, b_gelu[TOKENS * HIDDEN] A8;
static int8_t b_fc2[TOKENS * DIM] A8, b_out[TOKENS * DIM] A8;
static int8_t q[TOKENS * HEAD_DIM] A8, k[TOKENS * HEAD_DIM] A8, vt[HEAD_DIM * PAD_TOKENS] A8;
static int8_t prob[TOKENS * PAD_TOKENS] A8;
static uint64_t row_sum[TOKENS];
static int32_t no_bias[TOKENS];

#define OPERATORS(X) X(layernorm) X(fc_matmul) X(requant) X(attn_reorder) X(attn_matmul) X(softmax) \
    X(attn_norm) X(gelu) X(residual_add)
enum
{
#define E(n) OP_##n,
    OPERATORS(E)
#undef E
    NOPS
};
static const char *const op_name[NOPS] = {
#define E(n) #n,
    OPERATORS(E)
#undef E
};
static uint64_t instret[NOPS], cycles[NOPS], last_i, last_c;

static inline uint64_t rt_cycle(void)
{
    uint64_t x;
    __asm__ volatile("csrr %0, mcycle" : "=r"(x));
    return x;
}
static inline void mark(void)
{
    __asm__ volatile("" : : : "memory");
    last_c = rt_cycle();
    last_i = rt_instret();
}
static inline void charge(int op)
{
    __asm__ volatile("" : : : "memory");
    const uint64_t c = rt_cycle(), i = rt_instret();
    cycles[op] += c - last_c;
    instret[op] += i - last_i;
    mark();
}

static void fc(const int8_t *x, int8_t *out, const int8_t *w, const int32_t *bias, const int32_t *mult,
               const int32_t *shift, int n, int in_dim)
{
    gemm_s8(x, w, bias, acc, TOKENS, n, in_dim);
    charge(OP_fc_matmul);
    requant(acc, mult, shift, out, TOKENS, n);
    charge(OP_requant);
}
#define FC(x, out, NAME, n, in_dim) fc(x, out, AT(int8_t, NAME##_W), AT(int32_t, NAME##_B), \
                                       AT(int32_t, NAME##_MULT), AT(int32_t, NAME##_SHIFT), n, in_dim)

static void attention(void)
{
    for (int h = 0; h < HEADS; h++)
    {
        for (int t = 0; t < TOKENS; t++)
        {
            const int8_t *row = b_qkv + (long)t * 3 * DIM + h * HEAD_DIM;
            for (int d = 0; d < HEAD_DIM; d++)
            {
                q[t * HEAD_DIM + d] = row[d];
                k[t * HEAD_DIM + d] = row[DIM + d];
                vt[d * PAD_TOKENS + t] = row[2 * DIM + d];
            }
        }
        charge(OP_attn_reorder);

        gemm_s8(q, k, no_bias, acc, TOKENS, TOKENS, HEAD_DIM); /* scores = q x k^T */
        charge(OP_attn_matmul);

        for (int t = 0; t < TOKENS; t++)
            row_sum[t] = softmax_row_s8(acc + (long)t * TOKENS, prob + (long)t * PAD_TOKENS, TOKENS,
                                        SOFTMAX_MULT, SOFTMAX_SHIFT, AT(int8_t, EXP_LUT));
        charge(OP_softmax);

        gemm_s8(prob, vt, no_bias, acc, TOKENS, HEAD_DIM, PAD_TOKENS); /* probs x v */
        charge(OP_attn_matmul);

        for (int t = 0; t < TOKENS; t++)
            attn_norm_row_s8(acc + (long)t * HEAD_DIM, b_attn + (long)t * DIM + h * HEAD_DIM, HEAD_DIM,
                             row_sum[t], ATTN_RATIO_Q20);
        charge(OP_attn_norm);
    }
}

static int failed;
static void compare(const char *stage, const int8_t *got, const int8_t *want, long n)
{
    long bad = 0;
    for (long i = 0; i < n; i++)
        bad += (got[i] != want[i]);
    rt_puts("CHECK ");
    rt_puts(stage);
    rt_report(" mismatches", (uint64_t)bad);
    failed |= (bad != 0);
}

int main(void)
{
    const int8_t *x = AT(int8_t, X);

    mark();
    layernorm_s8(x, b_ln1, AT(int32_t, LN1_GAMMA), AT(int64_t, LN1_BETA), TOKENS, DIM, SQRTC_Q16);
    charge(OP_layernorm);
    FC(b_ln1, b_qkv, ATTN_QKV, 3 * DIM, DIM);
    attention();
    FC(b_attn, b_proj, ATTN_PROJ, DIM, DIM);
    add_s8(x, b_proj, b_add1, ADD1_KA, ADD1_KB, (long)TOKENS * DIM);
    charge(OP_residual_add);
    layernorm_s8(b_add1, b_ln2, AT(int32_t, LN2_GAMMA), AT(int64_t, LN2_BETA), TOKENS, DIM, SQRTC_Q16);
    charge(OP_layernorm);
    FC(b_ln2, b_fc1, MLP_FC1, HIDDEN, DIM);
    gelu_s8(b_fc1, b_gelu, AT(int8_t, GELU_LUT), (long)TOKENS * HIDDEN);
    charge(OP_gelu);
    FC(b_gelu, b_fc2, MLP_FC2, DIM, HIDDEN);
    add_s8(b_add1, b_fc2, b_out, ADD2_KA, ADD2_KB, (long)TOKENS * DIM);
    charge(OP_residual_add);

    uint64_t total_i = 0, total_c = 0;
    for (int i = 0; i < NOPS; i++)
    {
        rt_puts("OP ");
        rt_puts(op_name[i]);
        rt_report(" INSTRET", instret[i]);
        rt_puts("OP ");
        rt_puts(op_name[i]);
        rt_report(" CYCLES", cycles[i]);
        total_i += instret[i];
        total_c += cycles[i];
    }
    rt_report("BLOCK_INSTRET", total_i);
    rt_report("BLOCK_CYCLES", total_c);

    compare("ln1", b_ln1, AT(int8_t, EXP_LN1), (long)TOKENS * DIM);
    compare("qkv", b_qkv, AT(int8_t, EXP_QKV), (long)TOKENS * 3 * DIM);
    compare("attn", b_attn, AT(int8_t, EXP_ATTN), (long)TOKENS * DIM);
    compare("proj", b_proj, AT(int8_t, EXP_PROJ), (long)TOKENS * DIM);
    compare("add1", b_add1, AT(int8_t, EXP_ADD1), (long)TOKENS * DIM);
    compare("ln2", b_ln2, AT(int8_t, EXP_LN2), (long)TOKENS * DIM);
    compare("fc1", b_fc1, AT(int8_t, EXP_FC1), (long)TOKENS * HIDDEN);
    compare("gelu", b_gelu, AT(int8_t, EXP_GELU), (long)TOKENS * HIDDEN);
    compare("fc2", b_fc2, AT(int8_t, EXP_FC2), (long)TOKENS * DIM);
    compare("out", b_out, AT(int8_t, EXP_OUT), (long)TOKENS * DIM);
    rt_puts(failed ? "FAIL\n" : "PASS\n");
    return failed;
}
