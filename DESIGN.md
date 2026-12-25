# Design

This project adds two instructions for INT8 neural-network inference to the CV-Wally RV64IMC core, and studies the cache
for that workload.

## 1. The system

**Workload.** DeiT-Tiny with INT8 weights and activations (W8A8), bare-metal. Its 50 layers with stored weights do
1,074,851,328 multiply-accumulates (MACs), 85.7% of all MACs. Each weight output channel has its own scale, each layer has
one activation scale, and the activation scales come from 256 COCO images. On 32 other images the integer block matches the
floating-point block with a cosine similarity of 0.992 on average (worst 0.979) and a relative L2 error of 0.12 (worst
0.21). The accuracy of the whole model was not measured.

```mermaid
flowchart LR
    subgraph core["Processor core (this is what gets synthesized)"]
        pipe["5-stage RV64IMC pipeline<br/>+ qmac8 and qreq"]
        ic["Instruction cache<br/>16 KB, 4-way, 64-byte lines"]
        dc["Data cache<br/>16 KB, 4-way, 64-byte lines"]
        ic --> pipe
        dc <--> pipe
    end
    mem["Main memory<br/>testbench model, 1-cycle latency"]
    ic <--> mem
    dc <--> mem
```

The report calls the baseline core the *original core* and the extended core the *new core*.

There is no L2 cache. Area and timing are reported for the core with its caches. Main memory is the unchanged CV-Wally
model.

| | setting |
|:--|:--|
| ISA | RV64IMC, machine mode only; no F, D, A, bit-manipulation, virtual memory or PMP |
| Caches of the results | instruction and data cache 16 KB, 4-way, 64-byte lines (the cache size of CV-Wally's own `rv64gc` configuration) |
| Configurations | `rv64imc_qx_i16d16` (simulation), `syn_sram_rv64imc_qx_i16d16` (synthesis, SRAM macros) |
| Other parts | GShare branch predictor, divider with 4 bits per cycle (both CV-Wally's) |
| Baseline core | patch 1 only: the core configuration. Runs B0 and B1 |
| Core with `qmac8` | patches 1 and 2a. Runs X1 |
| Extended core | patches 1, 2a and 2b: the same core plus `qreq`. Runs X2 |

`bash scripts/setup_cvw.sh baseline|qmac8|extended` builds each core from CV-Wally and the patches.
Patch 1 ships the configuration `rv64imc_qx` with 64 KB, 16-way caches, which was our first setting. The measurement and
synthesis scripts make the 16 KB variant from it (4 ways instead of 16; the way size stays 4 KB).

Each version runs on the smallest core that has its instructions, so B0 and B1 do not carry our hardware and X1 does not
carry `qreq`.

## 2. The two instructions

Both are R-type in the `custom-0` opcode space (`0x0B`, `funct7 = 0`). Any other `funct3` or `funct7` there is still an
illegal instruction.

| instruction | `funct3` | what it does |
|:--|:--|:--|
| `qmac8 rd, rs1, rs2` | 0 | `rd = Σ int8(rs1[i]) × int8(rs2[i])` for the 8 bytes `i = 0..7`, sign-extended; `rd` is not read |
| `qreq rd, rs1, rs2` | 1 | `rd = clamp8(round_shift(high_mul(rs1[31:0], rs2[31:0]), rs2[36:32]))` |

`high_mul(a, b) = (a×b + 2^30) >>> 31`. `round_shift` rounds ties away from zero and `clamp8` limits to -128..127, the
same as the C reference in [requant.c](src/kernels/requant.c).

* `qmac8` does the work of 8 loop iterations: two 64-bit loads bring 8 activations and 8 weights, one instruction does the
  8 multiplications and sums them, and a normal `add` accumulates the sum. Eight products reach at most 131,072, so the sum
  needs 19 bits.
* `qmac8` reads only two registers and writes their sum to `rd`, so the two read ports of CV-Wally's register file are
  enough. The running total is added with a normal `add`, one for every 8 MACs.
* `qreq` replaces the fixed-point multiply, rounding, shift and saturation of one output value.

## 3. The four versions

| version | software ([src/kernels/](src/kernels/)) | core | why it is built this way |
|:--|:--|:--|:--|
| **B0** | `gemm_b0.c`, `requant.c`: triple loop, one byte times one byte per MAC | baseline | the reference: plain C |
| **B1** | `gemm_b1.c`: the same loop with the inner loop unrolled by 8 | baseline | a software-only change: it removes loop control. Each MAC still needs 2 loads and 1 multiply |
| **X1** | `gemm_x1.c`: B0's loop, 8 MACs per pass with 2 64-bit loads, 1 `qmac8` and 1 `add` | with `qmac8` | not unrolled, so X1 against B0 measures the instruction |
| **X2** | X1, and `requant_x2.c`: one `qreq` per output value | with `qmac8` and `qreq` | the second instruction on top of the first |

| | B0 | B1 | X1 | X2 |
|:--|--:|--:|--:|--:|
| instructions per MAC, matrix kernel (Spike) | 7.035 | 4.410 | 0.910 | 0.910 |
| instructions per requantized value (Spike) | 29.7 | 29.7 | 29.7 | 8.1 |

The inner loop of X1 and X2, taken from the compiled program:

```
ld    t1, 0(a7)     # 8 activations
addi  a7, a7, 8
ld    t5, 0(t3)     # 8 weights
addi  t3, t3, 8
qmac8 t1, t1, t5    # 8 MACs
add   t4, t4, t1    # running sum
bne   t6, a7, loop
```

`requant_x2.c` packs the multiplier and shift of each output channel into one 64-bit register, because `qreq` has two
source registers.

**Data packing is done offline.** The export scripts store the data so that values multiplied together are next to each
other and 8-byte aligned, and pad the 197 tokens of the block to 208. Only the attention multiplication reorders data at
run time (0.16% of the cycles of an X2 block).

## 4. Where the instructions sit in the pipeline

![The CV-Wally pipeline with the additions](docs/figures/pipeline.png)

### qmac8

```mermaid
flowchart TB
    rs1["rs1: 8 activations"] --> mul["8 multipliers, int8 x int8"]
    rs2["rs2: 8 weights"] --> mul
    mul --> tree["sum of the 8 products, 19 bits"]
    tree --> reg1[["register: Execute to Memory"]]
    reg1 --> ext["sign-extend to 64 bits"]
    ext --> reg2[["register: Memory to Writeback"]]
    reg2 --> out["rd"]
```

The multiplications and their sum are in the Execute stage, on the operands after forwarding. The Memory stage only
sign-extends. The result goes to Writeback on the same path as a `mul` result.

### qreq

```mermaid
flowchart TB
    a["rs1: int32 accumulator"] --> ext["sign-extend the low 32 bits"]
    b["rs2: multiplier and shift"] --> ext
    ext --> mul["the existing 64x64 multiplier<br/>shared with mul"]
    mul --> nudge["add 2^30, take bits 62 to 31"]
    b --> sh["rounding right shift by rs2 bits 36 to 32"]
    nudge --> sh
    sh --> clamp["clamp to int8"]
    clamp --> out["rd"]
```

`qreq` adds no multiplier of its own: it uses the one `mul` already has, and adds the rounding, shifting and clamping
logic.

## 5. Pipeline changes and hazards

| file | change |
|:--|:--|
| `ieu/controller.sv` | decode the two instructions, with the same control signals as `mul` |
| `ieu/ieu.sv` | pass the two instruction flags out of the controller |
| `mdu/mdu.sv` | connect `xqmac`, sign-extend the `qreq` operands, select the result |
| `mdu/xqmac.sv` | new: the execution unit (68 lines) |
| `wally/wallypipelinedcore.sv` | connect the new signals |

The register file, the integer datapath, the forwarding paths and the hazard unit are CV-Wally's own, unchanged. Both
instructions read two registers and have their result at Writeback, like `mul`.

**Latency.** An instruction that needs the result of the one just before it waits one cycle. Measured on the RTL:
64 dependent `qmac8` take 128 cycles, 64 independent ones take 65.

Flip-flops added by design: 21 for the core with `qmac8`, 28 for the extended core.

| register | bits |
|:--|--:|
| instruction kind (Decode to Execute, Execute to Memory) | 2 + 2 |
| sum of eight products | 19 |
| shift amount | 5 |
| **total** | **28** (21 on the core with `qmac8`: instruction kind 1 + 1, no shift amount) |

## 6. Caches

The cache and branch predictor arrays are SAED32 SRAM macros in synthesis, connected with the wrappers of the course
tutorial. With the 16 KB caches the core has 600 macros. CV-Wally maps only arrays with 64 entries, which 4 KB ways with
64-byte lines have.

The larger data caches of the cache study (§9.5) have more than 64 sets. For them
(patch 3), [ram1p1rwbe_banked.sv](src/cvw/rtl/generic/mem/ram1p1rwbe_banked.sv) builds a deeper array from banks of 64:
the upper address bits pick the bank and only that bank is enabled. The banks only make the array fit the SRAM macro
size: there is one port and one access per cycle, so this is not the multi-banked cache extension. The tag memory also
accepts tags of 40 to 44 bits.

```mermaid
flowchart LR
    addr["7-bit set address"] --> hi["bit 6: which bank"]
    addr --> lo["bits 5..0: entry"]
    hi --> b0["bank 0: 64 entries"]
    hi --> b1["bank 1: 64 entries"]
    lo --> b0
    lo --> b1
    b0 --> sel["select the bank<br/>read last"]
    b1 --> sel
    sel --> q["read data"]
```

## 7. Hardware cost

Area and clock are from RTL Architect (RTLA, a physical estimate) with SAED32 (RVT cells, typical corner, 1.05 V, 25 °C),
16 KB caches and SRAM macros: runs `ra_base16`, `ra_x1_16` and `ra_x2_16` of
[results/synth_cores/summary.csv](results/synth_cores/summary.csv).

| | baseline core | extended core |
|:--|--:|--:|
| programs | B0, B1 | X2 |
| total area, mm² | 3.306 | 3.311 (+0.15%) |
| SRAM area, mm² | 3.046 | 3.046 |
| SRAM share of total area | 92.1% | 92.0% |
| logic without the SRAM, mm² | 0.260 | 0.265 (+1.9%) |
| sequential cells | 12,443 | 12,467 |
| minimum clock period, ns | 2.18 | 2.30 |
| maximum clock, MHz | 459 | 435 (−5.2%) |

The two instructions add 5,002 µm² of logic. The maximum clock comes from the slowest path of one synthesis run of each
design.

**Critical path** ([results/synth_cores/critical_paths.txt](results/synth_cores/critical_paths.txt)):

| core | gates | period | path |
|:--|--:|--:|:--|
| baseline | 49 | 2.18 ns | inside the integer divider (quotient register to quotient register) |
| with `qmac8` | 46 | 2.13 ns | inside the integer divider |
| extended | 51 | 2.30 ns | from the Writeback destination-register number (forwarding) to the instruction cache's replacement state |

![Slowest path of the baseline and the extended core](docs/figures/critical_path.png)

None of the three paths goes through the new unit. All of them are in logic that belongs to CV-Wally.

**Time and speedup per area** for one Transformer block (speedup per area = time speedup over B0 ÷ core area relative to
the baseline core):

| | B0 | B1 | X2 |
|:--|--:|--:|--:|
| time, s | 2.10 | 1.10 | 0.31 |
| speedup in time | 1.0× | 1.9× | 6.8× |
| speedup per area | 1.0 | 1.9 | 6.7 |

Power was not measured.

## 8. Verification

| test | what it checks | checks |
|:--|:--|--:|
| [tests/rtl/tb_xqmac.sv](tests/rtl/tb_xqmac.sv) | the execution unit alone: random and extreme values, stall, flush | 592,075 |
| [tests/test_isa_qmac8.c](tests/test_isa_qmac8.c) | `qmac8` on the core: directed, random and all operand pairs, against C | 534,309 |
| [tests/test_isa_qreq.c](tests/test_isa_qreq.c) | `qreq` on the core: directed, random and a sweep, against C | 37,059 |
| the same two tests on Spike (`make check`) | the Spike extension: `qmac8` and `qreq` | 534,309 and 5,480,059 |
| [tests/test_hazard.c](tests/test_hazard.c) | forwarding and stalls around both instructions (36 on the core without `qreq`) | 44 |
| [tests/rtl/ram_banked/](tests/rtl/ram_banked/) | the SRAM-based memories of the cache study against CV-Wally's generic memory | 1,599,283 |
| whole block | 10 intermediate and final tensors against a NumPy integer reference, every version | 0 mismatches |

All pass.

The whole block was also simulated with the cache and branch predictor arrays as SRAM macro instances, using behavioral
stand-in models ([tests/rtl/sram_sim/](tests/rtl/sram_sim/)). All four versions give the same outputs and the same cycle
counts as with the generic memory ([results/cache16/](results/cache16/), `sram_*.txt`).

## 9. Design-space analysis

What was varied, what each choice costs and gains, and why the final design is what it is.

**Final design:** `qmac8` and `qreq` with a 16 KB instruction cache and a 16 KB data cache, both 4-way with 64-byte lines.
Larger data caches were studied on X2.

### 9.1 How a design point is measured

| quantity | source |
|:--|:--|
| cycles, instructions, CPI | one whole Transformer block (197 tokens) on the CV-Wally RTL in Verilator, hardware counters. B0 and B1 run on the baseline core, X1 on the core with `qmac8`, X2 on the extended core |
| area, clock | RTL Architect (RTLA, physical estimate), SAED32 ([results/synth_cores/](results/synth_cores/)) |
| time | cycles ÷ maximum clock |
| speedup per area | time of B0 ÷ time of the point, divided by (area of the point's core ÷ area of the baseline core) |

### 9.2 The bottleneck, step by step

| stage | bottleneck seen | what addresses it | gain (block cycles) | hardware cost | what limits next |
|:--|:--|:--|:--|:--|:--|
| B0 | 7.0 instructions per multiply-accumulate; matrix multiply is 97.8% of cycles | B1: unroll the loop | 1.91× | none | 2 loads and 1 multiply per MAC remain |
| B0 | 2 loads and 1 multiply per MAC | X1: `qmac8` in B0's loop | 6.71× over B0 | +1.1% logic, +0.09% core | requantization is 11.1% of the weight-layer instructions |
| X1 | 29.7 instructions to requantize one output | X2: `qreq` | 7.12× over B0 | +1.9% logic, +0.15% core | matrix multiply is still 90.6% of cycles |
| X2 | the weights do not fit in the cache | take the weights in blocks (software) | 7.0% fewer cycles than X2 | none | the inner loop: 1 of its 7 instructions is `qmac8` |

### 9.3 The four versions (16 KB caches)

| point | core | cycles | instructions | CPI | cycle speedup | area, mm² | time, s | speedup per area |
|:--|:--|--:|--:|--:|--:|--:|--:|--:|
| B0 | baseline | 961,882,116 | 739,611,435 | 1.30 | 1.00 | 3.306 | 2.10 | 1.0 |
| B1 | baseline | 502,349,516 | 470,640,383 | 1.07 | 1.91 | 3.306 | 1.10 | 1.9 |
| X1 | `qmac8` only | 143,305,764 | 112,012,007 | 1.28 | 6.71 | 3.309 | 0.31 | 6.9 |
| X2 | extended | 135,012,979 | 104,672,971 | 1.29 | 7.12 | 3.311 | 0.31 | 6.7 |

* **X1 and X2 are different designs.** X1 runs on the core with `qmac8` only and uses the original requantization; X2 runs
  on the extended core and also uses `requant_x2.c`.
* **CPI** is almost the same in B0 and X2, so the speedup comes from executing 7.1× fewer instructions.
* **Area.** The SRAM macros are 92% of the core. Without them the logic grows by 1.1% (X1) and 1.9% (X2).
* `qreq` gives 1.06× on the block (X1 to X2). Requantization is 8.2% of X1's cycles and 2.5% of X2's. With the clocks of §7
  X1 and X2 take almost the same time, because X1's clock is higher; X1's critical path is in the unchanged divider.

Microbenchmark (cycles; the data fits in the cache: 24,576 MACs and 128 requantized values):

| | B0 | B1 | X1 | X2 |
|:--|--:|--:|--:|--:|
| matrix multiplication | 198,186 | 112,163 | 26,148 | 26,146 |
| cycles per MAC | 8.06 | 4.56 | 1.06 | 1.06 |
| requantization | 4,647 | 4,685 | 4,667 | 1,619 |
| cycles per value | 36.3 | 36.6 | 36.5 | 12.6 |

#### The same four versions with 64 KB caches

Our first configuration had 64 KB, 16-way caches. The block on it ([results/cores/](results/cores/)):

| point | cycles | cycle speedup | area, mm² | maximum clock, MHz |
|:--|--:|--:|--:|--:|
| B0 | 960,447,501 | 1.00 | 11.125 | 408 |
| B1 | 500,755,062 | 1.92 | 11.125 | 408 |
| X1 | 141,716,167 | 6.78 | 11.099 | 394 |
| X2 | 133,419,615 | 7.20 | 11.106 | 407 |

The 16 KB caches need at most 1.2% more cycles and the core is less than a third of the size.

### 9.4 Instruction cache

X2 with a 16 KB data cache and a 64 KB instruction cache takes 135,012,979 cycles
([result](results/cache_block/s16w4l64.txt)), exactly as many as with a 16 KB instruction cache. That core is 7.20 mm²,
against 3.31 mm².

### 9.5 Data cache (X2)

The larger designs keep the 64 KB instruction cache of the first configuration.

| data cache | cycles | cycles saved | area, mm² | maximum clock, MHz | speed against 16 KB | speedup per area |
|:--|--:|--:|--:|--:|--:|--:|
| **16 KB 4-way, 64 B** | 135,012,979 | — | 3.31 | 435 | 1.00 | 6.7 |
| 64 KB 16-way, 64 B | 133,419,615 | 1.2% | 11.11 | 407 | 0.95 | 1.9 |
| 64 KB 4-way, 128 B | 132,301,745 | 2.0% | 10.86 | 392 | 0.92 | 1.9 |
| 64 KB 8-way, 128 B | 132,217,618 | 2.1% | 10.91 | 403 | 0.95 | 1.9 |
| 128 KB 4-way, 128 B | 126,359,706 | 6.4% | 15.79 | 407 | 1.00 | 1.4 |
| 128 KB 8-way, 128 B | 129,045,395 | 4.4% | 15.90 | 407 | 0.98 | 1.4 |
| 256 KB 4-way, 128 B | 120,750,646 | 10.6% | 25.72 | 397 | 1.02 | 0.9 |
| 256 KB 8-way, 128 B | 120,732,426 | 10.6% | 25.81 | 395 | 1.02 | 0.9 |

* A bigger cache saves at most 10.6% of the cycles. It also lowers the clock, so the block is at most 2% faster in time,
  while the core is up to 7.8 times as large.
* 8 ways do not help compared with 4 ways at the same size and line length.
* The area is better spent on the instructions: they move the design up in speed at almost no area.

### 9.6 Loop order (software)

The blocked loops ([gemm_x1_tile.c](src/kernels/gemm_x1_tile.c)) take a block of weights, use it for several input rows,
and then take the next block. The inner loop is the same.

| X2 on the 16 KB caches | cycles | instructions | CPI |
|:--|--:|--:|--:|
| normal loop order ([result](results/cache16/rtl_x2.txt)) | 135,012,979 | 104,672,971 | 1.29 |
| weights in blocks ([result](results/cache16/blocked.txt)) | 125,505,644 | 104,713,453 | 1.20 |

7.0% fewer cycles with the same hardware. B0 and B1 were not run with blocks.

### 9.7 Other choices inside the hardware

What was built. The alternatives to these were **not** implemented or measured, so nothing is claimed about them.

| choice | what it is |
|:--|:--|
| 8 lanes | 8 int8 values fill one 64-bit register; one 64-bit load brings 8 bytes |
| multiply in Execute | the forwarded operands are there, and the multiplier of `mul` already spans Execute and Memory |
| `qreq` uses the `mul` multiplier | no second 64×64 multiplier |
| instructions in the existing pipeline | no separate accelerator |

### 9.8 Where the time goes now

One block on the 16 KB caches, million cycles:

| operator | B0 | B1 | X1 | X2 |
|:--|--:|--:|--:|--:|
| linear layers | 801.0 | 410.8 | 105.1 | 105.1 |
| attention multiplication | 140.0 | 70.9 | 17.2 | 17.2 |
| requantization | 11.7 | 11.4 | 11.7 | 3.4 |
| LayerNorm | 2.9 | 2.9 | 2.9 | 2.9 |
| softmax | 2.6 | 2.6 | 2.6 | 2.6 |
| GELU, additions, reorder, other | 3.7 | 3.7 | 3.7 | 3.7 |
| **total** | **961.9** | **502.3** | **143.3** | **135.0** |

Matrix multiplication is 90.6% of the X2 block. Its inner loop has seven instructions for eight MACs: two loads, two
pointer updates, `qmac8`, `add` and the branch. Post-increment loads, hardware loops or a wider MAC instruction would target
these; they were not built.

