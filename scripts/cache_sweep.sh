#!/usr/bin/env bash
# Extension experiment 1: data-cache size and line size. Creates one CVW configuration per point, runs the two-layer
# benchmark on each with Verilator and collects the numbers in results/cache_sweep.csv.
#   bash scripts/cache_sweep.sh                 (X2; CONFIG=b1 for another kernel)
set -eu
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-8}
config=${CONFIG:-x2}
parallel=${PARALLEL:-4}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

# name : data-cache parameters that differ from the project core (64 KB, 16 ways, 64-byte lines), comma separated.
points="
d16k:DCACHE_WAYSIZEINBYTES=32'd1024
d32k:DCACHE_WAYSIZEINBYTES=32'd2048
d64k:
d128k:DCACHE_WAYSIZEINBYTES=32'd8192
d256k:DCACHE_WAYSIZEINBYTES=32'd16384
line32:DCACHE_LINELENINBITS=32'd256
line128:DCACHE_LINELENINBITS=32'd1024
a53:DCACHE_NUMWAYS=32'd4,DCACHE_WAYSIZEINBYTES=32'd8192
skylake:DCACHE_NUMWAYS=32'd8,DCACHE_WAYSIZEINBYTES=32'd4096
a76:DCACHE_NUMWAYS=32'd4,DCACHE_WAYSIZEINBYTES=32'd16384
64k2way:DCACHE_NUMWAYS=32'd2,DCACHE_WAYSIZEINBYTES=32'd32768
64k8way:DCACHE_NUMWAYS=32'd8,DCACHE_WAYSIZEINBYTES=32'd8192
apple:DCACHE_NUMWAYS=32'd8,DCACHE_WAYSIZEINBYTES=32'd16384,DCACHE_LINELENINBITS=32'd1024
"

make --no-print-directory CONFIG=$config RTL=1 layers > /dev/null
mkdir -p results/cache build/cache
cp build/layers_${config}_rtl.elf build/cache/sweep_${config}.elf
rm -f build/cache/sweep_${config}.elf.memfile

for point in $points; do
    name=${point%%:*}
    override=${point#*:}
    python3 scripts/rtl_config.py "$WALLY" rv64imc_qx_$name ${override//,/ } > /dev/null
done

run_point() {
    name=$1
    rm -rf "$WALLY/sim/verilator/wkdir/rv64imc_qx_${name}_testbench"
    wsim rv64imc_qx_$name "$root/build/cache/sweep_${config}.elf" -s verilator > build/cache/${name}_${config}.log 2>&1 || true
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' build/cache/${name}_${config}.log \
        > results/cache/${name}_${config}.txt
    if grep -qx PASS results/cache/${name}_${config}.txt; then echo "PASS  $name"; else echo "FAILED $name"; fi
}

running=0
for point in $points; do
    run_point ${point%%:*} &
    running=$((running + 1))
    if [ $running -ge $parallel ]; then wait; running=0; fi
done
wait
python3 scripts/cache_table.py
