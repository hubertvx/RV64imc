#!/usr/bin/env python3
"""
Make one archive to copy to the EDA workstation: one version of CV-Wally with the synthesis flow already
applied. Nothing has to be edited on the workstation or pushed to git.

  python3 scripts/synth_package.py --name baseline --ref main        # core without the custom instructions
  python3 scripts/synth_package.py --name xqmac    --ref <branch>    # core with qmac8 and qreq, later
  add --nthucad for the NTHUCAD (ic*) machines instead of the EE workstation

Output: build/synth_<name>.tar.gz
"""

import argparse
import io
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
EDA = ROOT / "docs" / "EDA Scripts"
CONFIG = "rv64imc_qx"
SRAM_WRAPPERS = [
    "ram1p1rwbe_64x44",
    "ram1p1rwbe_64x128",
    "ram2p1r1wbe_64x32",
    "ram2p1r1wbe_1024x68",
]


def replace(path, old, new):
    text = path.read_text()
    if text.count(old) != 1:
        sys.exit(f"{path}: expected one {old!r}, found {text.count(old)}")
    path.write_text(text.replace(old, new))


def tutorial_sram_blocks():
    """The `ifdef SAED32_SRAM ... `endif blocks of the tutorial, keyed by wrapper name."""
    md = (EDA / "Workstation_EDA_Tutorial.md").read_text()
    blocks = {}
    for name in SRAM_WRAPPERS:
        m = re.search(rf"{name}\.sv\s*\n\s*```[a-z]*\n(.*?)\n\s*```", md, re.S)
        if not m:
            sys.exit(f"tutorial: no code block for {name}.sv")
        lines = m.group(1).splitlines()
        indent = min(len(l) - len(l.lstrip()) for l in lines if l.strip())
        blocks[name] = "\n".join(l[indent:] for l in lines)
    return blocks


def apply_flow(core, nthucad):
    """Apply section 4 of the tutorial to one copy of CV-Wally."""
    syn = core / "synthDC"
    shutil.copy(EDA / ".synopsys_dc.setup", syn / ".synopsys_dc.setup")
    shutil.copy(EDA / "synth.tcl", syn / "scripts" / "synth.tcl")

    if nthucad:  # swap the commented library block
        setup = syn / ".synopsys_dc.setup"
        out, mode = [], None
        for line in setup.read_text().splitlines():
            s = line.strip()
            if "following is for EE Workstation" in s:
                mode = "ee"
            elif "NTHUCAD uncomment these" in s:
                mode = "nthu"
            elif mode and s.startswith("# ----"):
                mode = None
            elif mode == "ee" and s.startswith("set "):
                line = line.replace("set ", "# set ", 1)
            elif mode == "nthu" and s.startswith("# set "):
                line = line.replace("# set ", "set ", 1)
            out.append(line)
        setup.write_text("\n".join(out) + "\n")

    wrapper = syn / "scripts" / "wrapperGen.py"
    replace(
        wrapper,
        "with open(fin_path) as fin:",
        'with open(fin_path, encoding="utf-8") as fin:',
    )
    replace(
        wrapper,
        'with open(wrapperPath, "w") as fout:',
        'with open(wrapperPath, "w", encoding="utf-8") as fout:',
    )

    mk = syn / "Makefile"
    rundc = (
        "rundc:\n"
        "ifneq ($(filter $(TECH),tsmc28psyn saed32psyn),)\n"
        "\tdc_shell-xg-t -64bit -topographical_mode -f scripts/$(NAME).tcl | tee $(OUTPUTDIR)/$(NAME).out\n"
        "else\n"
        "\tdc_shell-xg-t -64bit -f scripts/$(NAME).tcl | tee $(OUTPUTDIR)/$(NAME).out\n"
        "endif\n"
    )
    text, n = re.subn(
        r"^rundc:\n.*?^endif\n", lambda m: rundc, mk.read_text(), flags=re.S | re.M
    )
    if n != 1:
        sys.exit("synthDC/Makefile: rundc target not found")
    mk.write_text(text)

    for name, block in tutorial_sram_blocks().items():
        path = core / "src" / "generic" / "mem" / f"{name}.sv"
        text = path.read_text()
        # the vendor instance: from "TS..28.. sramIP(" to the first ");"
        m = re.search(
            r"^[ \t]*TS\w*28HPCP\w+ sramIP\(.*?\);[^\n]*\n", text, re.S | re.M
        )
        if not m:
            sys.exit(f"{path}: vendor SRAM instance not found")
        head = block.split("`else")[
            0
        ]  # the SAED32 branch of the tutorial; keep the original as `else
        path.write_text(
            text[: m.start()]
            + head
            + "`else\n"
            + m.group(0)
            + "`endif\n"
            + text[m.end() :]
        )


RUN_SH = r"""#!/usr/bin/env bash
# Run on the workstation, inside the unpacked directory:
#     bash run_synth.sh           target 1000 MHz
#     bash run_synth.sh 500       another target in MHz
# The SAED32 and Synopsys environment must be set up first (tutorial section 3).
set -u
FREQ=${1:-1000}
PKG=$(cd "$(dirname "$0")" && pwd)
: "${SAED32:?set SAED32 first (tutorial section 3)}"
command -v dc_shell-xg-t >/dev/null || { echo "dc_shell-xg-t not found: source the synthesis setup first"; exit 1; }
export WALLY="$PKG/core"
mkdir -p "$PKG/reports"
echo "synthesis of @NAME@ at $FREQ MHz started $(date)"
( cd "$WALLY/synthDC" && PATH="$WALLY/bin:$PATH" make synth DESIGN=wallypipelinedcore CONFIG=syn_sram_@CONFIG@ \
      TECH=saed32psyn FREQ=$FREQ USESRAM=1 MAXOPT=0 SAIFPOWER=0 ) > "$PKG/reports/@NAME@_$FREQ.log" 2>&1
latest=$(ls -td "$WALLY"/synthDC/runs/*syn_sram_@CONFIG@_orig_* 2>/dev/null | head -1)
if [ -n "$latest" ] && [ -f "$latest/reports/area.rep" ]; then
    rm -rf "$PKG/reports/@NAME@_$FREQ"
    cp -r "$latest/reports" "$PKG/reports/@NAME@_$FREQ"
    tar -czf "$PKG/synth_reports_@NAME@.tar.gz" -C "$PKG" reports
    echo "finished $(date). Copy synth_reports_@NAME@.tar.gz back to the Mac."
else
    echo "FAILED $(date). Send me the last 50 lines of reports/@NAME@_$FREQ.log"
    exit 1
fi
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True, help="baseline or xqmac")
    ap.add_argument(
        "--ref", required=True, help="commit or branch of the CV-Wally fork"
    )
    ap.add_argument("--wally", default=str(pathlib.Path.home() / "WM" / "cvw"))
    ap.add_argument("--nthucad", action="store_true")
    args = ap.parse_args()
    wally = pathlib.Path(args.wally)

    pkg = ROOT / "build" / f"synth_{args.name}"
    core = pkg / "core"
    shutil.rmtree(pkg, ignore_errors=True)
    core.mkdir(parents=True)
    commit = subprocess.run(
        ["git", "-C", str(wally), "rev-parse", "--short", args.ref],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()
    archive = subprocess.run(
        [
            "git",
            "-C",
            str(wally),
            "archive",
            args.ref,
            "src",
            "synthDC",
            "bin",
            "config",
        ],
        capture_output=True,
        check=True,
    )
    with tarfile.open(fileobj=io.BytesIO(archive.stdout)) as tar:
        tar.extractall(core)  # our own git archive

    if not (core / "config" / CONFIG / "config.vh").exists():
        sys.exit(f"{args.ref}: config/{CONFIG} is not in that commit")
    subprocess.run(
        ["perl", str(wally / "bin" / "derivgen.pl")],
        env={"WALLY": str(core), "PATH": "/usr/bin:/bin"},
        check=True,
        capture_output=True,
    )
    if not (core / "config" / "deriv" / f"syn_sram_{CONFIG}" / "config.vh").exists():
        sys.exit(
            f"syn_sram_{CONFIG} was not derived: is it listed in config/derivlist.txt?"
        )
    apply_flow(core, args.nthucad)

    (pkg / "run_synth.sh").write_text(
        RUN_SH.replace("@NAME@", args.name).replace("@CONFIG@", CONFIG)
    )
    (pkg / "PACKAGE.txt").write_text(
        f"name {args.name}\nCV-Wally commit {commit} ({args.ref})\n"
        f"libraries {'NTHUCAD' if args.nthucad else 'EE workstation'}\n"
    )
    out = ROOT / "build" / f"synth_{args.name}.tar.gz"
    with tarfile.open(out, "w:gz") as tar:
        tar.add(pkg, arcname=f"synth_{args.name}")
    print(
        f"wrote {out.relative_to(ROOT)}  ({out.stat().st_size / 1e6:.1f} MB, CV-Wally {commit}, "
        f"{'NTHUCAD' if args.nthucad else 'EE workstation'})"
    )


if __name__ == "__main__":
    main()
