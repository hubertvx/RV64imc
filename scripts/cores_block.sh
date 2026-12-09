#!/usr/bin/env bash
# The whole Transformer block, each version on the core it belongs to (see scripts/cores_run.sh), default cache:
#   X1 on the qmac8-only core, X2 on the extended core, B1 and B0 on the baseline core.
#   bash scripts/cores_block.sh
# Output: results/cores/rtl_x1.txt, rtl_x2.txt, rtl_b1.txt, rtl_b0.txt
# Run times on our Mac with the 4-way cache: X1 44 min, X2 42 min, B1 2 h 43 min, B0 5 h 12 min.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
base=${BASE_WALLY:-$HOME/WM/cvw_base}
x1=${X1_WALLY:-$HOME/WM/cvw_x1}
x2=${X2_WALLY:-$HOME/WM/cvw_x2}
export OUT=results/cores
mkdir -p "$OUT"
WALLY=$x1 bash scripts/block_rtl.sh x1
WALLY=$x2 bash scripts/block_rtl.sh x2
WALLY=$base bash scripts/block_rtl.sh b1 b0
echo "all done  $(date '+%H:%M')"
