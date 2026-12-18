#!/usr/bin/env bash
# The whole Transformer block on X2 with each larger data cache of the cache study (generic memory). The instruction
# cache stays at 64 KB, 16-way, like in the synthesis of these designs. The runs go side by side.
#   bash scripts/cache_block.sh                        all six designs
#   bash scripts/cache_block.sh s64w4l128              one design: s<KB>w<ways>l<line bytes>
# Needs the cache study tree: bash scripts/setup_cvw.sh study ~/WM/cvw_study   (CACHE_WALLY for another place)
# Output: results/cache_block/<design>.txt   (another folder: OUT=...)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
export WALLY=${CACHE_WALLY:-$HOME/WM/cvw_study}
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-2}
out=${OUT:-results/cache_block}
mkdir -p "$out" build/cache_block
designs=${*:-s64w4l128 s64w8l128 s128w4l128 s128w8l128 s256w4l128 s256w8l128}

make --no-print-directory CONFIG=x2 RTL=1 block > build/cache_block/make.log 2>&1 || { echo "build failed, see build/cache_block/make.log"; exit 1; }

# the configurations first, one after another
for name in $designs; do
    [[ $name =~ ^s([0-9]+)w([0-9]+)l([0-9]+)$ ]] || { echo "$name: not a design name"; exit 1; }
    size=${BASH_REMATCH[1]} ways=${BASH_REMATCH[2]} line=${BASH_REMATCH[3]}
    python3 scripts/rtl_config.py "$WALLY" "rv64imc_qx_$name" "DCACHE_NUMWAYS=32'd$ways" \
        "DCACHE_WAYSIZEINBYTES=32'd$((size * 1024 / ways))" "DCACHE_LINELENINBITS=32'd$((line * 8))" > /dev/null
done

one() {   # one <design>
    local cfg=rv64imc_qx_$1 elf=$root/build/cache_block/$1.elf
    cp build/block_x2_rtl.elf "$elf"
    rm -f "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"
    rm -rf "$WALLY/sim/verilator/wkdir/${cfg}_testbench"          # file dates on this Mac cannot be trusted
    echo "start  $1 $(date '+%H:%M')"
    ( cd "$WALLY" && wsim "$cfg" "$elf" -s verilator ) > "build/cache_block/$1.log" 2>&1 || true
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/cache_block/$1.log" > "$out/$1.txt"
    local state=FAILED; ! grep -qx PASS "$out/$1.txt" || state=PASS
    echo "finish $1 $(date '+%H:%M') $state $(grep BLOCK_CYCLES "$out/$1.txt")"
}
for name in $designs; do one "$name" & sleep 20; done
wait
echo "all done $(date '+%H:%M')"
