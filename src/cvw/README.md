# CV-Wally changes

Patches on [CV-Wally](https://github.com/openhwfoundation/cvw) commit `80368f45c`. CV-Wally keeps its own licence;
these patches modify it.

| file | contents |
|:--|:--|
| `01_core.patch` | the RV64IMC core configuration `rv64imc_qx` (M-mode, 64 KB instruction and data cache, 16-way, 64-byte lines; the results use 16 KB, 4-way, made from it by the scripts) and its `syn_sram` entry. Alone, this is the **baseline** core (B0, B1). It is the fork's commit `73683458a`. |
| `02a_qmac8.patch` | the `qmac8` instruction: decode and the execution unit. `qmac8` writes the sum of its 8 products to `rd` and does not read the old `rd`, so the register file keeps its two read ports, and forwarding and stalls are CV-Wally's own. Patches 1 and 2a give the **core with qmac8** (X1). |
| `02b_qreq.patch` | the `qreq` instruction on top of 2a. Patches 1, 2a and 2b give the **extended** core (X2). |
| `03_cache_study.patch` | for the cache study (X2 only): data caches of 64, 128 and 256 KB, each 4-way and 8-way, and the SRAM mapping of deeper cache arrays (`ram1p1rwbe_banked.sv`, tag memories of 40 to 44 bits). Not needed by the 16 KB results. |
| `rtl/` | the full text of every SystemVerilog file the patches add or change, for reading |

## The RTL files

The paths under `rtl/` are the paths under CV-Wally's `src/`.

| file | |
|:--|:--|
| [rtl/mdu/xqmac.sv](rtl/mdu/xqmac.sv) | **new**: the `qmac8` / `qreq` execution unit |
| [rtl/generic/mem/ram1p1rwbe_banked.sv](rtl/generic/mem/ram1p1rwbe_banked.sv) | **new**: deeper cache arrays from banks of SRAM |
| [rtl/ieu/controller.sv](rtl/ieu/controller.sv) | changed: decode of `qmac8` and `qreq`, and their flags in Execute |
| [rtl/ieu/ieu.sv](rtl/ieu/ieu.sv) | changed: passes the two flags out of the controller |
| [rtl/mdu/mdu.sv](rtl/mdu/mdu.sv) | changed: connects `xqmac` to the multiply unit |
| [rtl/wally/wallypipelinedcore.sv](rtl/wally/wallypipelinedcore.sv) | changed: wiring |
| [rtl/generic/mem/ram1p1rwbe.sv](rtl/generic/mem/ram1p1rwbe.sv), [ram1p1rwe.sv](rtl/generic/mem/ram1p1rwe.sv) | changed: use the banked memory |

The rest of the processor is unchanged CV-Wally and is not copied here. To build, use the patches.

## Set up

From this repository's folder:

```bash
bash scripts/setup_cvw.sh              # extended core (X2)      -> ~/cvw_rv64imc
bash scripts/setup_cvw.sh qmac8        # core with qmac8 (X1)    -> ~/cvw_rv64imc_x1
bash scripts/setup_cvw.sh baseline     # baseline core (B0, B1)  -> ~/cvw_rv64imc_base
bash scripts/setup_cvw.sh study        # extended core + cache study   -> ~/cvw_rv64imc_study
```

The script downloads CV-Wally, checks out `80368f45c`, applies the patches and generates the synthesis
configurations. To simulate, install CV-Wally's
[toolchain](https://github.com/openhwfoundation/cvw#toolchain-installation-and-configuration), then:

```bash
export WALLY=$HOME/cvw_rv64imc
bash scripts/rtl_test.sh tests/test_hazard.c
```

[REPRODUCE.md](../../REPRODUCE.md) lists the scripts that produce the project's results.

Tested on macOS: a freshly set up extended tree passes the hazard test (44 checks) and a baseline tree passes the
runtime smoke test. The script has not been tried on the EE workstation.

## Synthesis

The reports used in the project are in [results/synth_cores/](../../results/synth_cores/). To repeat them, first make the
SAED32 edits of the course's workstation tutorial (not included here: library setup, synthesis scripts and the SRAM
mappings in the four wrapper files). `scripts/cores_synth_ws.sh` then runs the designs
([REPRODUCE.md](../../REPRODUCE.md), part 3). For one design by hand, run `perl bin/derivgen.pl`, then in `synthDC`:

```bash
make synth DESIGN=wallypipelinedcore CONFIG=syn_sram_rv64imc_qx TECH=saed32psyn FREQ=1000 USESRAM=1 MAXOPT=1 SAIFPOWER=0
make rtlarch DESIGN=wallypipelinedcore CONFIG=syn_sram_rv64imc_qx TECH=saed32 FREQ=1000 USESRAM=1 RTLARCH_MODE=full SAIFPOWER=0
```

This configuration has the 64 KB caches; the 16 KB results use `syn_sram_rv64imc_qx_i16d16`, which
`cores_synth_ws.sh` creates.
