#!/usr/bin/env bash
# Make the three archives the EE workstation needs for scripts/cores_synth_ws.sh. Run on the Mac:
#   bash scripts/cores_pack.sh
#   cache_designs2.tar.gz  the cache memories and configurations of the cache study: the six 4-way and 8-way designs and
#                          the data cache of CV-Wally's own rv64gc configuration (16 KB, 4-way, 64-byte lines)
#   rtl_x1.tar.gz          the RTL of the core with qmac8 only         (tree of setup_cvw.sh qmac8)
#   rtl_x2.tar.gz          the RTL of the core with qmac8 and qreq     (tree of setup_cvw.sh extended)
# The archives hold files at the paths they have in CV-Wally and are unpacked over a copy of a prepared setup.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
x1tree=${X1_WALLY:-$HOME/WM/cvw_x1}         # bash scripts/setup_cvw.sh qmac8 ~/WM/cvw_x1
x2tree=${X2_WALLY:-$HOME/WM/cvw_x2}         # bash scripts/setup_cvw.sh extended ~/WM/cvw_x2
cache=${CACHE_WALLY:-$HOME/WM/cvw_study}     # the tree with the cache memories and configurations (setup_cvw.sh study)
for t in "$x1tree" "$x2tree" "$cache"; do
    ! grep -rq ForwardCE "$t/src" || { echo "$t has the old RTL with a third register read port: rebuild it with scripts/setup_cvw.sh"; exit 1; }
done
out=$root/build/cores_pack
rm -rf "$out"; mkdir -p "$out/cache" "$out/x1" "$out/x2" "$out/scratch/config"

# 1. cache designs: the files of the earlier pack ...
( cd "$cache" && tar -cf - src/generic/mem/ram1p1rwbe.sv src/generic/mem/ram1p1rwe.sv src/generic/mem/ram1p1rwbe_banked.sv \
    config/derivlist.txt $(for c in c64 c128 c256 c64w8 c128w8 c256w8; do echo config/rv64imc_qx_$c; done) ) | tar -xf - -C "$out/cache"
# ... and the configuration of CV-Wally's own data cache, made the same way as for the simulation (scripts/rtl_config.py)
cp -R "$cache/config/rv64gc" "$out/scratch/config/"
python3 "$root/scripts/rtl_config.py" "$out/scratch" rv64imc_qx_s16w4l64 "DCACHE_NUMWAYS=32'd4" "DCACHE_WAYSIZEINBYTES=32'd4096" "DCACHE_LINELENINBITS=32'd512" > /dev/null
cp -R "$out/scratch/config/rv64imc_qx_s16w4l64" "$out/cache/config/"
grep -q "deriv syn_sram_rv64imc_qx_s16w4l64 " "$out/cache/config/derivlist.txt" \
    || printf '\nderiv syn_sram_rv64imc_qx_s16w4l64 rv64imc_qx_s16w4l64\nUSE_SRAM 1\n' >> "$out/cache/config/derivlist.txt"
tar -czf "$root/build/cache_designs2.tar.gz" -C "$out/cache" .

# 2. the RTL of the two cores, from the trees made by setup_cvw.sh (qmac8 = patches 1 + 2a, extended = 1 + 2a + 2b)
files="src/mdu/xqmac.sv src/mdu/mdu.sv src/ieu/controller.sv src/ieu/regfile.sv src/ieu/datapath.sv src/ieu/ieu.sv src/wally/wallypipelinedcore.sv"
for pair in x1:$x1tree x2:$x2tree; do
    d=${pair%%:*}; tree=${pair##*:}
    for f in $files; do mkdir -p "$out/$d/$(dirname "$f")"; cp "$tree/$f" "$out/$d/$f"; done
    tar -czf "$root/build/rtl_$d.tar.gz" -C "$out/$d" src
done
grep -qi qreq "$out/x1/src/mdu/xqmac.sv" && { echo "x1 RTL contains qreq"; exit 1; }
grep -qi qreq "$out/x2/src/mdu/xqmac.sv" || { echo "x2 RTL has no qreq"; exit 1; }

echo; ls -l "$root"/build/cache_designs2.tar.gz "$root"/build/rtl_x1.tar.gz "$root"/build/rtl_x2.tar.gz
echo; echo "checksums of xqmac.sv (compare with the workstation folders; the script prints them too):"
md5 -r "$out/x1/src/mdu/xqmac.sv" "$out/x2/src/mdu/xqmac.sv" | sed "s|$out/||"
echo; echo "copy to the workstation:"
echo "  scp -P 11922 build/cache_designs2.tar.gz build/rtl_x1.tar.gz build/rtl_x2.tar.gz scripts/cores_synth_ws.sh <account>@bigbird.ee.nthu.edu.tw:"
