#!/usr/bin/env bash
# repeat every CVW measurement after the core changed (64 KB 4-way, 128-byte-line data cache):
#   bash scripts/rerun_all.sh
set -eu
export WALLY=$HOME/WM/cvw
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-8}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
grep -q "DCACHE_NUMWAYS = 32'd4;" "$WALLY/config/rv64imc_qx/config.vh" || { echo "the core in $WALLY is not the 4-way one"; exit 1; }

rm -rf "$WALLY/sim/verilator/wkdir/rv64imc_qx_testbench"
rm -f build/*_rtl.elf.memfile
mkdir -p results/old_16way build
for f in results/rtl results/block/rtl_x1.txt results/block/rtl_x2.txt results/block/rtl_b1.txt results/block/rtl_b0.txt; do
    if [ -e "$f" ] && [ ! -e "results/old_16way/$(basename "$f")" ]; then mv "$f" results/old_16way/; fi
done

for t in test_isa_qmac8 test_isa_qreq test_hazard; do
    echo "test $t  $(date '+%H:%M')"
    bash scripts/rtl_test.sh tests/$t.c
done
for c in x2 x1 b1 b0; do
    echo "layers $c  $(date '+%H:%M')"
    bash scripts/measure.sh $c
done
bash scripts/block_rtl.sh x2 x1 b1 b0
echo "all done  $(date '+%H:%M')"
