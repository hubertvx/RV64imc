#!/usr/bin/env bash
# Build and run the test of the banked cache memory with Verilator. It uses the CV-Wally copy that has the module,
# ~/WM/cvw_study (made by: bash scripts/setup_cvw.sh study ~/WM/cvw_study; CACHE_WALLY for another place). WALLY is not used: a shell usually has it set to the main copy.
set -eu
WALLY=${CACHE_WALLY:-$HOME/WM/cvw_study}
[ -f "$WALLY/src/generic/mem/ram1p1rwbe_banked.sv" ] || { echo "$WALLY has no ram1p1rwbe_banked.sv: set CACHE_WALLY"; exit 1; }
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SRC=$ROOT/tests/rtl/ram_banked
OUT=$ROOT/build/tb_ram_banked
M=$WALLY/src/generic/mem
rm -rf "$OUT"
mkdir -p "$OUT"
verilator --binary --timing -j 8 -Wno-fatal +incdir+"$WALLY/config/shared" --top-module tb --Mdir "$OUT" \
    "$SRC/env.cpp" "$WALLY/src/cvw.sv" "$SRC/stubs.sv" "$SRC/tb.sv" "$M/ram1p1rwbe.sv" "$M/ram1p1rwe.sv" \
    "$M/ram1p1rwbe_banked.sv" "$WALLY/src/generic/flop/flopen.sv" > "$OUT/build.log" 2>&1 \
    || { grep -m5 -A5 -E '^%Error|error:' "$OUT/build.log"; exit 1; }
"$OUT/Vtb" | grep CHECKS | tee "$OUT/run.log"
grep -q "FAILED: 0  PASS" "$OUT/run.log"
