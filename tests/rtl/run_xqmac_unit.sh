#!/usr/bin/env bash
# unit test of the xqmac execution unit with Verilator
set -eu
WALLY=${WALLY:-$HOME/WM/cvw}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$ROOT/build/tb_xqmac
rm -rf "$OUT"
mkdir -p "$OUT"
cd "$OUT"
verilator --binary --timing -j 8 --top-module tb_xqmac --Mdir "$OUT" \
    "$ROOT/tests/rtl/tb_xqmac.sv" "$WALLY/src/mdu/xqmac.sv" "$WALLY/src/generic/flop/flopenrc.sv" > build.log 2>&1 \
    || { grep -m5 -A5 '^%' build.log; exit 1; }
./Vtb_xqmac | grep -v '^- ' | tee run.log
grep -qx PASS run.log
