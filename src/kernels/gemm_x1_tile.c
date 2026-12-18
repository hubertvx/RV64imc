#include "kernels.h"
#include "qmac8.h"

/*
 Loop-order comparison on X2 (software only). This is not a fifth configuration.

 The inner loop is exactly X1's (and X2's). Only the loop order differs: the weights are taken in tiles of output
 columns, and every input row uses a tile before the next tile is touched, so each weight is reused M times.
 scripts/blocked_loops.sh runs it.
 */
#ifndef TILE_BYTES
#define TILE_BYTES 16384
#endif

/* all M rows against the `cols` weight rows at `tile`; results go to acc[m * N .. m * N + cols - 1] */
static __attribute__((noipa)) void use_tile(const int8_t *x, const int8_t *tile, const int32_t *bias,
                                               int32_t *acc, int M, int cols, int N, int K)
{
    for (int m = 0; m < M; m++) {
        const int8_t *xr = x + (long)m * K;
        for (int n = 0; n < cols; n++) {
            const int8_t *wr = tile + (long)n * K;
            uint64_t sum = (uint64_t)(int64_t)bias[n];
            for (int k = 0; k < K; k += 8)
                sum += qmac8(load_int8x8(xr + k), load_int8x8(wr + k));
            acc[m * N + n] = (int32_t)sum;
        }
    }
}

void gemm_s8(const int8_t *x, const int8_t *w, const int32_t *bias,
             int32_t *acc, int M, int N, int K)
{
    int nb = TILE_BYTES / K;                     /* output columns per tile */
    if (nb < 1)
        nb = 1;

    for (int n0 = 0; n0 < N; n0 += nb) {
        const int cols = (n0 + nb < N) ? nb : N - n0;
        const int8_t *tile = w + (long)n0 * K;   /* weights of columns n0 .. n0+cols-1 */
        use_tile(x, tile, bias + n0, acc + n0, M, cols, N, K);
    }
}
