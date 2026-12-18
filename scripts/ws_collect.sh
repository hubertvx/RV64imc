#!/usr/bin/env bash
# Runs ON THE WORKSTATION when the synthesis has finished: checks every run and packs its reports for the Mac.
#   bash ~/ws_collect.sh                 the three designs of the batch: x1 x2 cvwdef
#   bash ~/ws_collect.sh x1 x2           only these
#   bash ~/ws_collect.sh base16 x1_16 x2_16                     both caches 16 KB 4-way
#   bash ~/ws_collect.sh c64 c64w8 c128 c128w8 c256 c256w8      the data caches of the cache study
# Output: ~/synth_results_new.tar.gz, which holds ra_<design>/ and dc_<design>/ folders with area.rep, qor.rep, timing.rep and
# PROVENANCE.txt: the layout of results/synth_cores/ in the repository.
cd "$HOME" || exit 1
designs=${*:-x1 x2 cvwdef}

if pgrep -u "$USER" -f 'rtl_shell|synth.tcl' > /dev/null; then
    echo "jobs are still running on $(hostname). Runs on other workstations are not seen from here: check each (ps -u \$USER ...)."
fi

running() {     # running <run folder>: is its make process still alive on this workstation?
    local p
    for p in $(pgrep -u "$USER" -x make); do
        [ "$(readlink -f "/proc/$p/cwd")" = "$(readlink -f "$1/synthDC")" ] && return 0
    done
    return 1
}

out=$(mktemp -d "$HOME/collect_synth.XXXXXX") || exit 1
bad=0
printf '%-11s %-7s %-7s %-8s %-9s %s\n' run errors macros port_in xqmac result
for d in $designs; do
    case "$d" in x1) want_macros=2280; want_md5=9291a894e7d24c713987252a5c3de8be ;;
                 x1_16) want_macros=""; want_md5=9291a894e7d24c713987252a5c3de8be ;;
                 x2_16) want_macros=""; want_md5=7cefa2a2b29d6be4240537913451770a ;;
                 x2) want_macros=2280; want_md5=7cefa2a2b29d6be4240537913451770a ;;
                 cvwdef) want_macros=1440; want_md5=7cefa2a2b29d6be4240537913451770a ;;
                 c64|c64w8) want_macros=2232; want_md5=7cefa2a2b29d6be4240537913451770a ;;
                 c128|c128w8) want_macros=3304; want_md5=7cefa2a2b29d6be4240537913451770a ;;
                 c256|c256w8) want_macros=5448; want_md5=7cefa2a2b29d6be4240537913451770a ;;
                 *) want_macros=""; want_md5="" ;; esac
    for tool in ra dc; do
        dir=$HOME/${tool}_core_$d
        name=${tool}_$d
        if [ ! -d "$dir" ]; then printf '%-11s no folder\n' "$name"; bad=1; continue; fi
        if running "$dir"; then printf '%-11s still running\n' "$name"; bad=1; continue; fi
        rep=$(ls -d "$dir"/synthDC/runs/*/reports 2> /dev/null | head -1)
        log=$dir/synthDC/$([ "$tool" = ra ] && echo rtlarch.out || echo synth.out)
        if [ -z "$rep" ] || [ ! -s "$rep/area.rep" ] || [ ! -s "$rep/qor.rep" ] || [ ! -s "$rep/timing.rep" ]; then
            printf '%-11s STOPPED without reports (check: tail %s)\n' "$name" "$log"; bad=1; continue
        fi
        errors=$(grep -c '^Error' "$log" 2> /dev/null)
        macros=$(grep "Number of macros" "$rep/area.rep" | awk '{print $NF}' | head -1)
        port=$(grep -rl ForwardCE "$dir/src" 2> /dev/null | wc -l | tr -d ' ')       # the old third read port: must be 0
        md5=$(md5sum "$dir/src/mdu/xqmac.sv" 2> /dev/null | awk '{print $1}')
        verdict=OK
        [ "${errors:-1}" = 0 ] || verdict="CHECK: errors in the log"
        [ -z "$want_macros" ] || [ "$macros" = "$want_macros" ] || verdict="CHECK: macros"
        [ "$port" = 0 ] || verdict="CHECK: old RTL (ForwardCE found)"
        [ -z "$want_md5" ] || [ "$md5" = "$want_md5" ] || verdict="CHECK: xqmac.sv is not the new one"
        [ "$verdict" = OK ] || bad=1
        printf '%-11s %-7s %-7s %-8s %-9s %s\n' "$name" "$errors" "$macros" "$port" "${md5:0:8}" "$verdict"
        mkdir -p "$out/$name"
        cp "$rep/area.rep" "$rep/qor.rep" "$rep/timing.rep" "$out/$name/"
        cp "$dir/PROVENANCE.txt" "$out/$name/" 2> /dev/null || echo "  $name: no PROVENANCE.txt"
    done
done
tar -czf "$HOME/synth_results_new.tar.gz" -C "$out" . && echo && ls -l "$HOME/synth_results_new.tar.gz"
if [ "$bad" = 0 ]; then echo "all runs are fine"; else echo "SOME RUNS NEED A LOOK (see the lines above); the archive holds what was finished"; fi
echo "on the Mac:  scp -P 11922 <account>@bigbird.ee.nthu.edu.tw:synth_results_new.tar.gz build/"
