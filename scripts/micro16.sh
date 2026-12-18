#!/usr/bin/env bash
# Microbenchmark and core tests on the final configuration: instruction and data cache 16 KB, 4-way, 64-byte lines.
# Needs the programs of scripts/cores_run.sh (build/micro_*_rtl.elf, build/test_*_rtl.elf) and the three CV-Wally trees.
#   bash scripts/micro16.sh
# Output: results/cache16/micro_<version>.txt and results/cache16/test_*.txt
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
base=${BASE_WALLY:-$HOME/WM/cvw_base}
x1=${X1_WALLY:-$HOME/WM/cvw_x1}
x2=${X2_WALLY:-$HOME/WM/cvw_x2}
cfg=rv64imc_qx_i16d16
export JOBS=${JOBS:-8}
out=results/cache16
mkdir -p "$out" build/cache16

for t in "$base" "$x1" "$x2"; do
    python3 scripts/rtl_config.py "$t" "$cfg" "ICACHE_NUMWAYS=32'd4" "DCACHE_NUMWAYS=32'd4" > /dev/null
done

one() {   # one <result name> <CV-Wally tree> <program>
    local elf=$root/build/cache16/$1.elf
    cp "$3" "$elf"
    rm -f "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"
    ( cd "$2" && WALLY=$2 PATH=$2/bin:$PATH wsim "$cfg" "$elf" -s verilator ) > "build/cache16/$1.log" 2>&1
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/cache16/$1.log" > "$out/$1.txt"
    echo "$1: $(tail -1 "$out/$1.txt")  $(grep -E '^(GEMM|REQUANT)_CYCLES|^CHECKS|^QMAC8' "$out/$1.txt" | tr '\n' ' ')"
}

one micro_b0 "$base" build/micro_b0_rtl.elf
one micro_b1 "$base" build/micro_b1_rtl.elf
one micro_x1 "$x1" build/micro_x1_rtl.elf
one micro_x2 "$x2" build/micro_x2_rtl.elf
one test_isa_qmac8 "$x2" build/test_isa_qmac8_rtl.elf
one test_isa_qreq "$x2" build/test_isa_qreq_rtl.elf
one test_hazard "$x2" build/test_hazard_rtl.elf
