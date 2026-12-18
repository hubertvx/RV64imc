#!/usr/bin/env python3
"""
Draw the design figures of the project as SVG (and PNG, if Google Chrome is installed):

  python3 scripts/draw_designs.py            writes figures/versions, loops, cores, hazard (.svg and .png)

  versions    the four software versions B0, B1, X1, X2 and the hardware each one needs
  loops       the real inner loops of the compiled programs (instructions counted from the ELF files with objdump)
  cores       the three cores: baseline, qmac8 only, qmac8 and qreq
  hazard      qmac8 after qmac8, independent and dependent (measured: 65 and 128 cycles for 64 instructions)

Numbers in the figures come from results/ (instructions per MAC, instructions per output, cycles of the latency test),
from the RTL files (flip-flops by construction) and from the compiled programs (loop listings).
"""
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTDIR = ROOT / "figures"

NEW_F, NEW_S, LINE = "#fde9b0", "#b07d00", "#333"
BLUE_F, GREY_F, GREEN_F, RED_F = "#dbe9f9", "#eeeeee", "#dcf0dc", "#f8dcdc"
MARK = ('<marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="9" markerHeight="9" markerUnits="userSpaceOnUse" '
        'orient="auto"><path d="M0 0L10 5L0 10z" fill="#333"/></marker>')


class Fig:
    def __init__(self, w, h):
        self.w, self.h, self.o = w, h, []

    def text(self, x, y, s, size=14, anchor="middle", weight="normal", color="#111", mono=False):
        s = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
        fam = ' font-family="Menlo, Courier New, monospace"' if mono else ""
        self.o.append(f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" font-weight="{weight}" fill="{color}"{fam}>{s}</text>')

    def box(self, x, y, w, h, lines=(), fill="#fff", size=14, bold_first=True, stroke=None, color="#111", mono=False):
        stroke = stroke or (NEW_S if fill == NEW_F else LINE)
        self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{fill}" stroke="{stroke}" stroke-width="1.5"/>')
        n = len(lines)
        y0 = y + h / 2 - (n - 1) * (size + 4) / 2 + size * 0.35
        for i, l in enumerate(lines):
            self.text(x + w / 2, y0 + i * (size + 4), l, size, weight="bold" if (i == 0 and bold_first) else "normal", color=color, mono=mono)

    def wire(self, pts, arrow=True, dash=False, color=LINE):
        m = ' marker-end="url(#a)"' if arrow else ""
        d = ' stroke-dasharray="5 4"' if dash else ""
        self.o.append(f'<polyline points="{" ".join(f"{x},{y}" for x, y in pts)}" fill="none" stroke="{color}" stroke-width="1.5"{d}{m}/>')

    def rect(self, x, y, w, h, fill, stroke="none"):
        self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="{stroke}"/>')

    def save(self, name):
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{self.w}" height="{self.h}" viewBox="0 0 {self.w} {self.h}" '
               f'font-family="Helvetica, Arial, sans-serif"><defs>{MARK}</defs><rect width="{self.w}" height="{self.h}" fill="#fff"/>'
               + "".join(self.o) + "</svg>\n")
        (OUTDIR / f"{name}.svg").write_text(svg)
        # PNG: with Google Chrome (headless) if it is installed
        chrome = pathlib.Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        if chrome.exists():
            subprocess.run([str(chrome), "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--window-size={self.w},{self.h}",
                            f"--screenshot={OUTDIR / (name + '.png')}", (OUTDIR / f"{name}.svg").as_uri()],
                           check=True, capture_output=True)
        else:
            print(f"{name}: Chrome not found, no PNG", file=sys.stderr)
        print(f"wrote figures/{name}.svg")


def bar(f, x, y, w, value, vmax, label, color, h=20):
    f.rect(x, y, max(2, w * value / vmax), h, color)
    f.text(x + max(2, w * value / vmax) + 8, y + h - 5, label, 15, "start", "bold")


# ----------------------------------------------------------------------------------------------- versions
def versions():
    f = Fig(1400, 720)
    f.text(700, 36, "The four versions: what changes in the software and in the hardware", 22, weight="bold")
    names = [("B0", "plain C"), ("B1", "unrolled C"), ("X1", "B0 + qmac8"), ("X2", "X1 + qreq")]
    sw = [["Triple loop. For each MAC:", "two byte loads, one multiply,", "one add, loop control."],
          ["The same loop, 8 MACs per pass", "(unrolled by 8). The loads and", "the multiplies stay."],
          ["B0's loop, 8 MACs per pass:", "two 64-bit loads, one qmac8", "and one add. Not unrolled."],
          ["X1, and requantization with", "qreq: one instruction per", "output value."]]
    hw = [("baseline core", "CV-Wally RV64IMC, 64 KB caches", False), ("baseline core", "no hardware change", False),
          ("core with qmac8", "8-lane unit in the multiply unit", True), ("core with qmac8 and qreq", "adds rounding, shifting, clamping", True)]
    instr_mac = [7.035, 4.410, 0.910, 0.910]
    instr_out = [29.674, 29.674, 29.674, 8.070]
    x0, cw, gap = 230, 270, 22
    rows = [("software", 70, 110), ("hardware it\nneeds", 200, 90), ("instructions\nper MAC", 310, 120), ("instructions per\nrequantized output", 450, 120)]
    for title, y, h in rows:
        lines = title.split("\n")
        for i, l in enumerate(lines):
            f.text(30, y + h / 2 + i * 18 - (len(lines) - 1) * 9 + 5, l, 16, "start", "bold", "#444")
    for i, (n, sub) in enumerate(names):
        x = x0 + i * (cw + gap)
        f.text(x + cw / 2, 62, f"{n}  {sub}", 18, weight="bold")
        f.box(x, 70, cw, 110, sw[i], fill=GREY_F, size=14, bold_first=False)
        f.box(x, 200, cw, 90, [hw[i][0], hw[i][1]], fill=NEW_F if hw[i][2] else "#fff", size=14)
        bar(f, x, 335, cw - 70, instr_mac[i], 7.6, f"{instr_mac[i]:.2f}", "#4a77b4")
        f.text(x, 385, "matrix kernel, measured", 13, "start", color="#666")
        bar(f, x, 480, cw - 70, instr_out[i], 32, f"{instr_out[i]:.1f}", "#c0504d")
        f.text(x, 530, "requantization, measured", 13, "start", color="#666")
    f.text(30, 600, "How to read", 16, "start", "bold", "#444")
    f.text(30, 630, "Each version changes one thing: B1 and X1 change B0, and X2 changes X1. B0 and B1 need no new hardware, X1 needs qmac8,", 14, "start")
    f.text(30, 652, "and X2 needs qmac8 and qreq. Shaded boxes are new hardware.", 14, "start")
    f.text(30, 690, "Instructions per MAC: 50 weight layers on Spike (results/b0.csv ... x2.csv). Per output: the same files, kernel requant.", 13, "start", color="#666")
    f.save("versions")


# ----------------------------------------------------------------------------------------------- loops
def loops():
    f = Fig(1400, 880)
    f.text(700, 36, "The inner loops of the compiled programs", 22, weight="bold")
    f.text(700, 60, "Listings are from objdump of the program files; qmac8 and qreq are shown by name (objdump does not know them)", 14, color="#555")
    mono = 14
    col = {"ld": BLUE_F, "mul": "#fde0b8", "br": RED_F, "alu": GREY_F, "x": NEW_F, "st": GREEN_F}

    def listing(x, y, w, title, sub, rows, note):
        f.text(x + w / 2, y, title, 19, weight="bold")
        f.text(x + w / 2, y + 22, sub, 14, color="#555")
        yy = y + 38
        for kind, s in rows:
            f.box(x, yy, w, 26, [s], fill=col[kind], size=mono, bold_first=False, mono=True)
            yy += 28
        f.text(x + w / 2, yy + 20, note, 15, weight="bold")
        return yy

    b0 = [("ld", "lb    t1, 0(a7)"), ("ld", "lb    t5, 0(t3)"), ("alu", "addi  a7, a7, 1"), ("alu", "addi  t3, t3, 1"),
          ("mul", "mulw  t1, t1, t5"), ("alu", "addw  t4, t1, t4"), ("br", "bne   a7, t6, loop")]
    end = listing(40, 100, 300, "B0", "one MAC per pass", b0, "7 instructions for 1 MAC")
    # B1 as counts
    x, w = 400, 300
    f.text(x + w / 2, 100, "B1", 19, weight="bold")
    f.text(x + w / 2, 122, "eight MACs per pass", 14, color="#555")
    parts = [("ld", "16 × lb", 16), ("mul", "8 × mulw", 8), ("alu", "8 × addw + 2 × addi", 10), ("br", "1 × bne", 1)]
    yy = 138
    for kind, s, n in parts:
        f.box(x, yy, w, 20 + 5.2 * n, [s], fill=col[kind], size=mono, bold_first=False, mono=True)
        yy += 22 + 5.2 * n
    f.text(x + w / 2, yy + 20, "35 instructions for 8 MACs", 15, weight="bold")
    f.text(x + w / 2, yy + 40, "(block height = instruction count)", 12, color="#777")
    x1 = [("ld", "ld    t1, 0(a7)"), ("alu", "addi  a7, a7, 8"), ("ld", "ld    t5, 0(t3)"), ("alu", "addi  t3, t3, 8"),
          ("x", "qmac8 t1, t1, t5"), ("alu", "add   t4, t4, t1"), ("br", "bne   t6, a7, loop")]
    listing(760, 100, 300, "X1 and X2", "eight MACs per pass", x1, "7 instructions for 8 MACs")
    f.text(1230, 100, "Per MAC, inner loop", 19, weight="bold")
    f.text(1230, 122, "(whole kernel measured: 7.04, 4.41, 0.91)", 13, color="#555")
    for i, (n, v) in enumerate([("B0", 7.0), ("B1", 35 / 8), ("X1, X2", 7 / 8)]):
        yy = 150 + i * 60
        f.text(1130, yy + 16, n, 15, "end", "bold")
        f.rect(1145, yy, 190 * v / 7.0, 22, "#4a77b4")
        f.text(1145 + 190 * v / 7.0 + 6, yy + 17, f"{v:.2f}", 15, "start", "bold")
    # requantization
    f.text(700, 520, "Requantization: the inner loop that handles one output value", 19, weight="bold")
    f.text(40, 560, "B0, B1, X1: 32 instructions per output", 17, "start", "bold")
    segs = [("alu", 24, "24 ALU (round, shift, compare, clamp)"), ("ld", 3, "3 loads"), ("br", 3, "3 branches"), ("mul", 1, "1 multiply"), ("st", 1, "1 store")]
    xx = 40
    for kind, n, s in segs:
        w = 20.5 * n
        f.rect(xx, 575, w, 38, col[kind], LINE)
        xx += w
    legend = "24 ALU (round, shift, compare, clamp), 3 loads, 3 branches, 1 multiply, 1 store"
    f.text(40, 640, legend, 14, "start", color="#444")
    f.text(760, 560, "X2: 8 instructions per output", 17, "start", "bold")
    x2 = [("ld", "lw    a6, 0(a7)"), ("ld", "ld    t3, 0(t1)"), ("alu", "addi  a1, a1, 1"), ("x", "qreq  a6, a6, t3"),
          ("st", "sb    a6, -1(a1)"), ("alu", "addi  a7, a7, 4"), ("alu", "addi  t1, t1, 8"), ("br", "bne   t4, a1, loop")]
    for i, (kind, s) in enumerate(x2):
        xx = 760 + (i % 4) * 150
        yy = 575 + (i // 4) * 40
        f.box(xx, yy, 144, 32, [s], fill=col[kind], size=12, bold_first=False, mono=True)
    f.text(40, 690, "Measured over all output values: 29.7 instructions in B0 and 8.07 with qreq (results/b0.csv, x2.csv).", 14, "start", color="#555")
    f.text(40, 770, "Colours:", 14, "start", "bold")
    for i, (k, s) in enumerate([("ld", "load"), ("mul", "multiply"), ("alu", "other ALU"), ("br", "branch"), ("st", "store"), ("x", "new instruction")]):
        f.box(120 + i * 150, 752, 130, 28, [s], fill=col[k], size=13, bold_first=False)
    f.save("loops")


# ----------------------------------------------------------------------------------------------- cores
def cores():
    f = Fig(1400, 800)
    f.text(700, 36, "The three cores: each adds to the one before (shaded = new hardware)", 22, weight="bold")
    stages = ["Fetch", "Decode", "Execute", "Memory", "Writeback"]
    sx, sw = 250, 200
    gaps = 14
    def row(y, title, subtitle, items, ff, rtl):
        for k, part in enumerate(title.split("|")):
            f.text(24, y + 22 + k * 22, part, 18, "start", "bold")
        f.text(24, y + 70, subtitle, 13, "start", color="#555")
        for i, s in enumerate(stages):
            x = sx + i * (sw + gaps)
            f.box(x, y, sw, 36, [s], fill=GREY_F, size=15)
            for j, (txt, new) in enumerate(items.get(i, [])):
                f.box(x, y + 44 + j * 52, sw, 46, txt, fill=NEW_F if new else "#fff", size=12, bold_first=False)
        f.text(24, y + 100, ff, 13, "start", "bold", "#8a5a00")
        f.text(24, y + 120, rtl, 12, "start", color="#555")
    row(70, "Baseline|core", "B0, B1", {1: [(["register file, 2 read ports"], False)], 2: [(["ALU, multiplier, divider"], False)],
                                        3: [(["data cache, MDU result"], False)]},
        "added flip-flops: 0", "CV-Wally RV64IMC")
    row(270, "Core with|qmac8", "X1", {
        1: [(["decode custom-0, funct3 0", "same control as mul"], True)],
        2: [(["8 multipliers 8×8", "+ adder tree"], True)],
        3: [(["sign-extend the sum", "result select (mul or qmac8)"], True)]},
        "added flip-flops: 21", "xqmac.sv 41 lines; 5 files")
    row(480, "Core with|qmac8 and qreq", "X2", {
        1: [(["decode funct3 0 and 1", "same control as mul"], True)],
        2: [(["sign-extend operands for qreq", "reuse the 64×64 multiplier of mul"], True),
            (["8 multipliers 8×8", "+ adder tree"], True)],
        3: [(["qreq: add 2^30, shift, round, clamp", "qmac8: sign-extend the sum"], True)]},
        "added flip-flops: 28", "xqmac.sv 68 lines; 5 files")
    f.text(24, 735, "Flip-flops by design, from the RTL: sum of eight products 19, instruction kind 2 + 2 (X1: 1 + 1), shift amount 5 (X2 only).", 13, "start", color="#444")
    f.text(24, 756, "Synthesis counts of added sequential cells: Design Compiler +19 (X1) and +26 (X2), RTL Architect +22 and +24. The register file is not changed.", 13, "start", color="#444")
    f.save("cores")


# ----------------------------------------------------------------------------------------------- hazard
def hazard():
    f = Fig(1400, 520)
    f.text(700, 36, "qmac8 after qmac8: independent against dependent", 22, weight="bold")
    f.text(700, 60, "Measured on the RTL: 64 independent qmac8 take 65 cycles, 64 dependent ones take 128 (results/cores/micro_x1.txt)", 15, color="#555")
    stg = ["F", "D", "E", "M", "W"]

    def table(y0, title, names, timeline, note):
        """timeline[i] = list of (cycle, label, kind) boxes of instruction i"""
        f.text(40, y0 - 14, title, 17, "start", "bold")
        for c in range(8):
            f.text(300 + c * 90 + 45, y0 + 8, f"cycle {c + 1}", 13, color="#777")
        for i, name in enumerate(names):
            y = y0 + 20 + i * 50
            f.text(40, y + 26, name, 14, "start", mono=True)
            for cyc, s, kind in timeline[i]:
                fill = {"n": GREY_F, "new": NEW_F, "stall": RED_F}[kind]
                f.box(300 + cyc * 90 + 4, y, 82, 40, [s], fill=fill, size=14 if kind != "stall" else 12, bold_first=kind != "stall")
        f.text(40, y0 + 20 + len(names) * 50 + 22, note, 14, "start", color="#333")

    base = [(0, "F", "n"), (1, "D", "n"), (2, "E", "new"), (3, "M", "new"), (4, "W", "n")]
    table(110, "Independent: the second qmac8 does not use the first result", ["qmac8 t3, t4, t5", "qmac8 s3, t4, t5"],
          [base, [(1, "F", "n"), (2, "D", "n"), (3, "E", "new"), (4, "M", "new"), (5, "W", "n")]],
          "One instruction finishes every cycle: 64 of them need 65 cycles.")
    table(320, "Dependent: the second qmac8 reads the result of the first as rs1", ["qmac8 t3, t4, t5", "qmac8 s3, t3, t5"],
          [base, [(1, "F", "n"), (2, "D", "n"), (3, "D wait", "stall"), (4, "E", "new"), (5, "M", "new"), (6, "W", "n")]],
          "The result is ready only at Writeback, so the second waits one cycle: 64 of them need 128 cycles.")
    f.text(40, 495, "Shaded: Execute (8 multipliers and the sum of the products) and Memory (sign-extend). The wait is CV-Wally\'s own stall rule, the same as for mul.", 13, "start", color="#555")
    f.save("hazard")


if __name__ == "__main__":
    OUTDIR.mkdir(exist_ok=True)
    versions(); loops(); cores(); hazard()
