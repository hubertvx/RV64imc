#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "block.h"
#include "block_ops.h"
#include "kernels.h"

static uint8_t *blob;
#define AT(type, name) ((const type *)(blob + OFF_##name))

static int failed;
static void compare(const char *what, const int8_t *got, const int8_t *want, long n)
{
    long bad = 0;
    for (long i = 0; i < n; i++)
        bad += (got[i] != want[i]);
    printf("%-28s %8ld values, %ld mismatches\n", what, n, bad);
    failed |= (bad != 0);
}

static int8_t out[TOKENS * HIDDEN], q[TOKENS * HEAD_DIM], k[TOKENS * HEAD_DIM], vt[HEAD_DIM * PAD_TOKENS];
static int8_t prob[TOKENS * PAD_TOKENS], attn[TOKENS * DIM];
static int32_t acc[TOKENS * TOKENS], zero[TOKENS];

int main(int argc, char **argv)
{
    FILE *f = fopen(argc > 1 ? argv[1] : "build/gen_block/block.bin", "rb");
    if (!f)
    {
        puts("cannot open block.bin: run scripts/export_block.py first");
        return 1;
    }
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    blob = malloc(size);
    if (fread(blob, 1, size, f) != (size_t)size)
        return 1;
    fclose(f);

    layernorm_s8(AT(int8_t, X), out, AT(int32_t, LN1_GAMMA), AT(int64_t, LN1_BETA), TOKENS, DIM, SQRTC_Q16);
    compare("LayerNorm 1", out, AT(int8_t, EXP_LN1), (long)TOKENS * DIM);
    layernorm_s8(AT(int8_t, EXP_ADD1), out, AT(int32_t, LN2_GAMMA), AT(int64_t, LN2_BETA), TOKENS, DIM, SQRTC_Q16);
    compare("LayerNorm 2", out, AT(int8_t, EXP_LN2), (long)TOKENS * DIM);

    /* attention: split the heads, Q x K^T, softmax, probabilities x V, scaling */
    const int8_t *qkv = AT(int8_t, EXP_QKV);
    for (int h = 0; h < HEADS; h++)
    {
        for (int t = 0; t < TOKENS; t++)
            for (int d = 0; d < HEAD_DIM; d++)
            {
                const int8_t *row = qkv + (long)t * 3 * DIM + h * HEAD_DIM;
                q[t * HEAD_DIM + d] = row[d];
                k[t * HEAD_DIM + d] = row[DIM + d];
                vt[d * PAD_TOKENS + t] = row[2 * DIM + d];
            }
        static uint64_t sum[TOKENS];
        gemm_s8(q, k, zero, acc, TOKENS, TOKENS, HEAD_DIM);
        for (int t = 0; t < TOKENS; t++)
            sum[t] = softmax_row_s8(acc + (long)t * TOKENS, prob + (long)t * PAD_TOKENS, TOKENS,
                                    SOFTMAX_MULT, SOFTMAX_SHIFT, AT(int8_t, EXP_LUT));
        gemm_s8(prob, vt, zero, acc, TOKENS, HEAD_DIM, PAD_TOKENS);
        for (int t = 0; t < TOKENS; t++)
            attn_norm_row_s8(acc + (long)t * HEAD_DIM, attn + (long)t * DIM + h * HEAD_DIM, HEAD_DIM, sum[t],
                             ATTN_RATIO_Q20);
    }
    compare("attention (softmax, scale)", attn, AT(int8_t, EXP_ATTN), (long)TOKENS * DIM);

    gelu_s8(AT(int8_t, EXP_FC1), out, AT(int8_t, GELU_LUT), (long)TOKENS * HIDDEN);
    compare("GELU", out, AT(int8_t, EXP_GELU), (long)TOKENS * HIDDEN);
    add_s8(AT(int8_t, X), AT(int8_t, EXP_PROJ), out, ADD1_KA, ADD1_KB, (long)TOKENS * DIM);
    compare("residual add 1", out, AT(int8_t, EXP_ADD1), (long)TOKENS * DIM);
    add_s8(AT(int8_t, EXP_ADD1), AT(int8_t, EXP_FC2), out, ADD2_KA, ADD2_KB, (long)TOKENS * DIM);
    compare("residual add 2", out, AT(int8_t, EXP_OUT), (long)TOKENS * DIM);

    puts(failed ? "FAIL" : "PASS");
    return failed;
}
