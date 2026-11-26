#ifndef BLOCK_OPS_H
#define BLOCK_OPS_H

#include <stdint.h>

/* per token: mean and standard deviation over `dim` channels, then per-channel scale and offset */
void layernorm_s8(const int8_t *x, int8_t *out, const int32_t *gamma, const int64_t *beta,
                  int tokens, int dim, int32_t sqrt_dim_q16);

/* one row of attention scores -> int8 probabilities relative to the row maximum (0..127); returns their sum */
uint64_t softmax_row_s8(const int32_t *score, int8_t *prob, int n, int32_t mult, int shift, const int8_t *lut);

/* acc / (sum of the row's probabilities) * scale ratio, saturated to int8 */
void attn_norm_row_s8(const int32_t *acc, int8_t *out, int n, uint64_t row_sum, int32_t ratio_q20);

void gelu_s8(const int8_t *x, int8_t *out, const int8_t *lut, long n);

/* out = a * ka + b * kb  (Q20), rounded and saturated */
void add_s8(const int8_t *a, const int8_t *b, int8_t *out, int32_t ka, int32_t kb, long n);

#endif
