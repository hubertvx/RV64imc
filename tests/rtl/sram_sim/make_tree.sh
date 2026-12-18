#!/usr/bin/env bash
# Make a copy of a CV-Wally tree whose default core simulates with the SAED32 SRAM macros that synthesis uses.
#   bash tests/rtl/sram_sim/make_tree.sh ~/WM/cvw_x2 build/sram_sim/cvw_x2
#   WALLY=$PWD/build/sram_sim/cvw_x2 then run programs as usual (wsim rv64imc_qx <elf> -s verilator)
# The SRAM wrappers are the SAED32 ones of the course tutorial, as used for synthesis (not kept in this repository):
# WRAPPERS=<folder>, default build/synth_baseline/core/src/generic/mem. The three macro modules are behavioral
# stand-ins (models/), not the vendor models. FIX_WEB=0 keeps the tutorial's write enables as they are.
set -eu
src=$1; dst=$2
here=$(cd "$(dirname "$0")" && pwd)
wrappers=${WRAPPERS:-$here/../../../build/synth_baseline/core/src/generic/mem}
[ -f "$wrappers/ram1p1rwbe_64x128.sv" ] || { echo "no SRAM wrappers in $wrappers: set WRAPPERS"; exit 1; }
[ ! -e "$dst" ] || { echo "$dst exists already: remove it first"; exit 1; }

mkdir -p "$(dirname "$dst")"
rsync -a --exclude 'wkdir' --exclude 'logs' --exclude 'examples' "$src/" "$dst/"
mkdir -p "$dst/sim/verilator/wkdir" "$dst/sim/verilator/logs"
for f in ram1p1rwbe_64x128 ram1p1rwbe_64x44 ram2p1r1wbe_64x32 ram2p1r1wbe_1024x68; do
    # always take the SAED32 branch
    sed 's/`ifdef SAED32_SRAM/`ifndef NEVER_DEFINED/' "$wrappers/$f.sv" > "$dst/src/generic/mem/$f.sv"
done
cp "$here"/models/*.sv "$dst/src/generic/mem/"
cfg="$dst/config/rv64imc_qx/config.vh"
sed -i '' 's/^localparam logic USE_SRAM = 0;/localparam logic USE_SRAM = 1;/' "$cfg"
grep -q '^localparam logic USE_SRAM = 1;' "$cfg" || { echo "USE_SRAM was not switched on in $cfg"; exit 1; }
echo "made $dst"
# The testbench reads the cache arrays by name to dump a test signature at the end of riscv-arch-test programs. That name
# does not exist inside SRAM macros. Our programs do not use signatures, so the dump is switched off.
fsm="$dst/testbench/common/DCacheFlushFSM.sv"
sed -i '' -e "s/\.tag(testbench\.dut\..*\]),\$/.tag('0),/" -e "s/\.data(testbench\.dut\..*\]),\$/.data('0),/" \
    -e "s/\.valid(testbench\.dut\..*\]),\$/.valid(1'b0),/" -e "s/\.dirty(testbench\.dut\.core.*\]),\$/.dirty(1'b0),/" "$fsm"
! grep -qE "^\s*\.(tag|data|valid|dirty)\(testbench" "$fsm" || { echo "signature dump not switched off in $fsm"; exit 1; }
# CV-Wally's own SRAM path for the 2-bit branch history table has a width mismatch that Verilator reports (harmless:
# zero-extension, then truncation back to 2 bits).
sed -i '' '1i\
/* verilator lint_off WIDTHEXPAND */\
/* verilator lint_off WIDTHTRUNC */
' "$dst/src/generic/mem/ram2p1r1wbe.sv"
# The course tutorial's two-port wrappers disable a write when the byte mask is all enabled (~|mask). The write enable
# must be off only when every bit of the slice is masked (&mask). FIX_WEB=0 keeps the tutorial's text.
if [ "${FIX_WEB:-1}" = 1 ]; then
    sed -i '' -E 's/~\(\|(BWEB[A-Za-z]*(\[[^]]*\])?)\)/(\&\1)/g' "$dst"/src/generic/mem/ram2p1r1wbe_64x32.sv "$dst"/src/generic/mem/ram2p1r1wbe_1024x68.sv
fi
