#!/usr/bin/env bash
# Build one test program from tests/ for CVW (-DRTL_SIM) and run it with Verilator
#   bash scripts/rtl_test.sh tests/test_isa_qmac8.c   or  make rtltest TEST=tests/test_isa_qmac8.c   (another output folder: OUT=results/cores)
set -eu
test=${1:?usage: rtl_test.sh tests/<name>.c}
export WALLY=${WALLY:-$HOME/WM/cvw}
export PATH=$WALLY/bin:$PATH
export JOBS=${JOBS:-8}
core=${CORE:-rv64imc_qx}
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
name=$(basename "$test" .c)
out=${OUT:-results/rtl}
mkdir -p build "$out"
riscv64-unknown-elf-gcc -O2 -march=rv64imc_zicsr -mabi=lp64 -mcmodel=medany -ffreestanding -fno-builtin \
    -fno-tree-loop-distribute-patterns -nostdlib -nostartfiles -Wall -Wextra -Isrc/runtime -Isrc/kernels \
    -DRTL_SIM ${EXTRA:-} -T src/runtime/linker.ld -Wl,--no-warn-rwx-segments \
    -o "build/${name}_rtl.elf" src/runtime/startup.S src/runtime/runtime.c "$test"
echo "running $name on $core ..."
wsim $core "$root/build/${name}_rtl.elf" -s verilator > "build/${name}_rtl.log" 2>&1 || true
awk '/^Running 1 test/{f=1; next} f{print} f && /^(PASS|FAIL)$/{exit}' "build/${name}_rtl.log" > "$out/$name.txt"
if grep -qx PASS "$out/$name.txt"; then
    echo "PASS  -> $out/$name.txt"
else
    echo "FAILED, see build/${name}_rtl.log"
    exit 1
fi
