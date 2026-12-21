# SPDX-License-Identifier: MIT
"""Validate two Linux reference reports for the host simulation only."""
import json
from pathlib import Path
import re
import sys

TIMING = dict(clock_khz=410500, width=2560, hsync_start=2608, hsync_end=2640,
              htotal=2720, height=1440, vsync_start=1443, vsync_end=1448, vtotal=1510)
REGISTERS = {
    "PHYPLLD_PIXCLK_RESYNC_CNTL": 0x103, "OTG0_PIXEL_RATE_CNTL": 0x140,
    "SYMCLKD_CLOCK_ENABLE": 0x163, "OTG0_OTG_H_TOTAL": 0x4fea,
    "OTG0_OTG_H_BLANK_START_END": 0x4feb, "OTG0_OTG_H_SYNC_A": 0x4fec,
    "OTG0_OTG_H_SYNC_A_CNTL": 0x4fed, "OTG0_OTG_V_TOTAL": 0x4fef,
    "OTG0_OTG_V_BLANK_START_END": 0x4ff6, "OTG0_OTG_V_SYNC_A": 0x4ff7,
    "OTG0_OTG_V_SYNC_A_CNTL": 0x4ff8, "OTG0_OTG_VSTARTUP_PARAM": 0x5046,
    "OTG0_OTG_VUPDATE_PARAM": 0x5047, "OTG0_OTG_VREADY_PARAM": 0x5048,
    "VTG0_CONTROL": 0x39ee, "DIG3_DIG_FE_CNTL": 0x584b, "DIG3_DIG_BE_CNTL": 0x5871,
    "DIG3_DIG_BE_EN_CNTL": 0x5872, "DIG3_DIG_CLOCK_PATTERN": 0x584e, "DIG3_HDMI_CONTROL": 0x5854,
}


def reference(path):
    capture = json.loads(path.read_text())
    if (capture["gpu"], capture["display"], capture["connector"]) != ("1002:747e", "30ae:67bf", "HDMI-A-1"):
        raise ValueError("unexpected video path")
    if capture["active"] != TIMING or TIMING not in capture["edid_timings"] or capture["flags"] != 9:
        raise ValueError("wrong timing")
    rates = capture["measured_hz"]
    if len(rates) < 4 or not all(99 <= x <= 101 for x in rates):
        raise ValueError("unverified frame rate")
    amd = capture["amdgpu"]
    if amd["state"].splitlines().count("active=1") != 1 or not re.search(
            r"crtc-0\nenable=1\nactive=1\nmode: .* 100 410500 2560 2608 2640 2720 1440 1443 1448 1510 0x0 0x9\b",
            amd["state"]):
        raise ValueError("primary CRTC is not the only active output")
    log = amd["amdgpu_dm_dtn_log"].splitlines()
    otg = log[next(i for i, row in enumerate(log) if row.startswith("OTG:")) + 1]
    if otg.split("]:")[1].split() != "1507 67 0 5 1 1509 1509 1 1 2672 112 0 32 0 2719 1509 0 0".split():
        raise ValueError("unexpected OTG timing, blanking or underflow")
    i = next(i for i, row in enumerate(log) if row.startswith("HUBP:  rc_hbe"))
    dlg = dict(zip(log[i].split()[1:], (int(x.rstrip("h"), 16) for x in log[i+1].split("]:")[1].split())))
    clocks = {k: int(v, 16) for k, v in amd["active_clocks"].items()}
    if clocks["DENTIST_DISPCLK_CNTL"] != 0x291f2929 or clocks["DPPCLK_DTO_CTRL"] != 1:
        raise ValueError("unexpected Linux display clocks")
    print(f"{path.name} measured {min(rates):.4f} to {max(rates):.4f} Hz", file=sys.stderr)
    return clocks, dlg


def main(root):
    files = sorted((root / "captures").glob("Lenovo-100-*.json"))
    if len(files) != 2:
        raise ValueError("expected two Linux captures")
    clocks, dlg = reference(files[0])
    if (clocks, dlg) != reference(files[1]):
        raise ValueError("clock or DLG mismatch")
    low = {}
    for name in ("mac-live.txt", "mac-boot.txt"):
        for line in (root / name).read_text().splitlines():
            match = re.fullmatch(r"(0x[0-9a-f]+): (0x[0-9a-f]+)", line)
            if match:
                low[int(match[1], 16)] = int(match[2], 16)
    if not set(REGISTERS.values()).issubset(low) or low.get(0x4fef) != 1480:
        raise ValueError("incomplete Mac baseline")
    for reg, value in low.items():
        print(f"L {reg:x} {value:x}")
    for name, reg in REGISTERS.items():
        print(f"H {reg:x} {clocks[name]:x}")
    print("H 3b03 %x" % ((dlg["dlg_vbe"] << 16) | dlg["rc_hbe"]))
    print("H 3b04 %x" % dlg["min_d_y_n"])
    print("H 3b05 %x" % dlg["rc_per_ht"])
    print("H 3b1c %x" % dlg["rf_pix_fq"])


if __name__ == "__main__":
    main(Path(sys.argv[1]))
