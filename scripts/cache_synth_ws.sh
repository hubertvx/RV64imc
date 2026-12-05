#!/usr/bin/env bash
# Synthesize the three cache designs (64, 128, 256 KB, 4-way, 128-byte lines) on the EE workstation.
# Run it on the workstation, in the home folder, after copying it there with cache_designs.tar.gz:
#     bash cache_synth_ws.sh          RTL Architect and Design Compiler, six runs
#     bash cache_synth_ws.sh ra       RTL Architect only
#     bash cache_synth_ws.sh dc       Design Compiler only
#     bash cache_synth_ws.sh w8       the 8-way designs (64, 128, 256 KB), both tools: ~/ra_c64w8, ~/dc_c64w8, ...
#     bash cache_synth_ws.sh spm      the scratchpad core (32 KB cache + 32 KB scratchpad), both tools: ~/ra_spm, ~/dc_spm
#     bash cache_synth_ws.sh base     the BASELINE core (no custom instructions) with the 64 KB 4-way cache
set -u
cd "$HOME" || exit 1
what=${1:-all}
case "$what" in all|ra|dc|base|w8|spm) ;; *) echo "usage: bash cache_synth_ws.sh [ra|dc|base|w8|spm]"; exit 1 ;; esac
designs="c64 c128 c256"
[ "$what" != w8 ] || designs="c64w8 c128w8 c256w8"
[ "$what" != spm ] || designs="spm"
pack=$HOME/cache_designs.tar.gz

[ -f "$pack" ] || { echo "$pack is missing (copy it from the Mac)"; exit 1; }
: "${SAED32:?SAED32 is not set: run 'source ~/.tcshrc' first}"
[ "$what" = dc ] || [ "$what" = base ] || { command -v rtl_shell > /dev/null || { echo "rtl_shell not found: run 'source ~/.tcshrc' first"; exit 1; }
                      [ -d "$HOME/cvw_ra_x" ] || { echo "~/cvw_ra_x is missing"; exit 1; }
                      # an NDM library can be a file or a folder
                      [ -e "$HOME/cvw_ra_x/synthDC/lib/ndm/saed32sram_base_frame_timing.ndm" ] || { echo "~/cvw_ra_x has no SRAM NDM library in synthDC/lib/ndm:"; ls -l "$HOME/cvw_ra_x/synthDC/lib/ndm"; exit 1; }; }
[ "$what" = ra ] || [ "$what" = base ] || { command -v dc_shell-xg-t > /dev/null || { echo "dc_shell-xg-t not found: run 'source ~/.tcshrc' first"; exit 1; }
                      [ -f "$HOME/cvw_ext/synthDC/scripts/synth.tcl" ] || { echo "~/cvw_ext is missing"; exit 1; }
                      # some workstations cannot start Design Compiler (library error on ws21)
                      if echo exit | dc_shell-xg-t -64bit 2>&1 | grep -q "symbol lookup error"; then echo "Design Compiler does not start on $(hostname): use another workstation, or run: bash cache_synth_ws.sh ra"; exit 1; fi; }

# copy the setup, add the cache designs, generate the SRAM configuration
prepare() {   # prepare <from> <to> <design>
    rsync -a --exclude 'synthDC/runs' --exclude 'synthDC/work' --exclude 'synthDC/alib*' "$1/" "$2/" || return 1
    tar -xzf "$pack" -C "$2" || return 1
    ( cd "$2" && WALLY=$2 perl bin/derivgen.pl > /dev/null ) || return 1
    [ -f "$2/config/deriv/syn_sram_rv64imc_qx_$3/config.vh" ] || { echo "$2: configuration $3 was not generated"; return 1; }
}

# start RTL Architect or Design Compiler in a prepared folder, with the settings of the reference runs
start_ra() {   # start_ra <folder> <design>
    ( cd "$1/synthDC" && env WALLY="$1" PATH="$1/bin:$PATH" nohup make rtlarch DESIGN=wallypipelinedcore \
        CONFIG=syn_sram_rv64imc_qx_$2 TECH=saed32 FREQ=1000 USESRAM=1 RTLARCH_MODE=full SAIFPOWER=0 \
        > rtlarch.out 2>&1 & )
    echo "start RTL Architect  $(basename "$1")  (log: $1/synthDC/rtlarch.out)"
}
start_dc() {   # start_dc <folder> <design>: tutorial flags, MAXOPT=1, one core
    ( cd "$1/synthDC" && env -u MAXCORES WALLY="$1" PATH="$1/bin:$PATH" nohup make synth \
        DESIGN=wallypipelinedcore CONFIG=syn_sram_rv64imc_qx_$2 TECH=saed32psyn FREQ=1000 USESRAM=1 MAXOPT=1 \
        SAIFPOWER=0 > synth.out 2>&1 & )
    echo "start Design Compiler $(basename "$1")  (log: $1/synthDC/synth.out)"
}
run() {        # run <ra|dc> <setup folder> <new folder> <design>
    if [ -e "$3" ]; then echo "skip  $3 exists already"
    elif [ ! -d "$2" ]; then echo "missing $2: $3 not started"
    elif prepare "$2" "$3" "$4"; then start_$1 "$3" "$4"
    fi
}

if [ "$what" = base ]; then
    command -v rtl_shell > /dev/null && command -v dc_shell-xg-t > /dev/null || { echo "tools not found: run 'source ~/.tcshrc' first"; exit 1; }
    # the two setups must be the baseline core
    for f in "$HOME/cvw_ra" "$HOME/cvw"; do
        [ ! -e "$f/src/mdu/xqmac.sv" ] || { echo "$f has the extended RTL (xqmac.sv): it is not a baseline setup"; exit 1; }
    done
    run ra "$HOME/cvw_ra" "$HOME/ra_base_c64" c64
    run dc "$HOME/cvw"    "$HOME/dc_base_c64" c64
    exit 0
fi

for d in $designs; do
    [ "$what" = dc ] || run ra "$HOME/cvw_ra_x" "$HOME/ra_$d" "$d"
    [ "$what" = ra ] || run dc "$HOME/cvw_ext"  "$HOME/dc_$d" "$d"
done
