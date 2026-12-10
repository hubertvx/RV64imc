#!/usr/bin/env python3
"""Collect area and clock period from the synthesis reports of one folder into summary.csv, and the worst path of each run
into critical_paths.txt.

python3 scripts/synth_summary.py                    results/synth        (the first batch: 4-way and 8-way caches, scratchpad)
python3 scripts/synth_summary.py results/synth_cores   (baseline, qmac8-only and extended core, CV-Wally's cache, scratchpad)

Each run is a folder with area.rep, qor.rep and timing.rep. The maximum clock is 1 ns minus the worst slack, because
every run is constrained to 1 ns.
"""

import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "results" / "synth"
if not ROOT.is_absolute():
    ROOT = Path(__file__).resolve().parent.parent / ROOT
TARGET_NS = 1.0


def number(pattern, text):
    return float(re.search(pattern, text).group(1))


def worst_path(timing):
    """(slack, startpoint, endpoint) of the path with the most negative slack in timing.rep"""
    best, start, end = None, "?", "?"
    for line in timing.splitlines():
        m = re.match(r"\s*Startpoint:\s+(\S+)", line)
        if m:
            start = m.group(1)
        m = re.match(r"\s*Endpoint:\s+(\S+)", line)
        if m:
            end = m.group(1)
        m = re.match(r"\s*slack \(\w+\)\s+(-?[\d.]+)", line)
        if m and (best is None or float(m.group(1)) < best[0]):
            best = (float(m.group(1)), start, end)
    return best


rows = [
    "run,total_area_um2,sram_area_um2,logic_area_um2,sram_macros,seq_cells,comb_cells,worst_slack_ns,min_period_ns,fmax_mhz"
]
paths = []
for run in sorted(p for p in ROOT.iterdir() if p.is_dir()):
    area = (run / "area.rep").read_text()
    qor = (run / "qor.rep").read_text()
    total = number(r"Total cell area:\s+([\d.]+)", area)
    sram = number(r"Macro/Black Box area:\s+([\d.]+)", area)
    macros = number(r"Number of macros/black boxes:\s+(\d+)", area)
    seq = number(r"Number of sequential cells:\s+(\d+)", area)
    comb = number(r"Number of combinational cells:\s+(\d+)", area)
    slack = min(float(s) for s in re.findall(r"Critical Path Slack:\s+(-?[\d.]+)", qor))
    period = TARGET_NS - slack
    rows.append(
        f"{run.name},{total:.0f},{sram:.0f},{total - sram:.0f},{macros:.0f},{seq:.0f},{comb:.0f},"
        f"{slack:.3f},{period:.3f},{1000 / period:.0f}"
    )
    timing = run / "timing.rep"
    if timing.exists():
        w = worst_path(timing.read_text())
        paths.append(f"{run.name}: slack {w[0]:.3f} ns, from {w[1]} to {w[2]}" if w else f"{run.name}: no path found")

(ROOT / "summary.csv").write_text("\n".join(rows) + "\n")
(ROOT / "critical_paths.txt").write_text("\n".join(paths) + "\n")
print("\n".join(rows))
print()
print("\n".join(paths))
