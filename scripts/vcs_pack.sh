#!/usr/bin/env bash
# Prepare files for running CV-Wally with Synopsys VCS on the EE workstation (VCS is not installed on this machine,
# and the workstation has no RISC-V toolchain, so the program files are made here).
#
#   bash scripts/vcs_pack.sh programs build/test_hazard_rtl.elf build/micro_x2_rtl.elf ...
#         -> build/vcs_programs.tar.gz   each ELF with its .memfile and .objdump.addr / .objdump.lab
#   bash scripts/vcs_pack.sh rtl rv64imc-qx
#         -> build/vcs_rtl_<ref>.tar.gz  the committed CV-Wally files of that branch or commit (folder cvw_x/)
#
# Build the ELFs for the RTL first, for example: make CONFIG=x2 RTL=1 micro      or: make rtltest TEST=tests/test_hazard.c
# The workstation side is scripts/vcs_run.sh.
set -eu
what=${1:?usage: vcs_pack.sh programs <elf>...   or   vcs_pack.sh rtl <cvw branch or commit>}
shift
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH                     # elf2hex and extractFunctionRadix.sh of CV-Wally
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
mkdir -p build

case "$what" in
programs)
    [ $# -ge 1 ] || { echo "no ELF given"; exit 1; }
    stage=build/vcs_programs
    rm -rf "$stage"
    mkdir -p "$stage"
    for elf in "$@"; do
        [ -f "$elf" ] || { echo "$elf does not exist (build it first)"; exit 1; }
        name=$(basename "$elf")
        cp "$elf" "$stage/$name"
        # always make the files again: make decides by file dates, and those cannot be trusted here
        rm -f "$stage/$name.memfile" "$stage/$name.objdump.addr" "$stage/$name.objdump.lab"
        make -s -f "$WALLY/testbench/Makefile" WALLY="$WALLY" "$PWD/$stage/$name.memfile" "$PWD/$stage/$name.objdump.addr"
        for f in "$name.memfile" "$name.objdump.addr" "$name.objdump.lab"; do
            [ -s "$stage/$f" ] || { echo "$stage/$f is missing or empty"; exit 1; }
        done
        echo "packed $name"
    done
    tar -czf build/vcs_programs.tar.gz -C build vcs_programs
    echo "wrote build/vcs_programs.tar.gz ($(du -h build/vcs_programs.tar.gz | cut -f1))"
    ;;
rtl)
    ref=${1:?usage: vcs_pack.sh rtl <cvw branch or commit>}
    git -C "$WALLY" rev-parse --verify --quiet "$ref^{commit}" > /dev/null || { echo "$ref is not in $WALLY"; exit 1; }
    commit=$(git -C "$WALLY" rev-parse --short "$ref")
    out=build/vcs_rtl_$(echo "$ref" | tr '/' '_').tar.gz
    git -C "$WALLY" archive --format=tar.gz --prefix=cvw_x/ -o "$root/$out" "$ref"
    for f in config/rv64imc_qx/config.vh src/wally/wallypipelinedcore.sv testbench/testbench.sv sim/vcs/run_vcs; do
        tar -tzf "$out" | grep -q "cvw_x/$f\$" || { echo "$out has no $f"; exit 1; }
    done
    echo "wrote $out ($(du -h "$out" | cut -f1), CV-Wally $commit, xqmac.sv: $(tar -tzf "$out" | grep -c 'src/mdu/xqmac.sv'))"
    ;;
*)
    echo "usage: vcs_pack.sh programs <elf>...   or   vcs_pack.sh rtl <cvw branch or commit>"
    exit 1
    ;;
esac
