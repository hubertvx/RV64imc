#!/usr/bin/env bash
# Run the two cycle benchmarks of one configuration on CVw (Verilator) and keep what the programs print.
#   bash scripts/measure.sh b0          or:  make CONFIG=b0 measure
# Output: results/rtl/layers_<config>.txt and results/rtl/micro_<config>.txt  (another folder: OUT=results/cores)
set -eu
config=${1:?usage: measure.sh b0, b1, x1 or x2}
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH          # wsim and CV-Wally's own elf2hex
export JOBS=${JOBS:-8}
core=${CORE:-rv64imc_qx}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
out=${OUT:-results/rtl}

make --no-print-directory CONFIG=$config RTL=1 layers micro
mkdir -p "$out"
for program in layers micro; do
    name=${program}_$config
    echo "running $name on $core ..."
    wsim $core "$root/build/${name}_rtl.elf" -s verilator > "build/${name}_rtl.log" 2>&1 || true
    # keep program's output: from wsim's "Running 1 test" line to PASS or FAIL
    awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/${name}_rtl.log" > "$out/$name.txt"
    if grep -qx PASS "$out/$name.txt"; then
        echo "PASS  -> $out/$name.txt"
    else
        echo "FAILED, see build/${name}_rtl.log"
        exit 1
    fi
done
