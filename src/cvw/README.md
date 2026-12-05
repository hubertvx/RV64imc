# CV-Wally changes

Patches on [CV-Wally](https://github.com/openhwfoundation/cvw) commit `80368f45c`. CV-Wally keeps its own licence;
these patches modify it.

| file | contents |
|:--|:--|
| `01_core_and_cache.patch` | RV64IMC core configurations (64, 128, 256 KB data cache, each 4-way and 8-way) and SRAM mapping of deeper cache arrays. Alone, this is the **baseline** core. |
| `02_xqmac.patch` | the `qmac8` and `qreq` instructions. Patches 1 and 2 give the **extended** core. |
| `03_scratchpad.patch` | extension, on top of patches 1 and 2: a 32 KB scratchpad configuration (`rv64imc_qx_spm`), the 32 KB cache it is compared with (`rv64imc_qx_d32`), SRAM mapping of the scratchpad memory, and a testbench fix. |
| `rtl/` | the full text of every SystemVerilog file the patches add or change, for reading |

## The RTL files

The paths under `rtl/` are the paths under CV-Wally's `src/`.

| file | |
|:--|:--|
| [rtl/mdu/xqmac.sv](rtl/mdu/xqmac.sv) | **new**: the `qmac8` / `qreq` execution unit |
| [rtl/generic/mem/ram1p1rwbe_banked.sv](rtl/generic/mem/ram1p1rwbe_banked.sv) | **new**: deeper cache arrays from banks of SRAM |
| [rtl/ieu/controller.sv](rtl/ieu/controller.sv) | changed: decode, forwarding and stalls |
| [rtl/ieu/regfile.sv](rtl/ieu/regfile.sv) | changed: third read port |
| [rtl/ieu/datapath.sv](rtl/ieu/datapath.sv), [rtl/ieu/ieu.sv](rtl/ieu/ieu.sv) | changed: third operand to Execute |
| [rtl/mdu/mdu.sv](rtl/mdu/mdu.sv) | changed: connects `xqmac` to the multiply unit |
| [rtl/wally/wallypipelinedcore.sv](rtl/wally/wallypipelinedcore.sv) | changed: wiring |
| [rtl/generic/mem/ram1p1rwbe.sv](rtl/generic/mem/ram1p1rwbe.sv), [ram1p1rwe.sv](rtl/generic/mem/ram1p1rwe.sv) | changed: use the banked memory |

The rest of the processor is unchanged CV-Wally and is not copied here. To build, use the patches.

## Set up

From this repository's folder:

```bash
bash scripts/setup_cvw.sh              # extended core -> ~/cvw_rv64imc
bash scripts/setup_cvw.sh baseline     # baseline core -> ~/cvw_rv64imc_base
```

The script downloads CV-Wally, checks out `80368f45c`, applies the patches and generates the synthesis
configurations. To simulate, install CV-Wally's
[toolchain](https://github.com/openhwfoundation/cvw#toolchain-installation-and-configuration), then:

```bash
export WALLY=$HOME/cvw_rv64imc
bash scripts/rtl_test.sh tests/test_hazard.c
```

For the scratchpad comparison, `export CACHE_WALLY=$HOME/cvw_rv64imc` and run `bash scripts/spm_experiment.sh`.
`measure.sh` and `block_rtl.sh` use the same `WALLY`. `rerun_all.sh` expects the tree at `~/WM/cvw`.

Tested on macOS: a freshly set up extended tree passes the hazard test (44 checks) and a baseline tree passes the
runtime smoke test. The script has not been tried on the EE workstation.

## Synthesis

The reports used in the project are in [results/synth/](../../results/synth/). To repeat them, first make the
SAED32 edits of the course's workstation tutorial (not included here: library setup, synthesis scripts and the SRAM
mappings in the four wrapper files), run `perl bin/derivgen.pl`, then in `synthDC`:

```bash
make synth DESIGN=wallypipelinedcore CONFIG=syn_sram_rv64imc_qx_c64 TECH=saed32psyn FREQ=1000 USESRAM=1 MAXOPT=1 SAIFPOWER=0
make rtlarch DESIGN=wallypipelinedcore CONFIG=syn_sram_rv64imc_qx_c64 TECH=saed32 FREQ=1000 USESRAM=1 RTLARCH_MODE=full SAIFPOWER=0
```
