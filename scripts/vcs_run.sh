#!/usr/bin/env bash
# Run programs on CV-Wally with Synopsys VCS. Run this on the EE workstation (ws*), not on the Mac.
#
#   bash vcs_run.sh <CV-Wally folder> <core> <program folder> [program names...]
#   e.g.  bash vcs_run.sh ~/cvw_x rv64imc_qx ~/vcs_programs test_hazard_rtl micro_x2_rtl
#
# CV-Wally folder  the clone to simulate (the files from scripts/vcs_pack.sh rtl, or your ~/cvw)
# core             the configuration name, rv64imc_qx
# program folder   the unpacked vcs_programs folder (ELFs with .memfile and .objdump.addr / .lab)
# names            programs without ".elf"; none given means every *.elf in the folder
# The core is compiled once per CV-Wally folder; a new compile is needed after the RTL changed: delete
# <CV-Wally folder>/sim/vcs/wkdir/<core>. Output: <program folder>/results/<name>.txt (what the program printed)
# and <name>.full.log (everything VCS printed).
set -u
[ $# -ge 3 ] || { sed -n '2,12p' "$0"; exit 1; }
WALLY=$(cd "$1" && pwd) || exit 1
core=$2
pdir=$(cd "$3" && pwd) || exit 1
shift 3
export WALLY

command -v vcs > /dev/null || { echo "vcs not found: load the VCS environment first (look in /usr/cadtool/user_setup/)"; exit 1; }
[ -f "$WALLY/config/$core/config.vh" ] || { echo "$WALLY/config/$core/config.vh does not exist"; exit 1; }
python3 --version

wk=$WALLY/sim/vcs/wkdir/$core
mkdir -p "$pdir/results"

if [ ! -x "$wk/sim_out" ]; then
    echo "compiling $core with VCS (once) ..."
    ( cd "$WALLY/sim/vcs" && python3 "$WALLY/sim/vcs/run_vcs" compile "$core" prog --wkdir "$wk" ) > "$pdir/results/compile.log" 2>&1
    [ -x "$wk/sim_out" ] || { echo "VCS compile failed, last lines of $pdir/results/compile.log:"; tail -20 "$pdir/results/compile.log"; exit 1; }
fi

if [ $# -eq 0 ]; then
    set -- $(cd "$pdir" && ls *.elf | sed 's/\.elf$//')
fi

bad=0
for name in "$@"; do
    elf=$pdir/$name.elf
    [ -f "$elf" ] || { echo "NOPASS $name: $elf does not exist"; bad=1; continue; }
    # the testbench rebuilds .memfile and the label maps (needs the RISC-V tools) when the ELF looks newer than they are
    touch "$elf.memfile" "$elf.objdump.addr" "$elf.objdump.lab"
    ( cd "$WALLY/sim/vcs" && python3 "$WALLY/sim/vcs/run_vcs" run "$core" "$name" --wkdir "$wk" --args "+ElfFile=$elf" ) \
        > "$pdir/results/$name.full.log" 2>&1
    # keep the program's output: from the testbench's "Running 1 test" line to PASS or FAIL
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "$pdir/results/$name.full.log" > "$pdir/results/$name.txt"
    if grep -qx PASS "$pdir/results/$name.txt"; then
        echo "PASS   $name  -> $pdir/results/$name.txt"
    else
        echo "NOPASS $name  see $pdir/results/$name.full.log"
        grep -E "^Error|FAILURE|Could not" "$pdir/results/$name.full.log" | head -3
        bad=1
    fi
done
exit $bad
