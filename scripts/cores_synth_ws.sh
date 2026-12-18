#!/usr/bin/env bash
# Synthesize every core and two more data caches on the EE workstation, in one batch with identical settings
# (same workstation, same flags as the earlier runs). Run it in the home folder after copying the archives of
# scripts/cores_pack.sh and this script there:
#   bash cores_synth_ws.sh check               only check the setups and archives, start nothing
#   bash cores_synth_ws.sh [ra|dc|all] [design ...]
# Designs (default: all five):
#   base     baseline core (B0, B1), default cache (64 KB 16-way, 64-byte lines)        ra_core_base,   dc_core_base
#   x1       core with qmac8 only (X1), default cache                                    ra_core_x1,     dc_core_x1
#   x2       core with qmac8 and qreq (X2), default cache                                ra_core_x2,     dc_core_x2
#   cvwdef   X2 core, 16 KB 4-way 64-byte lines (CV-Wally's own rv64gc cache)             ra_core_cvwdef, dc_core_cvwdef
#            (data cache only: the instruction cache stays at the default 64 KB)
# Both caches at CV-Wally's rv64gc size (instruction and data cache 16 KB 4-way), not in the default list either:
#   base16 x1_16 x2_16   the three cores                                                  dc_core_base16, ...
# and, not in the default list, the data caches of the cache study (X2 core, 128-byte lines):
#   c64 c128 c256 c64w8 c128w8 c256w8      64, 128, 256 KB, 4-way and 8-way (the w8 ones)       ra_core_c64, dc_core_c64, ...
# The three cores use only the memory wrappers of the course tutorial: their default cache has 4 KB ways, so all arrays
# have 64 entries. Only cvwdef takes the cache study's files (cache_designs2.tar.gz).
# Setups needed in $HOME, each prepared with the course tutorial (sections 3 to 5) and with its libraries built:
#   ~/cvw (Design Compiler) and ~/cvw_ra (RTL Architect): baseline core
#   ~/cvw_ext (Design Compiler) and ~/cvw_ra_x (RTL Architect): core with qmac8 and qreq
# A run folder is a copy of its setup with the archives unpacked over it. Each gets PROVENANCE.txt with the checksums of
# the RTL files it was built from.
set -u
cd "$HOME" || exit 1
mode=${1:-all}
[ $# -gt 0 ] && shift
case "$mode" in all|ra|dc|check) ;; *) echo "usage: bash cores_synth_ws.sh [check|ra|dc|all] [base x1 x2 cvwdef base16 x1_16 x2_16 c64 c128 c256 c64w8 c128w8 c256w8]"; exit 1 ;; esac
designs=${*:-base x1 x2 cvwdef}

caches=$HOME/cache_designs2.tar.gz; rtl1=$HOME/rtl_x1.tar.gz; rtl2=$HOME/rtl_x2.tar.gz
for f in "$caches" "$rtl1" "$rtl2"; do [ -f "$f" ] || { echo "$f is missing (copy it from the Mac)"; exit 1; }; done
: "${SAED32:?SAED32 is not set: run 'source ~/.tcshrc' first}"
command -v rtl_shell > /dev/null || { echo "rtl_shell not found: run 'source ~/.tcshrc' first"; exit 1; }
command -v dc_shell-xg-t > /dev/null || { echo "dc_shell-xg-t not found: run 'source ~/.tcshrc' first"; exit 1; }
# some workstations cannot start Design Compiler (library error on ws21)
if echo exit | dc_shell-xg-t -64bit 2>&1 | grep -q "symbol lookup error"; then echo "Design Compiler does not start on $(hostname): use another workstation"; exit 1; fi

setup_of() {    # setup_of <tool> <design>: the prepared tree a run folder is copied from
    case "$2" in base|base16) [ "$1" = ra ] && echo "$HOME/cvw_ra" || echo "$HOME/cvw" ;;
                 *)    [ "$1" = ra ] && echo "$HOME/cvw_ra_x" || echo "$HOME/cvw_ext" ;; esac
}
config_of() {   # config_of <design>: CV-Wally configuration name; the default cache is syn_sram_rv64imc_qx itself
    case "$1" in base|x1|x2) echo syn_sram_rv64imc_qx ;; cvwdef) echo syn_sram_rv64imc_qx_s16w4l64 ;;
                 base16|x1_16|x2_16) echo syn_sram_rv64imc_qx_i16d16 ;;
                 c64|c128|c256|c64w8|c128w8|c256w8) echo syn_sram_rv64imc_qx_$1 ;;
                 *) echo "unknown design $1" >&2; return 1 ;; esac
}

# the setups must hold what their names say
[ ! -e "$HOME/cvw/src/mdu/xqmac.sv" ] && [ ! -e "$HOME/cvw_ra/src/mdu/xqmac.sv" ] || { echo "~/cvw or ~/cvw_ra has xqmac.sv: they must be baseline setups"; exit 1; }
[ -e "$HOME/cvw_ext/src/mdu/xqmac.sv" ] && [ -e "$HOME/cvw_ra_x/src/mdu/xqmac.sv" ] || { echo "~/cvw_ext or ~/cvw_ra_x has no xqmac.sv: they must hold the extended core"; exit 1; }
[ -e "$HOME/cvw_ra/synthDC/lib/ndm/saed32sram_base_frame_timing.ndm" ] && [ -e "$HOME/cvw_ra_x/synthDC/lib/ndm/saed32sram_base_frame_timing.ndm" ] \
    || { echo "an RTL Architect setup has no SRAM NDM library"; exit 1; }
echo "setups and archives are in place on $(hostname)"
[ "$mode" != check ] || exit 0

prepare() {     # prepare <tool> <design> <folder>
    local tool=$1 d=$2 dir=$3 cfg; cfg=$(config_of "$d") || return 1
    rsync -a --exclude 'synthDC/runs' --exclude 'synthDC/work' --exclude 'synthDC/alib*' "$(setup_of "$tool" "$d")/" "$dir/" || return 1
    case "$d" in cvwdef|c64|c128|c256|c64w8|c128w8|c256w8) tar -xzf "$caches" -C "$dir" || return 1 ;; esac      # the cache study's memories and configurations
    case "$d" in x1|x1_16) tar -xzf "$rtl1" -C "$dir" || return 1 ;;
                 base|base16) ;;
                 *) tar -xzf "$rtl2" -C "$dir" || return 1 ;; esac
    # the 16 KB designs are the default configuration with 4 instead of 16 ways in both caches (way size stays 4 KB)
    case "$d" in base16|x1_16|x2_16)
        printf '\nderiv %s syn_sram_rv64imc_qx\nICACHE_NUMWAYS 32%s\nDCACHE_NUMWAYS 32%s\n' "$cfg" "'d4" "'d4" \
            >> "$dir/config/derivlist.txt" || return 1 ;; esac
    ( cd "$dir" && WALLY=$dir perl bin/derivgen.pl > /dev/null ) || return 1
    [ -f "$dir/config/deriv/$cfg/config.vh" ] || { echo "$dir: configuration $cfg was not generated"; return 1; }
    case "$d" in base16|x1_16|x2_16)
        [ "$(grep -cE "^localparam .*[ID]CACHE_NUMWAYS *= *32'd4;" "$dir/config/deriv/$cfg/config.vh")" = 2 ] \
            || { echo "$dir: $cfg does not have 4 ways in both caches"; return 1; } ;; esac
    # the cores differ in these files; the checksums go into the run folder
    ( cd "$dir" && { echo "design $d, configuration $cfg, tool $tool, host $(hostname), $(date)"
                     md5sum src/ieu/controller.sv src/ieu/regfile.sv src/mdu/mdu.sv src/wally/wallypipelinedcore.sv \
                            src/generic/mem/ram1p1rwbe.sv src/generic/mem/ram1p1rwe.sv
                     md5sum src/mdu/xqmac.sv 2>/dev/null || echo "no src/mdu/xqmac.sv"
                     grep -E "[ID]CACHE_(NUMWAYS|WAYSIZEINBYTES|LINELENINBITS)|DTIM_SUPPORTED" "config/deriv/$cfg/config.vh"; } > PROVENANCE.txt )
    # a core without qreq must not mention it
    case "$d" in base|x1|base16|x1_16) ! grep -rqi qreq "$dir/src/mdu" "$dir/src/ieu" || { echo "$dir: qreq found in a core that must not have it"; return 1; } ;; esac
}
# Each run gets its own session without a terminal (setsid). nohup alone is not enough: Design Compiler stops with
# "Process terminated by hangup" when the ssh session that started it closes.
detach=$(command -v setsid || true)
start() {       # start <tool> <design> <folder>
    local tool=$1 d=$2 dir=$3 cfg; cfg=$(config_of "$d")
    if [ "$tool" = ra ]; then
        ( cd "$dir/synthDC" && env WALLY="$dir" PATH="$dir/bin:$PATH" $detach nohup make rtlarch DESIGN=wallypipelinedcore \
            CONFIG=$cfg TECH=saed32 FREQ=1000 USESRAM=1 RTLARCH_MODE=full SAIFPOWER=0 > rtlarch.out 2>&1 < /dev/null & )
    else
        ( cd "$dir/synthDC" && env -u MAXCORES WALLY="$dir" PATH="$dir/bin:$PATH" $detach nohup make synth DESIGN=wallypipelinedcore \
            CONFIG=$cfg TECH=saed32psyn FREQ=1000 USESRAM=1 MAXOPT=1 SAIFPOWER=0 > synth.out 2>&1 < /dev/null & )
    fi
    echo "started $tool $d  ($dir, log: $dir/synthDC/$([ "$tool" = ra ] && echo rtlarch.out || echo synth.out))"
}
for d in $designs; do
    config_of "$d" > /dev/null || exit 1
    for tool in ra dc; do
        [ "$mode" = all ] || [ "$mode" = "$tool" ] || continue
        dir=$HOME/${tool}_core_$d
        if [ -e "$dir" ]; then echo "skip  $dir exists already"
        elif prepare "$tool" "$d" "$dir"; then start "$tool" "$d" "$dir"
        else echo "FAILED to prepare $dir"; fi
    done
done
