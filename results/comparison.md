### Headline: b0 vs b1, x1, x2

| metric                        |            b0 |            b1 |          x1 |          x2 |    b1 vs b0 |    x1 vs b0 |    x2 vs b0 |
|:------------------------------|--------------:|--------------:|------------:|------------:|------------:|------------:|------------:|
| GEMM retired instructions     | 7,561,160,989 | 4,739,676,953 | 843,340,289 | 843,340,289 | 1.60x fewer | 8.97x fewer | 8.97x fewer |
| GEMM instructions per MAC     |         7.035 |         4.410 |       0.785 |       0.785 |             |             |             |
| MACs per retired instruction  |        0.1422 |        0.2268 |      1.2745 |      1.2745 |  1.59x more |  8.96x more |  8.96x more |
| Total, GEMM + requantization  | 7,683,526,981 | 4,862,042,945 | 965,706,281 | 876,615,960 | 1.58x fewer | 7.96x fewer | 8.76x fewer |
| Requantization share of total |          1.6% |          2.5% |       12.7% |        3.8% |             |             |             |

### Retired instructions per kernel (work item = MAC for gemm_s8, output element for requant)

| kernel  | config | retired instr | reduction | instr/work | MAC/instr | code bytes |
|:--------|:-------|--------------:|----------:|-----------:|----------:|-----------:|
| gemm_s8 | b0     | 7,561,160,989 |     1.00x |      7.035 |    0.1422 |        226 |
| gemm_s8 | b1     | 4,739,676,953 |     1.60x |      4.410 |    0.2268 |        362 |
| gemm_s8 | x1     |   843,340,289 |     8.97x |      0.785 |    1.2745 |        220 |
| gemm_s8 | x2     |   843,340,289 |     8.97x |      0.785 |    1.2745 |        220 |
| requant | b0     |   122,365,992 |     1.00x |     29.674 |         - |        224 |
| requant | b1     |   122,365,992 |     1.00x |     29.674 |         - |        224 |
| requant | x1     |   122,365,992 |     1.00x |     29.674 |         - |        224 |
| requant | x2     |    33,275,671 |     3.68x |      8.070 |         - |        184 |

### Instruction mix per work item (traced on the 2-layer sample)

| kernel  | config |   load |  store | multiply | branch/jump | other ALU | custom (qmac8) | load+store |
|:--------|:-------|-------:|-------:|---------:|------------:|----------:|---------------:|-----------:|
| gemm_s8 | b0     | 2.0052 | 0.0052 |   1.0000 |      1.0104 |    3.0261 |         0.0000 |     2.0104 |
| gemm_s8 | b1     | 2.0052 | 0.0052 |   1.0000 |      0.1354 |    1.2761 |         0.0000 |     2.0104 |
| gemm_s8 | x1     | 0.2552 | 0.0052 |   0.0000 |      0.1354 |    0.2761 |         0.1250 |     0.2604 |
| gemm_s8 | x2     | 0.2552 | 0.0052 |   0.0000 |      0.1354 |    0.2761 |         0.1250 |     0.2604 |
| requant | b0     | 3.0001 | 1.0001 |   1.0000 |      4.0015 |   20.6444 |         0.0000 |     4.0001 |
| requant | b1     | 3.0001 | 1.0001 |   1.0000 |      4.0015 |   20.6444 |         0.0000 |     4.0001 |
| requant | x1     | 3.0001 | 1.0001 |   1.0000 |      4.0015 |   20.6444 |         0.0000 |     4.0001 |
| requant | x2     | 2.0102 | 1.0051 |   0.0000 |      1.0066 |    3.0375 |         1.0000 |     3.0153 |

### GEMM instruction mix (share of the kernel's instructions, traced on the 2-layer sample)

| config |  load | store | multiply | branch/jump | other ALU | custom (qmac8) |
|:-------|------:|------:|---------:|------------:|----------:|---------------:|
| b0     | 28.5% |  0.1% |    14.2% |       14.3% |     42.9% |           0.0% |
| b1     | 45.3% |  0.1% |    22.6% |        3.1% |     28.9% |           0.0% |
| x1     | 32.0% |  0.7% |     0.0% |       17.0% |     34.6% |          15.7% |
| x2     | 32.0% |  0.7% |     0.0% |       17.0% |     34.6% |          15.7% |

### Total over the 50 weight layers (GEMM + requantization)

| config |    GEMM instr | requant instr |   total instr | reduction vs b0 | requant share | program .text B |
|:-------|--------------:|--------------:|--------------:|----------------:|--------------:|----------------:|
| b0     | 7,561,160,989 |   122,365,992 | 7,683,526,981 |           1.00x |          1.6% |           1,386 |
| b1     | 4,739,676,953 |   122,365,992 | 4,862,042,945 |           1.58x |          2.5% |           1,522 |
| x1     |   843,340,289 |   122,365,992 |   965,706,281 |           7.96x |         12.7% |           1,380 |
| x2     |   843,340,289 |    33,275,671 |   876,615,960 |           8.76x |          3.8% |           1,340 |

### Per operator (retired instructions, GEMM + requantization)

| operator         | layers | MAC share |      instr b0 |      instr b1 |    instr x1 |    instr x2 | reduction b1 | reduction x1 | reduction x2 |
|:-----------------|-------:|----------:|--------------:|--------------:|------------:|------------:|-------------:|-------------:|-------------:|
| mlp_fc1          |     12 |     32.4% | 2,510,681,945 | 1,595,643,905 | 332,019,569 | 292,430,508 |        1.57x |        7.56x |        8.59x |
| attn_qkv         |     12 |     24.3% | 1,882,539,948 | 1,196,261,460 | 248,543,172 | 219,333,804 |        1.57x |        7.57x |        8.58x |
| patch_embed_proj |      1 |      2.7% |   203,763,207 |   127,897,109 |  23,129,609 |  22,321,127 |        1.59x |        8.81x |        9.13x |
| attn_proj        |     12 |      8.1% |   627,542,815 |   398,783,431 |  82,877,239 |  73,140,396 |        1.57x |        7.57x |        8.58x |
| mlp_fc2          |     12 |     32.4% | 2,457,616,434 | 1,542,578,394 | 278,954,058 | 269,220,012 |        1.59x |        8.81x |        9.13x |
| head             |      1 |      0.0% |     1,382,632 |       878,646 |     182,634 |     170,113 |        1.57x |        7.57x |        8.13x |

### Check against other configuration - B0 (dynamic instructions for a major GEMM/FC kernel)

* b1: GEMM kernel 1.60x fewer instructions; every operator 1.57x to 1.59x fewer
* x1: GEMM kernel 8.97x fewer instructions; every operator 7.56x to 8.81x fewer
* x2: GEMM kernel 8.97x fewer instructions; every operator 8.13x to 9.13x fewer

