# RV64IMC quantized-NN acceleration

This project measures how much two small custom RISC-V instructions speed up an INT8-quantized transformer
(DeiT-Tiny) running bare-metal on an RV64IMC core: first by instruction counts on Spike, then by cycles, area and clock
on the CV-Wally RTL. See the [final results](#final-results-cv-wally-rtl-and-synthesis) below. **To run the project, follow [REPRODUCE.md](REPRODUCE.md).**

* **Workload:** the 50 weight layers of DeiT-Tiny:
  1,074,851,328 MACs = 85.7% of the model's 1,253,683,200 MACs. INT8 weights and activations (W8A8).
* **Custom instructions** (extension `Xqmac`): `qmac8 rd, rs1, rs2` multiplies 8 pairs of int8 values packed in two
  64-bit registers and writes the sum to `rd` (a normal `add` accumulates it). `qreq rd, rs1, rs2` turns one int32 accumulator into an int8 output
  (multiplier, rounding shift and clamp in one instruction). Both are plug-ins (extensions) for the Spike simulator.
* **Configurations:**

  | config | what it is | custom instruction |
  |:--|:--|:--|
  | **B0** | plain C on RV64IMC, the baseline | none |
  | **B1** | B0 with one software optimization: the K loop unrolled by 8 | none |
  | **X1** | B0's loops with `qmac8` in the inner loop | `qmac8` |
  | **X2** | X1 plus `qreq` for requantization | `qmac8`, `qreq` |
* **Metrics:** retired instructions on Spike (ISA level); cycles, CPI, area and clock on CV-Wally (see the final results)

## Instruction counts (Spike)

From [results/comparison.md](results/comparison.md):

| metric (50 weight layers)        |            B0 |            B1 |            X1 |            X2 |
|:---------------------------------|--------------:|--------------:|--------------:|--------------:|
| GEMM retired instructions        | 7,561,160,989 | 4,739,676,953 |   977,696,705 |   977,696,705 |
| GEMM instructions per MAC        |         7.035 |         4.410 |         0.910 |         0.910 |
| Requantization instructions      |   122,365,992 |   122,365,992 |   122,365,992 |    33,275,671 |
| Total (GEMM + requantization)    | 7,683,526,981 | 4,862,042,945 | 1,100,062,697 | 1,010,972,376 |
| Total vs B0                      |             - |   1.58x fewer |   6.98x fewer |   7.60x fewer |
| Requantization share of total    |          1.6% |          2.5% |         11.1% |          3.3% |
| GEMM kernel code size            |         226 B |         362 B |         220 B |         220 B |

Instruction mix of the GEMM kernel, per MAC (traced on a sample of layers; X2 is identical to X1 here):

| per MAC                    |    B0 |    B1 |    X1 |
|:---------------------------|------:|------:|------:|
| loads                      | 2.005 | 2.005 | 0.255 |
| stores                     | 0.005 | 0.005 | 0.005 |
| multiplies                 | 1.000 | 1.000 | 0.000 |
| branches / jumps           | 1.010 | 0.135 | 0.135 |
| other ALU (adds, pointers) | 3.026 | 1.276 | 0.401 |
| `qmac8`                    | 0.000 | 0.000 | 0.125 |

**What to take from it:** unrolling alone (B1) removes about a third of the instructions, because it only removes loop
overhead: the two loads and the multiply per MAC stay. `qmac8` removes the loads and multiplies as well, 4.85x fewer GEMM
instructions than B1. After X1, requantization is 11.1% of the total, and `qreq` brings it back to 3.3%.

## Final results: CV-Wally RTL and synthesis

One whole DeiT-Tiny Transformer block on the CV-Wally RTL (Verilator), with a 16 KB instruction cache and a 16 KB data
cache (4-way, 64-byte lines). Area and clock are from synthesis with SAED32 and SRAM macros: RTL Architect (RTLA) and
Design Compiler (DC). Each version runs on the smallest core that has its instructions.

| version | core | cycles | CPI | cycle speedup | time, RTLA clock | speedup per area, RTLA / DC |
|:--|:--|--:|--:|--:|--:|--:|
| B0 | baseline | 961,882,116 | 1.30 | 1.00× | 2.10 s | 1.0 / 1.0 |
| B1 | baseline | 502,349,516 | 1.07 | 1.91× | 1.10 s | 1.9 / 1.9 |
| X2 | `qmac8` and `qreq` | 135,012,979 | 1.29 | 7.12× | 0.31 s | 6.7 / 7.3 |

| | baseline | X2 core |
|:--|--:|--:|
| core area, RTLA (mm²) | 3.306 | 3.311 |
| logic without SRAM, RTLA (mm²) | 0.260 | 0.265 |
| maximum clock, RTLA (MHz) | 459 | 435 |

* The two instructions add 1.9% of logic (RTLA; 4.7% in DC), which is 0.15% of the core: the SRAM is 92% of the area.
* No slowest path goes through the new unit. The two tools disagree about the X2 clock, so no clock gain is claimed.
* Data caches of 64 to 256 KB make the core 3.3 to 7.8 times as large and the block at most 2% faster.
* Matrix multiplication is still 90.6% of the X2 cycles.

| file | content |
|:--|:--|
| [DESIGN.md](DESIGN.md) | the hardware, why it is built this way, the measured design space |
| [EXPERIMENTS.md](EXPERIMENTS.md) | every experiment: command, output, result |
| [REPRODUCE.md](REPRODUCE.md) | from an empty machine to every result, including the workstation synthesis |
| [AI_USAGE.md](AI_USAGE.md) | what the AI assistant did |
| [src/cvw/](src/cvw/) | patches on CV-Wally commit `80368f45c`: core, `qmac8`, `qreq`, cache study |
| [results/](results/) | `cache16/` (RTL cycles, 16 KB), `cores/` (64 KB), `cache_block/` (larger data caches), `synth_cores/` (area and clock) |

## How to reproduce

**Follow [REPRODUCE.md](REPRODUCE.md).** It goes from an empty machine (macOS) to every result:

1. the tools, the model and Spike, then the tests and instruction counts;
2. the RTL simulations on CV-Wally;
3. the synthesis on the EE workstation;

## Calibration and evaluation images

Quantizing to int8 needs real images to find the range of every layer's input (the "scale"). The project uses a fixed
subset of **COCO val2017**, listed in `data/coco_manifest.csv` with the sha256 hash of every file. The images are
downloaded by `scripts/get_calib_images.py` and are **not stored in the repository** (`data/coco/` is git-ignored).

| set | images | used for |
|:--|--:|:--|
| `data/coco/calib` | 256 | the only images that set the activation scales (`quantize_w8a8.py`) |
| `data/coco/eval` | 1,000 | never used for calibration: the per-layer and block error checks (first 32) and the test image of the benchmark |

* Chosen with a fixed seed (2026) from the 1,279 val2017 images under CC BY, CC BY-SA or "no known copyright
  restrictions" licences. The licence and the Flickr address of every image are in the manifest.
* The instruction counts do not depend on the images, only on the layer shapes.



## Repository Structure

```
scripts/       get_model.py, get_calib_images.py, quantize_w8a8.py, export_c.py        model -> C data
               profile_kernels.py, compare_configs.py                                  measurement and comparison
               analyze_base_model.py, crosscheck_macs.py                               MAC counts of the model
src/runtime/   startup.S, linker.ld, runtime.c/.h, model_data.S                        bare-metal runtime for Spike
src/kernels/   kernels.h, gemm_b0.c, gemm_b1.c, gemm_x1.c, requant.c, requant_x2.c,
               qmac8.h, qreq.h                                                         the code that is measured
src/bench/     bench_layer.c, bench_rtl.c, bench_micro.c, bench_block.c                Spike layers; RTL layers, microbenchmark, block
src/isa/qmac8/ qmac8.cc, build_ext.mk                                                  qmac8 and qreq for Spike
tests/         smoke_runtime.c, test_kernels_host.c, test_gemm_random_host.c,
               test_isa_qmac8.c, test_isa_qreq.c, test_hazard.c, rtl/                    instruction, hazard and RTL tests
src/cvw/       01_core ... 03_cache_study patches, rtl/                                 CV-Wally changes
scripts/       setup_cvw.sh, cores_run.sh, micro16.sh, cache16.sh, cache16_more.sh,
               cache_block.sh, cores_block.sh                                          RTL runs
               cores_pack.sh, cores_synth_ws.sh, ws_collect.sh, synth_summary.py       synthesis
report/                                                                                report
tools/         instr_mix.c                                                             classifies Spike's instruction trace
results/       b0*.csv, b1*.csv, x1*.csv, x2*.csv, comparison.md, deit_tiny_macs.csv   reference measurements
```


## Limitations

* No place and route and no power analysis. The maximum clock comes from the slack of one run per design with a 1 ns target.
* Model-level accuracy was not measured; one block was compared with the floating-point model (cosine 0.992 on average).


## Credits

DeiT-Tiny from `litert-community/deit_tiny_patch16_224` (LiteRT model on Hugging Face)
