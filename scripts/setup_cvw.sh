#!/usr/bin/env bash
# download CV-Wally, go to the commit the project started from, and apply the patches in src/cvw/.
set -eu

commit=80368f45c89bd8e384221368d422eba367b9aa52
source=${CVW_SOURCE:-https://github.com/openhwfoundation/cvw.git}
core=${1:-extended}
case "$core" in
    extended) dest=${2:-$HOME/cvw_rv64imc} ;;
    baseline) dest=${2:-$HOME/cvw_rv64imc_base} ;;
    *) echo "usage: bash scripts/setup_cvw.sh [extended|baseline] [folder]"; exit 1 ;;
esac

root=$(cd "$(dirname "$0")/.." && pwd)
patches=$root/src/cvw
for f in 01_core_and_cache.patch 02_xqmac.patch 03_scratchpad.patch; do
    [ -f "$patches/$f" ] || { echo "missing $patches/$f"; exit 1; }
done
command -v git > /dev/null || { echo "git is not installed"; exit 1; }
[ ! -e "$dest" ] || { echo "$dest exists already: remove it or name another folder"; exit 1; }

echo "downloading CV-Wally to $dest (several hundred MB) ..."
git clone --quiet --no-checkout "$source" "$dest"
cd "$dest"
dest=$(pwd)
git checkout --quiet "$commit"

git apply --whitespace=nowarn "$patches/01_core_and_cache.patch"
if [ "$core" != baseline ]; then
    git apply --whitespace=nowarn "$patches/02_xqmac.patch"
    git apply --whitespace=nowarn "$patches/03_scratchpad.patch"      # extension: scratchpad configurations
fi

# the SRAM configurations used for synthesis are generated from config/derivlist.txt
if command -v perl > /dev/null && WALLY=$dest perl bin/derivgen.pl > /dev/null 2>&1 \
    && [ -f config/deriv/syn_sram_rv64imc_qx_c64/config.vh ]; then
    echo "synthesis configurations generated"
else
    echo "note: could not generate the synthesis configurations; later run:  perl bin/derivgen.pl"
fi

echo
echo "ready: $core core in $dest"
echo "next:  export WALLY=$dest          (tcsh: setenv WALLY $dest)"
echo "       for simulation and synthesis, see src/cvw/README.md"
