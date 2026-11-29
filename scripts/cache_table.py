#!/usr/bin/env python3
"""
Collect the logs of a memory experiment into a CSV file and print the table.
  cache_table.py                                          results/cache/ -> results/cache_sweep.csv
  cache_table.py results/spm results/spm.csv d64:x2       the reference point for the "vs" column is point:kernel
Log files are named <point>_<kernel>.txt.
"""
import csv
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
ORDER = ["d16k", "d32k", "d64k", "d128k", "d256k", "line32", "line128", "a53", "skylake", "a76", "64k2way", "64k8way", "apple", "d64", "d32", "spm"]
FIELDS = ["CYCLES", "INSTRET", "DC_MISS", "DC_STALL_CYC"]


def main():
    source = ROOT / (sys.argv[1] if len(sys.argv) > 1 else "results/cache")
    target = sys.argv[2] if len(sys.argv) > 2 else "results/cache_sweep.csv"
    ref_point, ref_kernel = sys.argv[3].split(":") if len(sys.argv) > 3 else ("d64k", None)
    rows = []
    for path in sorted(source.glob("*_*.txt")):
        point, kernel_config = path.stem.rsplit("_", 1)
        text = path.read_text()
        if not re.search(r"^PASS$", text, re.M):
            print(f"skipped (no PASS): {path.name}")
            continue
        layer = part = None
        for line in text.splitlines():
            if line.startswith("== "):
                layer = line[3:].replace("blocks_0_", "")
            elif line.startswith("-- "):
                part = line[3:]
            elif part == "gemm":
                key, _, value = line.partition(": ")
                if key == "CYCLES":
                    rows.append({"point": point, "kernel": kernel_config, "layer": layer})
                if key in FIELDS:
                    rows[-1][key.lower()] = int(value)
    rows.sort(key=lambda r: (r["layer"], r["kernel"], ORDER.index(r["point"])))
    with open(ROOT / target, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["point", "kernel", "layer"] + [k.lower() for k in FIELDS], lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    reference = {(r["layer"], r["kernel"]): r["cycles"] for r in rows if r["point"] == ref_point}
    print(f"{'layer':<10}{'kernel':<8}{'point':<9}{'cycles':>12}{'vs ref':>10}{'D$ misses':>11}{'miss stall':>12}")
    for r in rows:
        base = reference.get((r["layer"], ref_kernel or r["kernel"]))
        change = f"{100 * (r['cycles'] / base - 1):+.1f}%" if base else "-"
        print(f"{r['layer']:<10}{r['kernel']:<8}{r['point']:<9}{r['cycles']:>12,}{change:>10}{r['dc_miss']:>11,}"
              f"{100 * r['dc_stall_cyc'] / r['cycles']:>11.1f}%")
    print(f"wrote {target}")


if __name__ == "__main__":
    main()
