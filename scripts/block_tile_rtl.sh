#!/usr/bin/env bash
# Transformer block with X2's instructions and the weights processed in blocks (src/kernels/gemm_x1_tile.c).
#   bash scripts/block_tile_rtl.sh
# The same run as "bash scripts/block_rtl.sh x2", with only the matrix kernel replaced.

set -eu
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH         
export JOBS=${JOBS:-8}
core=${CORE:-rv64imc_qx}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
mkdir -p results/block build

rm -rf "$WALLY/sim/verilator/wkdir/${core}_testbench"

make --no-print-directory CONFIG=x2 RTL=1 GEMM_SRC=src/kernels/gemm_x1_tile.c TAG=x2tile_rtl block \
    > build/block_x2tile_make.log 2>&1 \
    || { echo "x2tile: build failed, see build/block_x2tile_make.log"; exit 1; }
elf=$root/build/block_x2tile_rtl.elf
rm -f "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"

echo "x2tile: simulating, started $(date '+%H:%M')"
( cd "$WALLY" && wsim "$core" "$elf" -s verilator ) > build/block_x2tile_rtl.log 2>&1 < /dev/null || true
awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' build/block_x2tile_rtl.log \
    > results/block/rtl_x2tile.txt
if grep -qx PASS results/block/rtl_x2tile.txt; then
    echo "x2tile: PASS, $(grep BLOCK_CYCLES results/block/rtl_x2tile.txt), finished $(date '+%H:%M')"
else
    echo "x2tile: FAILED, see build/block_x2tile_rtl.log"
    exit 1
fi
