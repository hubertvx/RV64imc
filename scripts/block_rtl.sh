#!/usr/bin/env bash
# Run one whole Transformer block on CVW (Verilator)
#   bash scripts/block_rtl.sh x2 x1 b1 b0       (another output folder: OUT=results/cores)
set -eu
[ $# -ge 1 ] || { echo "usage: block_rtl.sh b0|b1|x1|x2 ..."; exit 1; }
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH          # wsim and CV-Wally's own elf2hex
export JOBS=${JOBS:-8}
core=${CORE:-rv64imc_qx}
sim=${WSIM:-wsim}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
out=${OUT:-results/block}
mkdir -p "$out" build

# Rebuild the simulator from the current RTL: file dates on this machine cannot be trusted to show what is old
rm -rf "$WALLY/sim/verilator/wkdir/${core}_testbench"

bad=0
for config in "$@"; do
    make --no-print-directory CONFIG=$config RTL=1 block > "build/block_${config}_make.log" 2>&1 \
        || { echo "$config: build failed, see build/block_${config}_make.log"; exit 1; }
    elf=$root/build/block_${config}_rtl.elf
    rm -f "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"
    echo "$config: simulating, started $(date '+%H:%M')"
    ( cd "$WALLY" && $sim "$core" "$elf" -s verilator ) > "build/block_${config}_rtl.log" 2>&1 || true
    # keep the program's output: from wsim's "Running 1 test" line to PASS or FAIL
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/block_${config}_rtl.log" \
        > "$out/rtl_$config.txt"
    if grep -qx PASS "$out/rtl_$config.txt"; then
        echo "$config: PASS, $(grep BLOCK_CYCLES "$out/rtl_$config.txt"), finished $(date '+%H:%M')"
    else
        echo "$config: FAILED, see build/block_${config}_rtl.log"
        bad=1
    fi
done
exit $bad
