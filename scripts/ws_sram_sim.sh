#!/usr/bin/env bash
# Runs ON THE WORKSTATION: RTL simulation with VCS where the cache and branch predictor arrays are the SAED32 SRAM macros,
# simulated with the library's own Verilog model.
#   source /usr/cadtool/user_setup/08-vcs.csh                 (tcsh, once per login)
#   bash ~/ws_sram_sim.sh build x2 x1 base                    make and compile one simulator per core
#   bash ~/ws_sram_sim.sh layers x2                           two layers, in this terminal (short test)
#   bash ~/ws_sram_sim.sh block x2 x1 b1 b0                   whole block, detached: you can log out
#   bash ~/ws_sram_sim.sh status                              what has finished, with cycles and the expected cycles
# Needs: the synthesis run folders ~/dc_core_{base,x1,x2} (CV-Wally with our RTL and the tutorial's SRAM wrappers) and
# ~/sram_progs.tar.gz (the programs, built on the Mac). Everything is made under ~/sram_vcs/.
set -u
work=$HOME/sram_vcs
model=${SAED32:-/usr/cadtool/ee6455/SAED32_EDK}/lib/sram/verilog/saed32sram.v
defines="+define+SAED32_SRAM +nospecify +notimingcheck -timescale=1ns/1ps +vcs+initreg+random"

core_of() { case "$1" in b0|b1|base) echo base ;; x1) echo x1 ;; x2) echo x2 ;; *) echo "unknown version $1" >&2; return 1 ;; esac; }

build() {       # build <core: base|x1|x2>
    local c=$1 src=$HOME/dc_core_$1 t=$work/tree_$1
    [ -d "$src/src" ] || { echo "$c: $src does not exist"; return 1; }
    [ -f "$model" ] || { echo "no SRAM model: $model"; return 1; }
    command -v vcs > /dev/null || { echo "vcs not found: run 'source /usr/cadtool/user_setup/08-vcs.csh' first"; return 1; }
    rm -rf "${t:?}"
    rsync -a --exclude 'synthDC' --exclude 'sim/verilator' --exclude 'sim/vcs/wkdir' --exclude 'sim/vcs/logs' \
          --exclude 'examples' "$src/" "$t/" || return 1
    local mem=$t/src/generic/mem f
    for f in ram1p1rwbe_64x128 ram1p1rwbe_64x44 ram2p1r1wbe_64x32 ram2p1r1wbe_1024x68; do
        grep -q 'ifdef SAED32_SRAM' "$mem/$f.sv" || { echo "$c: $mem/$f.sv has no SAED32 branch"; return 1; }
    done
    cp "$model" "$mem/saed32sram_model.sv" || return 1
    # the tutorial's two-port wrappers disable fully enabled writes (~|mask): disable only when every bit is masked
    sed -i -E 's/~\(\|(BWEB[A-Za-z]*(\[[^]]*\])?)\)/(\&\1)/g' "$mem/ram2p1r1wbe_64x32.sv" "$mem/ram2p1r1wbe_1024x68.sv"
    local cfg=$t/config/rv64imc_qx/config.vh
    sed -i 's/^localparam logic USE_SRAM = 0;/localparam logic USE_SRAM = 1;/' "$cfg"
    grep -q '^localparam logic USE_SRAM = 1;' "$cfg" || { echo "$c: USE_SRAM was not switched on"; return 1; }
    # the testbench dumps a test signature by reading the cache arrays by name; SRAM macros have no such name
    local fsm=$t/testbench/common/DCacheFlushFSM.sv
    sed -i -e "s/\.tag(testbench\.dut\..*\]),\$/.tag('0),/" -e "s/\.data(testbench\.dut\..*\]),\$/.data('0),/" \
        -e "s/\.valid(testbench\.dut\..*\]),\$/.valid(1'b0),/" -e "s/\.dirty(testbench\.dut\.core.*\]),\$/.dirty(1'b0),/" "$fsm"
    if grep -qE "^[[:space:]]*\.(tag|data|valid|dirty)\(testbench" "$fsm"; then echo "$c: signature dump not switched off"; return 1; fi
    echo "$c: compiling with VCS (log: $work/compile_$c.log) ..."
    WALLY=$t python3 "$t/sim/vcs/run_vcs" compile rv64imc_qx none --wkdir "$work/wk_$c" --define "$defines" \
        > "$work/compile_$c.log" 2>&1
    if [ -x "$work/wk_$c/sim_out" ]; then echo "$c: compiled"; else
        echo "$c: compile FAILED, first errors:"; grep -m5 -A6 -E '^Error|Traceback' "$work/compile_$c.log"; return 1; fi
}

simulate() {    # simulate <layers|block> <version>: output in $work/<kind>_<version>.out
    local kind=$1 v=$2 c; c=$(core_of "$2") || return 1
    local elf=$work/prog/${kind}_$v.elf out=$work/${kind}_$v.out
    [ -x "$work/wk_$c/sim_out" ] || { echo "$v: no simulator for core $c, run: bash ws_sram_sim.sh build $c"; return 1; }
    [ -f "$elf.memfile" ] || { echo "$v: $elf.memfile is missing"; return 1; }
    ( cd "$work/wk_$c" && ./sim_out +TEST=sram_${kind}_$v +ElfFile="$elf" +vcs+initreg+0 -no_save > "$out" 2>&1 )
}

cycles() {      # cycles <kind> <file>
    if [ "$1" = block ]; then awk '/BLOCK_CYCLES:/{for(i=1;i<NF;i++) if($i=="BLOCK_CYCLES:") print $(i+1)}' "$2"
    else awk '/^CYCLES:/{s+=$2} END{if (s) printf "%.0f\n", s}' "$2"; fi
}

status() {
    local kind v want got state
    printf '%-10s %-10s %-12s %s\n' run state cycles "expected (generic memory)"
    for kind in layers block; do
        for v in b0 b1 x1 x2; do
            local out=$work/${kind}_$v.out
            [ -f "$out" ] || continue
            case "$kind $v" in
                "layers b0") want=34691895 ;; "layers b1") want=20241425 ;; "layers x1") want=5830736 ;; "layers x2") want=5322939 ;;
                "block b0") want=960447501 ;; "block b1") want=500755062 ;; "block x1") want=141716167 ;; "block x2") want=133419615 ;;
            esac
            if grep -qx PASS "$out"; then state=PASS
            elif grep -qx FAIL "$out"; then state=FAIL
            elif pgrep -u "$USER" -f "TEST=sram_${kind}_$v" > /dev/null; then state=running
            else state=STOPPED; fi
            got=$(cycles "$kind" "$out")
            printf '%-10s %-10s %-12s %s\n' "${kind}_$v" "$state" "${got:--}" "$want"
        done
    done
}

mode=${1:-}; [ $# -gt 0 ] && shift
mkdir -p "$work/prog"
# unpack the programs once per archive: never while a run may be reading them
if [ -f "$HOME/sram_progs.tar.gz" ] && [ "$HOME/sram_progs.tar.gz" -nt "$work/prog/.unpacked" ]; then
    tar -xzf "$HOME/sram_progs.tar.gz" -C "$work/prog" && touch "$work/prog/.unpacked"
fi
case "$mode" in
    build)  for c in "$@"; do build "$(core_of "$c")" || exit 1; done ;;
    layers) for v in "$@"; do
                echo "$v: two layers, started $(date '+%H:%M')"; simulate layers "$v"; echo "$v: finished $(date '+%H:%M')"
            done; status ;;
    block)  detach=$(command -v setsid || true)
            for v in "$@"; do
                $detach nohup bash "$HOME/ws_sram_sim.sh" _one block "$v" > "$work/block_$v.run" 2>&1 < /dev/null &
                echo "started block $v (output: $work/block_$v.out)"
            done ;;
    _one)   simulate "$1" "$2" ;;
    status) status ;;
    *)      sed -n '2,11p' "$0"; exit 1 ;;
esac
