#!/usr/bin/env bash
# Runs ON THE WORKSTATION (started by scripts/overnight_run.sh through scripts/ws_start.csh): puts the old runs of the
# designs with the third register read port aside, checks the setups and archives, and starts the five designs that changed.
# The folders of the baseline runs (ra_core_base, dc_core_base) stay: the baseline core did not change.
cd "$HOME" || exit 1
echo "host $(hostname), $(date)"

# never move folders whose tools are still running
if pgrep -u "$USER" -f 'rtl_shell|synth.tcl' > /dev/null; then
    echo "synthesis jobs are still running on $(hostname): not touching anything"
    exit 1
fi

old=$HOME/old_with_port_$(date +%Y%m%d_%H%M)
for d in ra_core_x1 ra_core_x2 ra_core_cvwdef dc_core_x1 dc_core_x2 dc_core_cvwdef; do
    if [ -e "$HOME/$d" ]; then
        mkdir -p "$old" && mv "$HOME/$d" "$old/" && echo "moved $d to $old"
    fi
done

bash cores_synth_ws.sh check || { echo "check failed: nothing started"; exit 1; }
bash cores_synth_ws.sh all x1 x2 cvwdef < /dev/null
echo "started at $(date); the runs go on after you log out"
