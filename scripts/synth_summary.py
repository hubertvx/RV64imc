#!/usr/bin/env python3
"""Collect area and clock period from the synthesis reports in results/synth into summary.csv.

python3 scripts/synth_summary.py
"""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "results" / "synth"
TARGET_NS = 1.0


def number(pattern, text):
    return float(re.search(pattern, text).group(1))


rows = [
    "run,total_area_um2,sram_area_um2,logic_area_um2,sram_macros,worst_slack_ns,min_period_ns,fmax_mhz"
]
for run in sorted(p for p in ROOT.iterdir() if p.is_dir()):
    area = (run / "area.rep").read_text()
    qor = (run / "qor.rep").read_text()
    total = number(r"Total cell area:\s+([\d.]+)", area)
    sram = number(r"Macro/Black Box area:\s+([\d.]+)", area)
    macros = number(r"Number of macros/black boxes:\s+(\d+)", area)
    slack = min(float(s) for s in re.findall(r"Critical Path Slack:\s+(-?[\d.]+)", qor))
    period = TARGET_NS - slack
    rows.append(
        f"{run.name},{total:.0f},{sram:.0f},{total - sram:.0f},{macros:.0f},"
        f"{slack:.3f},{period:.3f},{1000 / period:.0f}"
    )

(ROOT / "summary.csv").write_text("\n".join(rows) + "\n")
print("\n".join(rows))
