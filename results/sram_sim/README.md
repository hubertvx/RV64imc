# RTL simulation with the SRAM macros

Verilator runs with `USE_SRAM = 1`: the cache and branch predictor arrays are instances of the SAED32 macro names that
synthesis uses (`SRAM1RW64x8`, `SRAM2RW64x4`, `SRAM2RW128x32`), behind the course tutorial's wrappers. The three macro
modules are behavioral stand-ins (`tests/rtl/sram_sim/models/`), not the vendor models. A tree is built with
`tests/rtl/sram_sim/make_tree.sh`.

**Whole Transformer block**, all four versions, same cycle counts as with the generic memory:

| caches | with SRAM stand-ins | generic memory |
|:--|:--|:--|
| 16 KB (used for the results) | `../cache16/sram_*.txt` | `../cache16/rtl_*.txt` |
| 64 KB | `rtl_*.txt` in this folder | `../cores/rtl_*.txt` |

The other files in this folder are earlier runs of tests and smaller programs.

The tutorial's two-port wrappers (used by the branch predictor) disable a write when its byte mask is fully enabled. The
simulation uses `WEB | (&mask)` in place of `WEB | ~(|mask)`; with the tutorial's text X2 took more cycles
(`x2_sram_tutorial_wrappers.txt`). The synthesis runs used the tutorial's wrappers.
