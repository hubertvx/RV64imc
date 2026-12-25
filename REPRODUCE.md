# Reproducing the project from scratch

From an empty machine to every result: the software, the ISA-level measurements on Spike, the RTL simulations on
CV-Wally, and synthesis on the EE workstation.

| part | where | needs |
|:--|:--|:--|
| 1. Software and Spike | macOS | internet |
| 2. CV-Wally RTL simulation | macOS | Verilator, part 1 |
| 3. Synthesis | EE workstation | the SAED32 library and the course's `Workstation_EDA_Tutorial` |

Instruction and cycle counts depend on the compiler. The reference numbers below were produced on macOS (Apple
Silicon) with `riscv64-unknown-elf-gcc` 16.1.0 and Verilator 5.054. Other compilers were not tried, so their numbers may
differ. Every test must still say `PASS`.

---

## Part 1. Software and Spike

### 1.1 Tools

The tools come from Homebrew, which a new Mac does not have. Install it first with the command on [brew.sh](https://brew.sh),
and follow the "Next steps" that it prints. Then:

```bash
xcode-select --install
brew tap riscv-software-src/riscv
brew install riscv-tools uv verilator
```

If Homebrew refuses the tap as untrusted, run `brew trust riscv-software-src/riscv` first.

If the CV-Wally toolchain is already installed, put its tools on `PATH` (or set `RISCV=/opt/riscv`); the Makefile also
searches there.

### 1.2 The project

Use a new folder and a new terminal, so that no old settings are picked up.

```bash
mkdir -p ~/repro && cd ~/repro && git clone https://github.com/hubertvx/RV64imc.git && cd RV64imc
```

### 1.3 Python, the model and the images

```bash
uv venv --python 3.12 .venv
uv pip install -r requirements.txt
.venv/bin/python scripts/get_model.py          # DeiT-Tiny from Hugging Face -> models/model.tflite
.venv/bin/python scripts/get_calib_images.py   # 1,256 COCO images, about 200 MB -> data/coco/
.venv/bin/python scripts/quantize_w8a8.py      # -> models/deit_tiny_int8.npz
```

### 1.4 Spike

The exact commit matters: other versions do not build with the extension.

```bash
git clone https://github.com/riscv-software-src/riscv-isa-sim.git src/isa/riscv-isa-sim
git -C src/isa/riscv-isa-sim checkout 5a760667bf0d0ab893173b9eeff9c109c8d7dd9a
mkdir src/isa/riscv-isa-sim/build
REPO=$PWD
(cd src/isa/riscv-isa-sim/build && ../configure --prefix="$REPO/install" && make -j8 && make install)
```

Check: `ls install/bin/spike` shows the file.

### 1.5 Tests and instruction counts on Spike

```bash
make check                                     # all kernels, qmac8, qreq, B0/B1/X1/X2 against numpy, no FP
make blocktest                                 # the block operators against the numpy reference
for c in b0 b1 x1 x2; do make CONFIG=$c block; done       # one whole Transformer block on Spike
for c in b0 b1 x1 x2; do python3 scripts/profile_kernels.py --config $c; done   # instruction counts (slow)
python3 scripts/compare_configs.py b0 b1 x1 x2
```

Expected: every test passes (`qmac8` 534,309 checks, `qreq` 5,480,059 checks), and `results/comparison.md` shows the
matrix-kernel instructions falling from about 7.56 billion (B0) to 0.98 billion (X1, X2).

Optional, an independent count of the model's MACs (needs large extra packages):

```bash
uv pip install timm torch fvcore && .venv/bin/python scripts/crosscheck_macs.py
```

---

## Part 2. CV-Wally RTL simulation

Every version runs on the smallest core that has the instructions it uses:

| version | core | patches of [src/cvw/](src/cvw/) |
|:--|:--|:--|
| B0, B1 | baseline | 1 |
| X1 | with `qmac8` only | 1, 2a |
| X2 | extended (`qmac8` and `qreq`) | 1, 2a, 2b |
| cache study (X2 only) | study tree | 1, 2a, 2b, 3 |

The results use **16 KB instruction and data caches, 4-way, 64-byte lines**. Patch 1 ships 64 KB, 16-way caches (our first
configuration); the scripts below create the 16 KB configuration `rv64imc_qx_i16d16` from it.

### 2.1 Build the four CV-Wally trees

`setup_cvw.sh` downloads CV-Wally, and applies the patches. The scripts below expect these folders; other
places can be given with `BASE_WALLY`, `X1_WALLY`, `X2_WALLY` and `CACHE_WALLY`.

```bash
bash scripts/setup_cvw.sh baseline ~/WM/cvw_base
bash scripts/setup_cvw.sh qmac8 ~/WM/cvw_x1
bash scripts/setup_cvw.sh extended ~/WM/cvw_x2
bash scripts/setup_cvw.sh study ~/WM/cvw_study
```

Expected for each: `synthesis configurations generated` and `ready: ... core`. The first simulation also lets `uv`
fetch the Python packages of CV-Wally's scripts.

### 2.2 Tests and microbenchmark

```bash
bash scripts/cores_run.sh
```

This runs the tests of each core, builds the test and microbenchmark programs, and runs them with the 64 KB caches. It
stops at the first failed test. Its last lines compare cycles with an older run of ours: B0 and B1 must say `same`; X1 and
X2 say `DIFFERENT`, because `qmac8` changed after that run (see the note at the top of the script).

Then the microbenchmark and the extended core's tests with the 16 KB caches:

```bash
bash scripts/micro16.sh
```

| test | expected |
|:--|:--|
| `test_isa_qmac8` | `CHECKS: 534309`, `FAILED: 0`, `PASS` |
| `test_isa_qreq` | `CHECKS: 37059`, `PASS` |
| `test_hazard` | `CHECKS: 44` on the extended core, 36 on the `qmac8` core, `PASS` |

| microbenchmark, cycles | B0 | B1 | X1 | X2 |
|:--|--:|--:|--:|--:|
| matrix multiply | 198,186 | 112,163 | 26,148 | 26,146 |
| requantization | 4,647 | 4,685 | 4,667 | 1,619 |

`micro_x1.txt` and `micro_x2.txt` also give 65 cycles for 64 independent and 128 for 64 dependent `qmac8`.

The execution unit alone has a test of its own (expected: ends with `PASS`, 592,075 checks), and the SRAM-based memories of the
cache study have one (expected: `CHECKS: 1599283  FAILED: 0  PASS`):

```bash
WALLY=$HOME/WM/cvw_x2 bash tests/rtl/run_xqmac_unit.sh
bash tests/rtl/run_ram_banked.sh
```

### 2.3 One whole Transformer block, 16 KB caches

```bash
bash scripts/cache16.sh
```

Each program runs on its own core, four side by side. Output: `results/cache16/rtl_<version>.txt`, each with `PASS` and
10 checks with 0 mismatches.

| | B0 | B1 | X1 | X2 |
|:--|--:|--:|--:|--:|
| cycles | 961,882,116 | 502,349,516 | 143,305,764 | 135,012,979 |
| instructions | 739,611,435 | 470,640,383 | 112,012,007 | 104,672,971 |

### 2.4 Tiled loop order and SRAM macros

Run 2.3 first; these use its programs.

```bash
bash scripts/cache16_more.sh blocked
```

Expected: 125,505,644 cycles (`results/cache16/blocked.txt`).

```bash
bash scripts/cache16_more.sh sram
```

The four versions again, with the cache and predictor arrays as SRAM macro instances. Each must give the same cycles as in
2.3 (`results/cache16/sram_<version>.txt`). This step needs the four SRAM wrappers of the course tutorial (not in this
repository); give their folder with `WRAPPERS=<folder>` (see `tests/rtl/sram_sim/make_tree.sh`).

### 2.5 The larger data caches (X2)

```bash
bash scripts/cache_block.sh
```

Six simulations side by side, with the 64 KB instruction cache. Output: `results/cache_block/`.

| data cache | 64 KB 4-way | 64 KB 8-way | 128 KB 4-way | 128 KB 8-way | 256 KB 4-way | 256 KB 8-way |
|:--|--:|--:|--:|--:|--:|--:|
| cycles (128-byte lines) | 132,301,745 | 132,217,618 | 126,359,706 | 129,045,395 | 120,750,646 | 120,732,426 |

### 2.6 One whole block with 64 KB caches

Used for the 64 KB 16-way row of the cache study and for the comparison of the two forms of `qmac8`.

```bash
bash scripts/cores_block.sh
```

| | X1 | X2 | B1 | B0 |
|:--|--:|--:|--:|--:|
| cycles | 141,716,167 | 133,419,615 | 500,755,062 | 960,447,501 |

---

## Part 3. Synthesis on the EE workstation

You need the course's `Workstation_EDA_Tutorial` and its files (they are not in this repository). All runs use SAED32 and a
1 ns target (`FREQ=1000`, `USESRAM=1`, `SAIFPOWER=0`): Design Compiler for the `saed32psyn` technology with `MAXOPT=1`
(retiming), RTL Architect in `full` mode.

### 3.1 Once per account

Apply section 3. Set up the cell libraries and synthesis tools on the workstation
 of the tutorial (library and tool settings in `~/.tcshrc`), then log in again.

### 3.2 Four prepared setups

`scripts/cores_synth_ws.sh` copies four prepared trees: `~/cvw` and `~/cvw_ra` (baseline core, for Design Compiler and
RTL Architect) and `~/cvw_ext` and `~/cvw_ra_x` (extended core). Make them on the workstation with the tutorial:

```bash
git clone https://github.com/hubertvx/RV64imc.git ~/RV64imc
bash ~/RV64imc/scripts/setup_cvw.sh baseline ~/cvw
bash ~/RV64imc/scripts/setup_cvw.sh baseline ~/cvw_ra
bash ~/RV64imc/scripts/setup_cvw.sh extended ~/cvw_ext
bash ~/RV64imc/scripts/setup_cvw.sh extended ~/cvw_ra_x
```

In **each** of the four trees, follow the tutorial:

| tutorial | what it changes | needed in |
|:--|:--|:--|
| section 4, steps 1–4 | `synthDC/.synopsys_dc.setup`, `synthDC/scripts/synth.tcl`, `wrapperGen.py`, the `rundc` target, the four SRAM wrappers in `src/generic/mem` | all four |
| section 5, steps 1–3 | the RTL Architect scripts, `Makefile` targets and `.synopsys_rtl_arch.setup` | `~/cvw_ra`, `~/cvw_ra_x` |

Then build the RTL Architect libraries once in the two RTL Architect trees (tcsh):

```bash
setenv WALLY ~/cvw_ra
cd $WALLY/synthDC
make stdcellndm
make sramndm
```

Repeat with `~/cvw_ra_x`. The SRAM library is good when its log shows `Workspace check succeeded!`.

`setup_cvw.sh` alone is not enough for synthesis. `No rule to make target 'stdcellndm'` means a tree does not have the
section 5 changes (5. Run an example with RTL Architect in Workstation_EDA_Tutorial); `an RTL Architect setup has no SRAM NDM library` means its libraries are not built.

(`scripts/synth_package.py` automates section 4 for a committed tree, as we did for our first packages; it was not used on
trees made by `setup_cvw.sh`.)

### 3.3 Run

On the Mac, make the archives (RTL of the two cores, and the cache study's memories and configurations):

```bash
bash scripts/cores_pack.sh
scp -P 11922 build/cache_designs2.tar.gz build/rtl_x1.tar.gz build/rtl_x2.tar.gz scripts/cores_synth_ws.sh scripts/ws_collect.sh <account>@bigbird.ee.nthu.edu.tw:
```

On the workstation (`ssh -p 11922 <account>@bigbird.ee.nthu.edu.tw`, then `ssh ws24`; the shell is tcsh), run the script
from your home folder (`cd ~`). Check first:

```bash
bash cores_synth_ws.sh check
```

The three cores with 16 KB caches (six runs: each design in RTL Architect and Design Compiler):

```bash
bash cores_synth_ws.sh all base16 x1_16 x2_16
```

The extended core with the larger data caches, and with a 16 KB data cache beside the 64 KB instruction cache (sixteen runs):

```bash
bash cores_synth_ws.sh all x2 cvwdef c64 c128 c256 c64w8 c128w8 c256w8
```

| design | core | caches | macros |
|:--|:--|:--|--:|
| `base16`, `x1_16`, `x2_16` | baseline, `qmac8` only, extended | I and D 16 KB 4-way, 64-byte lines | 600 |
| `x2` | extended | I and D 64 KB 16-way, 64-byte lines | 2,280 |
| `cvwdef` | extended | D 16 KB 4-way, 64-byte lines; I 64 KB | 1,440 |
| `c64`, `c64w8` | extended | D 64 KB, 4- and 8-way, 128-byte lines; I 64 KB | 2,232 |
| `c128`, `c128w8` | extended | D 128 KB, 4- and 8-way; I 64 KB | 3,304 |
| `c256`, `c256w8` | extended | D 256 KB, 4- and 8-way; I 64 KB | 5,448 |

Each run folder (`~/ra_core_<design>`, `~/dc_core_<design>`) holds `PROVENANCE.txt` with the checksums of the RTL files and
the cache configuration it was built from. Check progress on the machine that runs them:

```bash
ps -u $USER -o pid,etime,args | grep -E "rtl_shell|synth.tcl" | grep -v grep | cut -c1-110
tail -n 2 ~/ra_core_*/synthDC/rtlarch.out ~/dc_core_*/synthDC/synth.out
```

### 3.4 Read the results

On the workstation, check every run and pack the reports (give the designs that you ran):

```bash
bash ~/ws_collect.sh base16 x1_16 x2_16
```

Every line must say `OK`. Copy `synth_results_new.tar.gz` to the Mac, unpack it into `results/synth_cores/` and run

```bash
python3 scripts/synth_summary.py results/synth_cores
```

It writes `summary.csv` and `critical_paths.txt`. The maximum clock is 1 / (1 ns − worst slack).

Reference, extended core with larger data caches:

| design | RTL Architect area | RTL Architect clock | DC area | DC clock |
|:--|--:|--:|--:|--:|
| `x2` (64 KB 16-way) | 11.11 | 407 | 11.18 | 439 |
| `cvwdef` (16 KB D, 64 KB I) | 7.20 | 388 | 7.26 | 448 |
| `c64` | 10.86 | 392 | 10.93 | 401 |
| `c64w8` | 10.91 | 403 | 10.95 | 402 |
| `c128` | 15.79 | 407 | 15.93 | 408 |
| `c128w8` | 15.90 | 407 | 15.85 | 420 |
| `c256` | 25.72 | 397 | 25.94 | 386 |
| `c256w8` | 25.81 | 395 | 25.81 | 367 |
