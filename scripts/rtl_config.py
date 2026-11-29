#!/usr/bin/env python3
"""
Write a CV-Wally config.vh for this project from the stock rv64gc one: RV64IMC, machine mode only, L1 caches of
16 ways x 4 KB (64 KB I$ + 64 KB D$). Further arguments override single parameters.

  python3 scripts/rtl_config.py $WALLY rv64imc_qx                                            # the project core
  python3 scripts/rtl_config.py $WALLY rv64imc_qx_d128 "DCACHE_WAYSIZEINBYTES=32'd8192"     # 128 KB D$
"""
import pathlib
import re
import sys

OFF = """ZIFENCEI ZICCLSM ZICOND ZAAMO ZALRSC ZBA ZBB ZBS ZBC ZBKB ZBKC ZBKX ZKND ZKNE ZKNH ZCB ZCF ZCD
         F D Q ZFH ZFA S U SSTC ZICBOM ZICBOZ ZICBOP SV32 SV39 SV48 SV57 SVPBMT SVNAPOT SVINVAL SVADU""".split()

SET = {f"{n}_SUPPORTED": "0" for n in OFF}
SET.update({
    "VECTORED_INTERRUPTS_SUPPORTED": "0", "BIGENDIAN_SUPPORTED": "0", "PMP_ENTRIES": "32'd0",
    "IDIV_ON_FPU": "0",
    "DCACHE_NUMWAYS": "32'd16", "ICACHE_NUMWAYS": "32'd16",    # ways x 4 KB; the 4 KB way keeps the SRAM shapes
})

wally, name = pathlib.Path(sys.argv[1]), sys.argv[2]
SET.update(dict(a.split("=", 1) for a in sys.argv[3:]))
text = (wally / "config" / "rv64gc" / "config.vh").read_text()
for key, value in SET.items():
    text, n = re.subn(rf"^(localparam\b[^=\n]*?\b{key}\s*=\s*)[^;]+;", lambda m: m.group(1) + value + ";",
                      text, flags=re.M)
    if n != 1:
        sys.exit(f"{key}: expected exactly one localparam line, found {n}")
out = wally / "config" / name / "config.vh"
out.parent.mkdir(exist_ok=True)
out.write_text(text)
print(f"wrote {out} ({len(SET)} parameters set)")
