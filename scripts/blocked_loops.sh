#!/usr/bin/env bash
# The two layers on X2 with the weights taken in tiles (src/kernels/gemm_x1_tile.c): same instructions and default cache,
# other loop order. Compare with results/cores/layers_x2.txt.
#   WALLY=<X2 copy of CV-Wally> bash scripts/blocked_loops.sh
set -eu
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-8}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
mkdir -p build/blocked results/blocked

make --no-print-directory CONFIG=x2 RTL=1 GEMM_SRC=src/kernels/gemm_x1_tile.c layers > /dev/null
cp build/layers_x2_rtl.elf build/blocked/x2.elf
rm -f build/blocked/x2.elf.*
wsim rv64imc_qx "$root/build/blocked/x2.elf" -s verilator > build/blocked/x2.log 2>&1 || true
awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' build/blocked/x2.log > results/blocked/layers_x2.txt
grep -qx PASS results/blocked/layers_x2.txt || { echo "FAILED, see build/blocked/x2.log"; exit 1; }
awk '/^CYCLES:/{s+=$2} END{printf "PASS  blocked loops: %.0f cycles\n", s}' results/blocked/layers_x2.txt
