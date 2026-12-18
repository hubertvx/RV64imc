#!/usr/bin/env bash
# The whole Transformer block with both L1 caches at the size of CV-Wally's own rv64gc configuration (instruction and
# data cache 16 KB, 4-way, 64-byte lines). B0, B1, X1 and X2 run at the same time (Verilator).
#   bash scripts/cache16.sh
# Output: results/cache16/rtl_<version>.txt and results/cache16/run.log
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
base=${BASE_WALLY:-$HOME/WM/cvw_base}
x1=${X1_WALLY:-$HOME/WM/cvw_x1}
x2=${X2_WALLY:-$HOME/WM/cvw_x2}
export JOBS=${JOBS:-3}
out=results/cache16
mkdir -p "$out" build/cache16

tree_of() { case "$1" in b0|b1) echo "$base" ;; x1) echo "$x1" ;; x2) echo "$x2" ;; esac; }
# B0 and B1 share a tree: two configuration names give each its own simulator folder
config_of() { case "$1" in b0) echo rv64imc_qx_i16d16_b0 ;; *) echo rv64imc_qx_i16d16 ;; esac; }
log() { echo "$*" | tee -a "$out/run.log"; }

# all configurations and programs first, one after another
for v in b0 b1 x1 x2; do
    python3 scripts/rtl_config.py "$(tree_of $v)" "$(config_of $v)" "ICACHE_NUMWAYS=32'd4" "DCACHE_NUMWAYS=32'd4" > /dev/null
    make --no-print-directory CONFIG=$v RTL=1 block > "build/cache16/${v}_make.log" 2>&1 \
        || { echo "$v: build failed, see build/cache16/${v}_make.log"; exit 1; }
done

run() {
    local v=$1 tree config elf state
    tree=$(tree_of "$v"); config=$(config_of "$v"); elf=$root/build/block_${v}_rtl.elf
    rm -f "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"
    rm -rf "${tree:?}/sim/verilator/wkdir/${config}_testbench"
    log "start  $v $(date '+%d %H:%M')"
    ( cd "$tree" && WALLY=$tree PATH=$tree/bin:$PATH wsim "$config" "$elf" -s verilator ) > "build/cache16/$v.log" 2>&1 || true
    # keep the program's output: from wsim's "Running 1 test" line to PASS or FAIL
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/cache16/$v.log" > "$out/rtl_$v.txt"
    state=FAILED; ! grep -qx PASS "$out/rtl_$v.txt" || state=PASS
    log "finish $v $(date '+%d %H:%M') $state $(grep BLOCK_CYCLES "$out/rtl_$v.txt" || true)"
}

: > "$out/run.log"
for v in b0 b1 x1 x2; do run $v & done
wait
log "all done $(date '+%d %H:%M')"
