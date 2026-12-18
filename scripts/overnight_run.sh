#!/usr/bin/env bash
# All long runs after the removal of the third register read port, in one command, to leave running overnight.
#
#   WS_USER=<your EE account> bash scripts/overnight_run.sh          workstation synthesis first, then the Mac runs
#   WS_USER=<your EE account> bash scripts/overnight_run.sh check    only check the setup, start nothing long
#   bash scripts/overnight_run.sh mac                                only the Mac runs
#   WS_USER=<your EE account> bash scripts/overnight_run.sh ws       only the workstation synthesis
#
# What it does, in this order (each step has its own log in build/overnight/):
#   1. workstation: scripts/cores_pack.sh, copy the archives and scripts to the workstation, start the synthesis of
#      x1, x2 and cvwdef (Design Compiler and RTL Architect) there. They run on the workstation by themselves.
#   2. Mac, one after another:  scripts/cores_run.sh  (tests and two-layer runs of B0, B1, X1, X2),
#      block_rtl.sh x1, block_rtl.sh x2 (B0 and B1 do not change), cache_grid.py, blocked_loops.sh
# A failing step does not stop the next ones; the summary at the end lists every exit code.
# The password of the workstation is asked once, at the start (one ssh connection is shared by the copy and the start).
# Keep this terminal open. The Mac is kept awake with caffeinate (not with the lid closed).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
mode=${1:-all}
case "$mode" in all|check|mac|ws) ;; *) echo "usage: [WS_USER=<account>] bash scripts/overnight_run.sh [all|check|mac|ws]"; exit 1 ;; esac

if [ "$mode" != check ] && [ -z "${CAFFEINATED:-}" ] && command -v caffeinate > /dev/null; then
    CAFFEINATED=1 exec caffeinate -is bash "$root/scripts/overnight_run.sh" "$@"
fi

x1=${X1_WALLY:-$HOME/WM/cvw_x1}
x2=${X2_WALLY:-$HOME/WM/cvw_x2}
study=${CACHE_WALLY:-$HOME/WM/cvw_study}
base=${BASE_WALLY:-$HOME/WM/cvw_base}
bastion=${WS_BASTION:-bigbird.ee.nthu.edu.tw}
port=${WS_PORT:-11922}
wshost=${WS_HOST:-ws24}
user=${WS_USER:-}
log=build/overnight
mkdir -p "$log"
sshopt="-o ControlMaster=auto -o ControlPath=/tmp/rvws-%C -o ControlPersist=90m -o ServerAliveInterval=60"
summary=""

stamp() { date '+%d %b %H:%M'; }

# ---------------------------------------------------------------------------------------------- checks
echo "[$(stamp)] checking the CV-Wally trees"
for t in "$x1" "$x2" "$study"; do
    [ -d "$t/src" ] || { echo "$t does not exist: build it with scripts/setup_cvw.sh (see the command list)"; exit 1; }
    ! grep -rq ForwardCE "$t/src" || { echo "$t still has the third register read port: rebuild it with scripts/setup_cvw.sh"; exit 1; }
done
[ -d "$base/src" ] && [ ! -e "$base/src/mdu/xqmac.sv" ] || { echo "$base is not a baseline core"; exit 1; }
if [ "$mode" != mac ] && [ -z "$user" ]; then
    echo "WS_USER is not set: run  WS_USER=<your EE account> bash scripts/overnight_run.sh $mode"
    [ "$mode" = check ] || exit 1
fi
if [ "$mode" = check ]; then
    echo "trees: ok"
    if [ -n "$user" ]; then
        echo "testing the connection (the password is asked once) ..."
        # shellcheck disable=SC2086
        ssh -t -p "$port" $sshopt "$user@$bastion" "ssh -t $wshost 'hostname; ls ~/cores_synth_ws.sh ~/cvw_ext/src/mdu/xqmac.sv ~/cvw_ra_x/src/mdu/xqmac.sv ~/cvw ~/cvw_ra > /dev/null && echo setups ok'" \
            && echo "connection: ok" || echo "connection: FAILED"
    fi
    exit 0
fi

# ---------------------------------------------------------------------------------------------- 1. workstation
workstation() {
    bash scripts/cores_pack.sh || return 1
    # shellcheck disable=SC2086
    scp -P "$port" $sshopt build/cache_designs2.tar.gz build/rtl_x1.tar.gz build/rtl_x2.tar.gz \
        scripts/cores_synth_ws.sh scripts/ws_start.sh scripts/ws_start.csh scripts/ws_collect.sh "$user@$bastion:" || return 1
    # shellcheck disable=SC2086
    ssh -t -p "$port" $sshopt "$user@$bastion" "ssh -t $wshost tcsh ~/ws_start.csh" || return 1
}

step() {        # step <name> <command...>: run one step, log it, keep its exit code, go on whatever it is
    local name=$1; shift
    echo "[$(stamp)] start  $name"
    "$@" 2>&1 | tee "$log/$name.log" > /dev/null
    local rc=${PIPESTATUS[0]}
    echo "[$(stamp)] finish $name  exit $rc"
    summary="$summary$name: exit $rc"$'\n'
}

if [ "$mode" = all ] || [ "$mode" = ws ]; then
    echo "[$(stamp)] workstation: pack, copy, start the synthesis"
    workstation 2>&1 | tee "$log/workstation.log"
    rc=${PIPESTATUS[0]}
    summary="${summary}workstation start: exit $rc"$'\n'
    if [ "$rc" != 0 ]; then
        echo "The workstation part FAILED (see $log/workstation.log). The Mac runs go on; start the synthesis by hand later."
    fi
fi

# ---------------------------------------------------------------------------------------------- 2. Mac
if [ "$mode" = all ] || [ "$mode" = mac ]; then
    step cores_run   bash scripts/cores_run.sh
    step block_x1    env WALLY="$x1" OUT=results/cores bash scripts/block_rtl.sh x1
    step block_x2    env WALLY="$x2" OUT=results/cores bash scripts/block_rtl.sh x2
    step cache_grid  env WALLY="$study" python3 scripts/cache_grid.py
    step blocked     env WALLY="$x2" bash scripts/blocked_loops.sh
fi

# ---------------------------------------------------------------------------------------------- summary
{
    echo "finished $(stamp)"
    printf '%s' "$summary"
    echo
    if [ "$mode" = all ] || [ "$mode" = mac ]; then      # these files are only new if the Mac steps ran
        grep -h BLOCK_CYCLES results/cores/rtl_x1.txt results/cores/rtl_x2.txt 2> /dev/null | sed 's/^/block  /'
        for f in results/cores/layers_b0.txt results/cores/layers_b1.txt results/cores/layers_x1.txt results/cores/layers_x2.txt; do
            [ -f "$f" ] && echo "$(basename "$f" .txt)  total cycles: $(awk '/^CYCLES:/{s+=$2} END{print s}' "$f")"
        done
        echo
    fi
    echo "next: look at $log/*.log; on the workstation the synthesis needs a few hours (see the command list to check it)"
} | tee "$log/summary.txt"
