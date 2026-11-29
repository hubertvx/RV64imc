#!/usr/bin/env python3
"""
L1 data-cache design exploration: every combination of size (64, 128, 256 KB), ways (4, 8) and line size
(32, 64, 128 bytes) on CVW, with the X2 two-layer benchmark
Output: results/cache_grid/<point>.txt (what the program printed) and results/cache_grid.csv
"""

import argparse
import concurrent.futures
import csv
import itertools
import os
import pathlib
import re
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
WALLY = pathlib.Path(os.environ.get("WALLY", pathlib.Path.home() / "WM" / "cvw"))
LOGS = ROOT / "results" / "cache_grid"
CSV = ROOT / "results" / "cache_grid.csv"
ELF = ROOT / "build" / "cache" / "grid_x2.elf"
SIZES, WAYS, LINES = (64, 128, 256), (4, 8), (32, 64, 128)
REFERENCE = (64, 16, 64)
LAYERS = ("mlp_fc1", "attn_qkv")


def name_of(size, ways, line):
    return f"s{size}w{ways}l{line}"


def points():
    return [REFERENCE] + list(itertools.product(SIZES, WAYS, LINES))


def configure(size, ways, line):
    """One CV-Wally configuration: the project core with another data cache (size = ways x bytes per way)."""
    subprocess.run(
        [
            sys.executable,
            str(ROOT / "scripts" / "rtl_config.py"),
            str(WALLY),
            f"rv64imc_qx_{name_of(size, ways, line)}",
            f"DCACHE_NUMWAYS=32'd{ways}",
            f"DCACHE_WAYSIZEINBYTES=32'd{size * 1024 // ways}",
            f"DCACHE_LINELENINBITS=32'd{line * 8}",
        ],
        check=True,
        capture_output=True,
    )


def simulate(point):
    name = name_of(*point)
    core = f"rv64imc_qx_{name}"
    shutil.rmtree(
        WALLY / "sim" / "verilator" / "wkdir" / f"{core}_testbench", ignore_errors=True
    )
    run = subprocess.run(
        ["wsim", core, str(ELF), "-s", "verilator"],
        cwd=WALLY,
        capture_output=True,
        text=True,
    )
    (ROOT / "build" / "cache" / f"grid_{name}.log").write_text(run.stdout + run.stderr)
    kept, inside = [], False
    for line in run.stdout.splitlines():
        if line.startswith("Running 1 test"):
            inside = True
        elif inside:
            kept.append(line)
            if line in ("PASS", "FAIL"):
                break
    (LOGS / f"{name}.txt").write_text("\n".join(kept) + "\n")
    print(("PASS    " if kept[-1:] == ["PASS"] else "FAILED  ") + name, flush=True)


def parse(text):
    """cycles[layer] = matrix multiply + requantization; misses[layer] = data-cache misses of both."""
    cycles, misses = dict.fromkeys(LAYERS, 0), dict.fromkeys(LAYERS, 0)
    layer = None
    for line in text.splitlines():
        if line.startswith("== "):
            layer = line[3:].replace("blocks_0_", "")
        elif line.startswith("CYCLES: "):
            cycles[layer] += int(line.split()[1])
        elif line.startswith("DC_MISS: "):
            misses[layer] += int(line.split()[1])
    return cycles, misses


def compare():
    rows = []
    for size, ways, line in points():
        path = LOGS / f"{name_of(size, ways, line)}.txt"
        text = path.read_text() if path.exists() else ""
        if not re.search(r"^PASS$", text, re.M):
            print(f"skipped (no PASS): {path.name}")
            continue
        cycles, misses = parse(text)
        rows.append(
            {
                "size_kb": size,
                "ways": ways,
                "line_bytes": line,
                **{f"{l}_cycles": cycles[l] for l in LAYERS},
                **{f"{l}_dc_miss": misses[l] for l in LAYERS},
                "total_cycles": sum(cycles.values()),
            }
        )
    if not rows:
        sys.exit("no results")
    with open(CSV, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
        w.writeheader()
        w.writerows(rows)

    ref = next(
        (
            r["total_cycles"]
            for r in rows
            if (r["size_kb"], r["ways"], r["line_bytes"]) == REFERENCE
        ),
        None,
    )
    print(
        f"\n{'size':>6}{'ways':>6}{'line':>6}{'mlp_fc1':>12}{'attn_qkv':>12}{'total':>12}{'vs core':>9}"
    )
    for r in sorted(rows, key=lambda r: r["total_cycles"]):
        change = f"{100 * (r['total_cycles'] / ref - 1):+.1f}%" if ref else "-"
        mark = (
            "  <- your core"
            if (r["size_kb"], r["ways"], r["line_bytes"]) == REFERENCE
            else ""
        )
        print(
            f"{r['size_kb']:>4}KB{r['ways']:>6}{r['line_bytes']:>5}B{r['mlp_fc1_cycles']:>12,}{r['attn_qkv_cycles']:>12,}"
            f"{r['total_cycles']:>12,}{change:>9}{mark}"
        )

    grid = [r for r in rows if r["ways"] in WAYS]
    if grid:
        best = min(grid, key=lambda r: r["total_cycles"])
        near = min(
            (r for r in grid if r["total_cycles"] <= 1.02 * best["total_cycles"]),
            key=lambda r: (r["size_kb"], r["total_cycles"]),
        )
        label = (
            lambda r: f"{r['size_kb']} KB, {r['ways']}-way, {r['line_bytes']}-byte lines ({r['total_cycles']:,} cycles)"
        )
        print(f"\nfewest cycles:                 {label(best)}")
        print(f"smallest cache within 2% of it: {label(near)}")
    print(f"wrote {CSV.relative_to(ROOT)}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--table", action="store_true", help="only compare the saved logs")
    ap.add_argument(
        "--parallel", type=int, default=3, help="simulations at the same time"
    )
    args = ap.parse_args()
    LOGS.mkdir(parents=True, exist_ok=True)
    if not args.table:
        os.environ["WALLY"] = str(WALLY)
        os.environ["PATH"] = f"{WALLY / 'bin'}:{os.environ['PATH']}"
        os.environ.setdefault("JOBS", "4")
        subprocess.run(
            ["make", "--no-print-directory", "CONFIG=x2", "RTL=1", "layers"],
            cwd=ROOT,
            check=True,
            stdout=subprocess.DEVNULL,
        )
        ELF.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(ROOT / "build" / "layers_x2_rtl.elf", ELF)
        pathlib.Path(f"{ELF}.memfile").unlink(missing_ok=True)
        for p in points():  # all first: a later new one makes CV-Wally rebuild others
            configure(*p)
        with concurrent.futures.ThreadPoolExecutor(args.parallel) as pool:
            list(pool.map(simulate, points()))
    compare()


if __name__ == "__main__":
    main()
