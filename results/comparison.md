### Headline: b0 vs b1, x1, x2

| metric                        |            b0 |            b1 |            x1 |            x2 |    b1 vs b0 |    x1 vs b0 |    x2 vs b0 |
|:------------------------------|--------------:|--------------:|--------------:|--------------:|------------:|------------:|------------:|
| GEMM retired instructions     | 7,561,160,989 | 4,739,676,953 |   977,696,705 |   977,696,705 | 1.60x fewer | 7.73x fewer | 7.73x fewer |
| GEMM instructions per MAC     |         7.035 |         4.410 |         0.910 |         0.910 |             |             |             |
| MACs per retired instruction  |        0.1422 |        0.2268 |        1.0994 |        1.0994 |  1.59x more |  7.73x more |  7.73x more |
| Total, GEMM + requantization  | 7,683,526,981 | 4,862,042,945 | 1,100,062,697 | 1,010,972,376 | 1.58x fewer | 6.98x fewer | 7.60x fewer |
| Requantization share of total |          1.6% |          2.5% |         11.1% |          3.3% |             |             |             |

### Retired instructions per kernel (work item = MAC for gemm_s8, output element for requant)

| kernel  | config | retired instr | reduction | instr/work | MAC/instr | code bytes |
|:--------|:-------|--------------:|----------:|-----------:|----------:|-----------:|
| gemm_s8 | b0     | 7,561,160,989 |     1.00x |      7.035 |    0.1422 |        226 |
| gemm_s8 | b1     | 4,739,676,953 |     1.60x |      4.410 |    0.2268 |        362 |
| gemm_s8 | x1     |   977,696,705 |     7.73x |      0.910 |    1.0994 |        220 |
| gemm_s8 | x2     |   977,696,705 |     7.73x |      0.910 |    1.0994 |        220 |
| requant | b0     |   122,365,992 |     1.00x |     29.674 |         - |        224 |
| requant | b1     |   122,365,992 |     1.00x |     29.674 |         - |        224 |
| requant | x1     |   122,365,992 |     1.00x |     29.674 |         - |        224 |
| requant | x2     |    33,275,671 |     3.68x |      8.070 |         - |        184 |

### Instruction mix per work item (traced on the 2-layer sample)

| kernel  | config |   load |  store | multiply | branch/jump | other ALU | custom (qmac8) | load+store |
|:--------|:-------|-------:|-------:|---------:|------------:|----------:|---------------:|-----------:|
| gemm_s8 | b0     | 2.0052 | 0.0052 |   1.0000 |      1.0104 |    3.0261 |         0.0000 |     2.0104 |
| gemm_s8 | b1     | 2.0052 | 0.0052 |   1.0000 |      0.1354 |    1.2761 |         0.0000 |     2.0104 |
| gemm_s8 | x1     | 0.2552 | 0.0052 |   0.0000 |      0.1354 |    0.4011 |         0.1250 |     0.2604 |
| gemm_s8 | x2     | 0.2552 | 0.0052 |   0.0000 |      0.1354 |    0.4011 |         0.1250 |     0.2604 |
| requant | b0     | 3.0001 | 1.0001 |   1.0000 |      4.0015 |   20.6444 |         0.0000 |     4.0001 |
| requant | b1     | 3.0001 | 1.0001 |   1.0000 |      4.0015 |   20.6444 |         0.0000 |     4.0001 |
| requant | x1     | 3.0001 | 1.0001 |   1.0000 |      4.0015 |   20.6444 |         0.0000 |     4.0001 |
| requant | x2     | 2.0102 | 1.0051 |   0.0000 |      1.0066 |    3.0375 |         1.0000 |     3.0153 |

### GEMM instruction mix (share of the kernel's instructions, traced on the 2-layer sample)

| config |  load | store | multiply | branch/jump | other ALU | custom (qmac8) |
|:-------|------:|------:|---------:|------------:|----------:|---------------:|
| b0     | 28.5% |  0.1% |    14.2% |       14.3% |     42.9% |           0.0% |
| b1     | 45.3% |  0.1% |    22.6% |        3.1% |     28.9% |           0.0% |
| x1     | 27.7% |  0.6% |     0.0% |       14.7% |     43.5% |          13.6% |
| x2     | 27.7% |  0.6% |     0.0% |       14.7% |     43.5% |          13.6% |

### Total over the 50 weight layers (GEMM + requantization)

| config |    GEMM instr | requant instr |   total instr | reduction vs b0 | requant share | program .text B |
|:-------|--------------:|--------------:|--------------:|----------------:|--------------:|----------------:|
| b0     | 7,561,160,989 |   122,365,992 | 7,683,526,981 |           1.00x |          1.6% |           1,386 |
| b1     | 4,739,676,953 |   122,365,992 | 4,862,042,945 |           1.58x |          2.5% |           1,522 |
| x1     |   977,696,705 |   122,365,992 | 1,100,062,697 |           6.98x |         11.1% |           1,380 |
| x2     |   977,696,705 |    33,275,671 | 1,010,972,376 |           7.60x |          3.3% |           1,340 |

### Per operator (retired instructions, GEMM + requantization)

| operator         | layers | MAC share |      instr b0 |      instr b1 |    instr x1 |    instr x2 | reduction b1 | reduction x1 | reduction x2 |
|:-----------------|-------:|----------:|--------------:|--------------:|------------:|------------:|-------------:|-------------:|-------------:|
| mlp_fc1          |     12 |     32.4% | 2,510,681,945 | 1,595,643,905 | 375,592,817 | 336,003,756 |        1.57x |        6.68x |        7.47x |
| attn_qkv         |     12 |     24.3% | 1,882,539,948 | 1,196,261,460 | 281,223,108 | 252,013,740 |        1.57x |        6.69x |        7.47x |
| patch_embed_proj |      1 |      2.7% |   203,763,207 |   127,897,109 |  26,742,281 |  25,933,799 |        1.59x |        7.62x |        7.86x |
| attn_proj        |     12 |      8.1% |   627,542,815 |   398,783,431 |  93,770,551 |  84,033,708 |        1.57x |        6.69x |        7.47x |
| mlp_fc2          |     12 |     32.4% | 2,457,616,434 | 1,542,578,394 | 322,527,306 | 312,793,260 |        1.59x |        7.62x |        7.86x |
| head             |      1 |      0.0% |     1,382,632 |       878,646 |     206,634 |     194,113 |        1.57x |        6.69x |        7.12x |

### Check against other configuration - B0 (dynamic instructions for a major GEMM/FC kernel)

* b1: GEMM kernel 1.60x fewer instructions; every operator 1.57x to 1.59x fewer
* x1: GEMM kernel 7.73x fewer instructions; every operator 6.68x to 7.62x fewer
* x2: GEMM kernel 7.73x fewer instructions; every operator 7.12x to 7.86x fewer

