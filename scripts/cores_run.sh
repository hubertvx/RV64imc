#!/usr/bin/env bash
# Run every version on the core it belongs to, all with the default cache of the rv64imc_qx core
# (64 KB instruction and data cache, 16-way, 64-byte lines):
#   B0 and B1 on the baseline core        ($BASE_WALLY, default ~/WM/cvw_base)   bash scripts/setup_cvw.sh baseline ~/WM/cvw_base
#   X1        on the qmac8-only core      ($X1_WALLY,   default ~/WM/cvw_x1)     bash scripts/setup_cvw.sh qmac8 ~/WM/cvw_x1
#   X2        on the extended core        ($X2_WALLY,   default ~/WM/cvw_x2)     bash scripts/setup_cvw.sh extended ~/WM/cvw_x2
#   bash scripts/cores_run.sh
# First the tests of each core (the script stops at the first failure), then the layer and microbenchmark runs.
# Output: results/cores/ and a table that compares the cycles with the runs of 16 Dec, which used the same cores and
# the same cache. B0 and B1 must say "same"; X1 and X2 say "DIFFERENT" after the change that removed the third register
# read port of qmac8 (the numbers of 16 Dec belong to the old qmac8).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
base=${BASE_WALLY:-$HOME/WM/cvw_base}
x1=${X1_WALLY:-$HOME/WM/cvw_x1}
x2=${X2_WALLY:-$HOME/WM/cvw_x2}
export OUT=results/cores
export JOBS=${JOBS:-8}

# the trees must hold the RTL they are named after, and the default cache
[ -d "$base/src" ] && [ ! -e "$base/src/mdu/xqmac.sv" ]                         || { echo "$base is not a baseline core"; exit 1; }
[ -e "$x1/src/mdu/xqmac.sv" ] && ! grep -rqi qreq "$x1/src"                     || { echo "$x1 is not a qmac8-only core"; exit 1; }
[ -e "$x2/src/mdu/xqmac.sv" ] && grep -q QreqD "$x2/src/ieu/controller.sv"      || { echo "$x2 is not the extended core"; exit 1; }
# qmac8 does not read rd any more: a tree made before 21 Dec still has the third register read port (ForwardCE) and must be rebuilt
for t in "$x1" "$x2"; do
    ! grep -rq ForwardCE "$t/src" || { echo "$t has the old RTL with a third register read port: rebuild it with scripts/setup_cvw.sh"; exit 1; }
done
for t in "$base" "$x1" "$x2"; do
    grep -q "DCACHE_NUMWAYS = 32'd16;" "$t/config/rv64imc_qx/config.vh" \
        && grep -q "DCACHE_WAYSIZEINBYTES = 32'd4096;" "$t/config/rv64imc_qx/config.vh" \
        && grep -q "DCACHE_LINELENINBITS = 32'd512;" "$t/config/rv64imc_qx/config.vh" \
        || { echo "$t: the data cache is not the default one (16-way, 4096-byte ways, 64-byte lines)"; exit 1; }
    rm -rf "$t/sim/verilator/wkdir/rv64imc_qx_testbench"        # rebuild from the RTL: file dates on this Mac cannot be trusted
done
mkdir -p "$OUT"
rm -f build/*_rtl.elf.memfile

run() {     # run <tree> <command...>
    local tree=$1; shift
    WALLY=$tree PATH=$tree/bin:$PATH "$@"
}

echo "tests on the baseline core   $(date '+%H:%M')"
run "$base" bash scripts/rtl_test.sh tests/smoke_runtime.c
echo "tests on the qmac8-only core $(date '+%H:%M')"
# the results of the tests on the qmac8-only core go to results/cores/x1core/, so the same tests on the extended core do not overwrite them
OUT=$OUT/x1core run "$x1" bash scripts/rtl_test.sh tests/test_isa_qmac8.c
OUT=$OUT/x1core EXTRA=-DNO_QREQ run "$x1" bash scripts/rtl_test.sh tests/test_hazard.c       # 36 checks: the qreq ones cannot run here
echo "tests on the extended core   $(date '+%H:%M')"
run "$x2" bash scripts/rtl_test.sh tests/test_isa_qmac8.c
run "$x2" bash scripts/rtl_test.sh tests/test_isa_qreq.c
run "$x2" bash scripts/rtl_test.sh tests/test_hazard.c

for c in b0 b1; do echo "layers $c on the baseline core   $(date '+%H:%M')"; run "$base" bash scripts/measure.sh $c; done
echo "layers x1 on the qmac8-only core   $(date '+%H:%M')"; run "$x1" bash scripts/measure.sh x1
echo "layers x2 on the extended core     $(date '+%H:%M')"; run "$x2" bash scripts/measure.sh x2

python3 - <<'PY'
import re, pathlib
def cycles(path):
    t = pathlib.Path(path).read_text()
    g = [int(x) for x in re.findall(r"^CYCLES: (\d+)", t, re.M)]
    m = re.search(r"GEMM_CYCLES: (\d+)", t)
    return (sum(g) if g else None), (int(m.group(1)) if m else None)
# 16 Dec runs with the same cores and cache (git: step-04 for B0 and B1, step-11 for X1, step-14 for X2)
before = {"b0": (34691895, 198186), "b1": (20241425, 112163), "x1": (4798550, 19994), "x2": (4290747, 19994)}
core = {"b0": "baseline", "b1": "baseline", "x1": "qmac8-only", "x2": "extended"}
print(f"\n{'':4}{'core':>12}{'two layers':>16}{'16 Dec':>14}{'micro gemm':>14}{'16 Dec':>10}")
for c in ("b0", "b1", "x1", "x2"):
    two = cycles(f"results/cores/layers_{c}.txt")[0]
    micro = cycles(f"results/cores/micro_{c}.txt")[1]
    ok = "same" if (two, micro) == before[c] else "DIFFERENT"
    print(f"{c:4}{core[c]:>12}{two:>16,}{before[c][0]:>14,}{micro:>14,}{before[c][1]:>10,}   {ok}")
b0 = cycles("results/cores/layers_b0.txt")[0]
print("\nspeedup over B0 on two layers: " + "  ".join(f"{c} {b0 / cycles(f'results/cores/layers_{c}.txt')[0]:.2f}x" for c in ("b1", "x1", "x2")))
PY
echo "all done  $(date '+%H:%M')"
