# Experiments

Every experiment of the project. How to run everything from an empty machine is in [REPRODUCE.md](REPRODUCE.md); the analysis is
in [DESIGN.md](DESIGN.md) 

The four versions: **B0** plain C, **B1** B0 with the inner loop unrolled by 8, **X1** B0's loop with `qmac8`, **X2** X1 with
`qreq` for requantization. Cores: **baseline** (B0, B1), **core with `qmac8`** (X1), **extended core** (X2). Unless stated,
the instruction and data caches are 16 KB, 4-way, with 64-byte lines.

## E1. Workload: where does the model spend its MACs?

* **Command:** `python3 scripts/analyze_base_model.py` (independent check: `python3 scripts/crosscheck_macs.py`).
* **Output:** `results/deit_tiny_macs.csv`.
* **Result:** 1,253,683,200 MACs in total; the 50 weight layers have 1,074,851,328 (85.7%); the four large linear layers of
  the 12 blocks carry 97% of the weight-layer MACs. K is a multiple of 8 everywhere except one attention product (K=197,
  padded in the block program).

## E2. Quantization and the integer block

* **Commands:** `python3 scripts/get_model.py`, `scripts/get_calib_images.py`, `scripts/quantize_w8a8.py`,
  `scripts/export_c.py`, `scripts/export_block.py` (see REPRODUCE.md, part 1).
* **Output:** `results/block_accuracy.csv`; the integer operators are `src/kernels/block_ops.c`.
* **Result:** on 32 images not used for calibration, one whole block has a mean output cosine similarity of 0.99245
  (worst 0.97864) and a mean relative L2 error of 0.1205 (worst 0.2056). Model-level accuracy was **not** measured.

## E3. Instruction counts on Spike (ISA level)

* **Commands:** `python3 scripts/profile_kernels.py --config b0|b1|x1|x2`, then `python3 scripts/compare_configs.py b0 b1 x1 x2`.
  The Spike extension is `src/isa/qmac8/qmac8.cc`.
* **Output:** `results/b0.csv` ... `x2.csv`, `*_operators.csv`, `results/comparison.md`.
* **Result:** B0 7,683,526,981 instructions, B1 4,862,042,945 (1.58×), X1 1,100,062,697 (6.98×), X2 1,010,972,376 (7.60×).
  The matrix kernel needs 7.035 instructions per MAC in B0, 4.410 in B1 and 0.910 in X1 and X2.

## E4. Tests of the instructions and the pipeline (RTL)

* **Commands:** `bash scripts/cores_run.sh` (first part), `bash scripts/micro16.sh` (the extended core's tests on the 16 KB
  caches), `bash tests/rtl/run_xqmac_unit.sh`, `bash tests/rtl/run_ram_banked.sh`.
* **Output:** `results/cores/test_*.txt`, `results/cores/x1core/`, `results/cache16/test_*.txt`.
* **Result:** `qmac8` 534,309 checks, `qreq` 37,059, the hazard test 44 checks (36 on the core without `qreq`), all 0 failed;
  the execution unit alone 592,075; the SRAM-based memories of the cache study 1,599,283.

## E5. Microbenchmark (RTL)

* **Commands:** `bash scripts/cores_run.sh` builds the programs; `bash scripts/micro16.sh` runs them on the 16 KB caches.
* **Output:** `results/cache16/micro_*.txt`.
* **Result:** matrix multiply of 24,576 MACs: 198,186 / 112,163 / 26,148 / 26,146 cycles for B0 / B1 / X1 / X2 (8.06, 4.56,
  1.06 and 1.06 cycles per MAC). Requantization of 128 values: 4,647 cycles in B0 and 1,619 in X2 (36.3 and 12.6 per value).
  64 dependent `qmac8` take 128 cycles, 64 independent ones 65.

## E6. Whole Transformer block (RTL)

* **Commands:** `bash scripts/cache16.sh` (16 KB caches, four runs side by side, about 1.5 hours);
  `bash scripts/cores_block.sh` (64 KB caches, about 9 hours).
* **Output:** `results/cache16/rtl_*.txt`, `results/cores/rtl_*.txt` (10 checks each against the reference, 0 mismatches).
* **Result (16 KB):** B0 961,882,116, B1 502,349,516, X1 143,305,764, X2 135,012,979 cycles: X2 is 7.12× faster than B0 and
  3.72× faster than B1. Matrix multiplication is 90.6% of the X2 block.

## E7. Area and clock of the three cores (synthesis)

* **Setup:** Design Compiler (`saed32psyn`, `MAXOPT=1`) and RTL Architect (`full`), SAED32, `FREQ=1000`, `USESRAM=1`
  (`scripts/cores_synth_ws.sh`, designs `base16 x1_16 x2_16`).
* **Output:** `results/synth_cores/` (`area.rep`, `qor.rep`, `timing.rep`, `PROVENANCE.txt` per run), `summary.csv`,
  `critical_paths.txt` (`python3 scripts/synth_summary.py results/synth_cores`).
* **Result (RTLA):** total area 3.306 / 3.309 / 3.311 mm² for baseline / X2, logic 0.260 / 0.265 mm², maximum
  clock 459 / 435 MHz.
* 600 SRAM macros in all six runs. Sequential cells +22 / +24 (RTLA) and +22 / +28 (DC).
* **Caveat:** every run misses the 1 ns target by 1.0 to 1.3 ns, so the maximum clock is 1 / (1 ns − worst slack); no run
  was repeated at that period.

## E8. Data-cache study (X2)

* **Commands:** `bash scripts/cache_block.sh` (six whole-block simulations side by side, several hours); synthesis with
  `bash cores_synth_ws.sh all x2 cvwdef c64 c128 c256 c64w8 c128w8 c256w8`.
* **Output:** `results/cache_block/`, `results/synth_cores/`.
* **Result:** 64 KB 133.4 / 132.3 / 132.2 M cycles (16-way 64 B, 4-way and 8-way 128 B), 128 KB 126.4 / 129.0 M, 256 KB
  120.8 / 120.7 M, against 135.0 M with 16 KB. The cores are 3.3 to 7.8 times as large and at most 2% faster in time

## E9. Order of the loops (X2, software)

* **Command:** `bash scripts/cache16_more.sh blocked`.
* **Output:** `results/cache16/blocked.txt`.
* **Result:** taking the weights in blocks (`src/kernels/gemm_x1_tile.c`) cuts the cycles of the block from 135,012,979 to
  125,505,644 (7.0%). B0 and B1 were not run with blocks.
