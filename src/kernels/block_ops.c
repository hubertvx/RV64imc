#include "block_ops.h"

static inline int8_t sat8(int64_t v)
{
    if (v > 127)
        return 127;
    if (v < -128)
        return -128;
    return (int8_t)v;
}

/* largest r with r * r <= v */
static uint64_t isqrt64(uint64_t v)
{
    uint64_t r = 0, bit = 1ULL << 62;
    while (bit > v)
        bit >>= 2;
    while (bit)
    {
        if (v >= r + bit)
        {
            v -= r + bit;
            r = (r >> 1) + bit;
        }
        else
        {
            r >>= 1;
        }
        bit >>= 2;
    }
    return r;
}

void layernorm_s8(const int8_t *x, int8_t *out, const int32_t *gamma, const int64_t *beta,
                  int tokens, int dim, int32_t sqrt_dim_q16)
{
    for (int t = 0; t < tokens; t++)
    {
        const int8_t *xr = x + (long)t * dim;
        int8_t *o = out + (long)t * dim;

        int64_t sum = 0;
        for (int c = 0; c < dim; c++)
            sum += xr[c];

        /* d = dim * (x - mean) is an exact integer */
        uint64_t ss = 0;
        for (int c = 0; c < dim; c++)
        {
            const int64_t d = (int64_t)dim * xr[c] - sum;
            ss += (uint64_t)(d * d);
        }
        /* one division per token: inv ~ sqrt(dim) / sqrt(ss) */
        const int64_t inv = ss ? (int64_t)(((uint64_t)sqrt_dim_q16 << 24) / isqrt64(ss << 16)) : 0;

        for (int c = 0; c < dim; c++)
        {
            const int64_t d = (int64_t)dim * xr[c] - sum;
            const int64_t z = (d * inv) >> 18;
            o[c] = sat8((gamma[c] * z + beta[c] + (1LL << 29)) >> 30);
        }
    }
}

uint64_t softmax_row_s8(const int32_t *score, int8_t *prob, int n, int32_t mult, int shift, const int8_t *lut)
{
    int32_t max = score[0];
    for (int i = 1; i < n; i++)
        if (score[i] > max)
            max = score[i];

    uint64_t sum = 0;
    const int64_t half = 1LL << (shift - 1);
    for (int i = 0; i < n; i++)
    {
        int64_t index = ((int64_t)(max - score[i]) * mult + half) >> shift;
        if (index > 255)
            index = 255;
        prob[i] = lut[index];
        sum += (uint64_t)lut[index];
    }
    return sum;
}

void attn_norm_row_s8(const int32_t *acc, int8_t *out, int n, uint64_t row_sum, int32_t ratio_q20)
{
    const int64_t mult = (int64_t)(((uint64_t)ratio_q20 << 16) / row_sum); /* one division per row */
    for (int i = 0; i < n; i++)
        out[i] = sat8((acc[i] * mult + (1LL << 35)) >> 36);
}

void gelu_s8(const int8_t *x, int8_t *out, const int8_t *lut, long n)
{
    for (long i = 0; i < n; i++)
        out[i] = lut[x[i] + 128];
}

void add_s8(const int8_t *a, const int8_t *b, int8_t *out, int32_t ka, int32_t kb, long n)
{
    for (long i = 0; i < n; i++)
        out[i] = sat8(((int64_t)a[i] * ka + (int64_t)b[i] * kb + (1LL << 19)) >> 20);
}
