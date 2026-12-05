#!/usr/bin/env bash
# Extension experiment: a software-managed scratchpad against a data cache with the same total data memory.
#   bash scripts/spm_experiment.sh
# All caches are 4-way with 128-byte lines. The scratchpad is CV-Wally's tightly integrated data memory.
# It needs the CV-Wally copy with src/cvw/03_scratchpad.patch: ~/WM/cvw-cache (CACHE_WALLY for another place).
# WALLY is not used, because a shell usually has it set to the main copy.
#
#   point_kernel   core                      program
#   d64_x2         64 KB cache               X2 as measured
#   d64_tile       64 KB cache               X2's inner loop, weights processed in blocks (gemm_x1_tile.c)
#   d32_x2         32 KB cache               X2
#   d32_tile       32 KB cache               blocks
#   spm_tile       32 KB cache + 32 KB SPM   blocks, each block copied into the scratchpad first
set -eu
export WALLY=${CACHE_WALLY:-$HOME/WM/cvw-cache}
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-8}
[ -f "$WALLY/config/rv64imc_qx_spm/config.vh" ] || { echo "$WALLY has no scratchpad core: set CACHE_WALLY"; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
tiled=src/kernels/gemm_x1_tile.c
mkdir -p build/spm results/spm

make --no-print-directory CONFIG=x2 RTL=1 layers > /dev/null
cp build/layers_x2_rtl.elf build/spm/x2.elf
make --no-print-directory CONFIG=x2 RTL=1 GEMM_SRC=$tiled layers > /dev/null
cp build/layers_x2_rtl.elf build/spm/tile.elf
make --no-print-directory CONFIG=x2 RTL=1 GEMM_SRC=$tiled EXTRA_CFLAGS=-DUSE_SPM layers > /dev/null
cp build/layers_x2_rtl.elf build/spm/spm.elf
rm -f build/spm/*.memfile build/spm/*.objdump.*

run() {   # run <point_kernel> <core> <program>
    wsim $2 "$root/build/spm/$3.elf" -s verilator > build/spm/$1.log 2>&1 || true
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' build/spm/$1.log > results/spm/$1.txt
    if grep -qx PASS results/spm/$1.txt; then echo "PASS  $1  $(date '+%H:%M')"; else echo "FAILED $1, see build/spm/$1.log"; fi
}
run d64_x2   rv64imc_qx     x2
run d64_tile rv64imc_qx     tile
run d32_x2   rv64imc_qx_d32 x2
run d32_tile rv64imc_qx_d32 tile
run spm_tile rv64imc_qx_spm spm
python3 scripts/cache_table.py results/spm results/spm.csv d64:x2
