#!/usr/bin/env bash
# The other whole-block runs on the 16 KB caches (instruction and data cache 16 KB, 4-way, 64-byte lines):
#   blocked   X2 with the weights taken in blocks (src/kernels/gemm_x1_tile.c): software only
#   sram      B0, B1, X1, X2 with the cache and predictor arrays as SRAM macro instances (behavioral stand-ins),
#             to compare with results/cache16/rtl_<version>.txt
#   bash scripts/cache16_more.sh              both
#   bash scripts/cache16_more.sh blocked      one of them
# Run scripts/cache16.sh first: it builds build/block_<version>_rtl.elf.
# The SRAM runs need the SRAM wrappers of the course tutorial (not in this repository): WRAPPERS=<folder>, see
# tests/rtl/sram_sim/make_tree.sh.
# Output: results/cache16/blocked.txt and sram_<version>.txt   (another folder: OUT=...)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
base=${BASE_WALLY:-$HOME/WM/cvw_base}
x1=${X1_WALLY:-$HOME/WM/cvw_x1}
x2=${X2_WALLY:-$HOME/WM/cvw_x2}
cfg=rv64imc_qx_i16d16
export JOBS=${JOBS:-3}
out=${OUT:-results/cache16}
mkdir -p "$out" build/cache16
what=${*:-blocked sram}

one() {   # one <result name> <CV-Wally tree> <program>
    local elf=$root/build/cache16/$1.elf
    cp "$3" "$elf"
    rm -f "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"
    echo "start  $1 $(date '+%H:%M')"
    ( cd "$2" && WALLY=$2 PATH=$2/bin:$PATH wsim "$cfg" "$elf" -s verilator ) > "build/cache16/$1.log" 2>&1 || true
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/cache16/$1.log" > "$out/$1.txt"
    local state=FAILED; ! grep -qx PASS "$out/$1.txt" || state=PASS
    echo "finish $1 $(date '+%H:%M') $state $(grep BLOCK_CYCLES "$out/$1.txt")"
}

for w in $what; do
    case "$w" in
    blocked)
        python3 scripts/rtl_config.py "$x2" "$cfg" "ICACHE_NUMWAYS=32'd4" "DCACHE_NUMWAYS=32'd4" > /dev/null
        # its own file name, so that the plain X2 program is not overwritten
        make --no-print-directory CONFIG=x2 RTL=1 TAG=x2tile_rtl GEMM_SRC=src/kernels/gemm_x1_tile.c block > build/cache16/blocked_make.log 2>&1 \
            || { echo "build failed, see build/cache16/blocked_make.log"; exit 1; }
        rm -rf "$x2/sim/verilator/wkdir/${cfg}_testbench"
        one blocked "$x2" build/block_x2tile_rtl.elf &
        ;;
    sram)
        # B0 and B1 run on the same core but need their own copy, because they run at the same time
        for pair in x2:$x2 x1:$x1 base:$base base_b0:$base; do
            tree=$root/build/sram_sim/${pair%%:*}
            [ -d "$tree" ] || bash tests/rtl/sram_sim/make_tree.sh "${pair#*:}" "$tree" > /dev/null
            python3 scripts/rtl_config.py "$tree" "$cfg" "ICACHE_NUMWAYS=32'd4" "DCACHE_NUMWAYS=32'd4" "USE_SRAM=1" > /dev/null
            rm -rf "$tree/sim/verilator/wkdir/${cfg}_testbench"
        done
        for pair in x2:x2 x1:x1 b1:base b0:base_b0; do
            v=${pair%%:*}
            one "sram_$v" "$root/build/sram_sim/${pair##*:}" "build/block_${v}_rtl.elf" &
        done
        ;;
    *) echo "unknown: $w (blocked, sram)"; exit 1 ;;
    esac
done
wait
echo "all done $(date '+%H:%M')"
