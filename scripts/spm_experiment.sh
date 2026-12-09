#!/usr/bin/env bash
# Extension experiment: a software-managed scratchpad against a data cache with the same total data memory, on X2.
#   bash scripts/spm_experiment.sh
# The caches have 4 KB ways and 64-byte lines like the default cache: 64 KB is the default (16-way), 32 KB is 8-way.
# The scratchpad is CV-Wally's tightly integrated data memory.
# It needs the CV-Wally copy made by: bash scripts/setup_cvw.sh study ~/WM/cvw_study  (CACHE_WALLY for another place).
# WALLY is not used, because a shell usually has it set to the main copy.
#
#   point_kernel   core                      program
#   d64_x2         64 KB cache, 16-way       X2 as measured
#   d64_tile       64 KB cache, 16-way       X2's inner loop, weights processed in blocks (gemm_x1_tile.c)
#   d32_x2         32 KB cache, 8-way        X2
#   d32_tile       32 KB cache, 8-way        blocks
#   spm_tile       32 KB cache + 32 KB SPM   blocks, each block copied into the scratchpad first
set -eu
export WALLY=${CACHE_WALLY:-$HOME/WM/cvw_study}
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-8}
[ -f "$WALLY/config/rv64imc_qx_spm8/config.vh" ] || { echo "$WALLY has no scratchpad core: set CACHE_WALLY"; exit 1; }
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
run d32_x2   rv64imc_qx_d32w8 x2
run d32_tile rv64imc_qx_d32w8 tile
run spm_tile rv64imc_qx_spm8 spm
python3 scripts/cache_table.py results/spm results/spm.csv d64:x2
