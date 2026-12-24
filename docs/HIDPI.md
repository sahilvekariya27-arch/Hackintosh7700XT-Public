# Lenovo L27q-4A desktop scaling

Experimental build option for the RX 7700 XT on Intel macOS Tahoe. The driver advertises pixel sizes to CoreDisplay. The list shown in System Settings and the availability of each 2× mode must be checked on a boot with this extension. No display override, EDID edit, boot argument or resident app is required by the implementation.

## Live verification

On macOS Tahoe 26.7.3, build 25G342, the RX 7700 XT and Lenovo L27q-4A exposed all six workspaces below in **System Settings → Displays** with **Show all resolutions** enabled. CoreGraphics reported all six at 100 Hz. The list can also show unscaled backing sizes. For approximately 125% scaling select **2048 × 1152**. Its 4096 × 2304 backing is rendered internally and the physical signal stays at 2560 × 1440.

The native desktop and 2048 × 1152 HiDPI were exercised on the monitor. The user confirmed sharpness, fit and pointer alignment at 2048 × 1152. CoreDisplay also logged selections of 1920 × 1080 and 2304 × 1296. Metal 3 remained available and macOS listed the Lenovo HDMI audio output. One GPU wait reached the 100 ms limit in the interval containing the first switch and another during a later graphics stress test. The counter is cumulative. Record its value before and after each switch. A Core Animation fence warning has a separate deadline and can occur during sign-in without a corresponding GPU wait.

## Mode plan

| Workspace in points | Backing in pixels | Output |
| --- | --- | --- |
| 2560 × 1440 (startup default, 1×) | 2560 × 1440 | Direct |
| 2304 × 1296 | 4608 × 2592 | Filtered |
| 2048 × 1152 | 4096 × 2304 | Filtered |
| 1920 × 1080 | 3840 × 2160 | Filtered |
| 1707 × 960 | 3414 × 1920 | Filtered |
| 1280 × 720 | 2560 × 1440 | Direct |

The five backing sizes represent six target workspaces. The native backing is shared between 1× and 2×. The non-integer scales use a separable bilinear filter. WindowServer renders the larger IOSurface using the existing Metal plugin. The CPU downsamples that surface into the existing QHD front/back pair during presentation. The filter uses SSSE3 integer operations, accepts BGRA or packed L10R and preserves the existing conversion to 8-bit RGB. The largest backing has 3.24 times the pixels of native QHD. The monitor's 100 Hz signal does not guarantee a new desktop frame every 10 ms.

## Scope and fallback

The Metal plugin recognizes the five exact backing sizes above on directly imported WindowServer scanout surfaces. It limits speculative submission to two eligible display buffers per queue. Compatible full clears can use tiled GPU memory for blending before copying back to the original surface. Four simultaneous 4608 × 2592 targets can use about 182 MiB for the extra pixel data, plus allocation overhead. If scratch space runs out, drawing continues on the original surface. Capture surfaces, ordinary app windows, partial redraws and mixed writes retain their existing safeguards. This optimization leaves the kernel's 100 ms wait limit and counters unchanged.

The existing single-head timing guard checks the Lenovo vendor and product, the 410.5 MHz timing with 2720 × 1510 totals, and the measured 100 Hz refresh. The new code also requires live EDID, the expected console geometry and stride, SSSE3, a separate contiguous 45.56 MiB desktop allocation and the existing startup script's mode list handoff. If these requirements fail, only the original mode is advertised. A/B scanout memory, the HDMI signal and audio clock stay at their original sizes and rates. Saved display preferences can still affect subsequent startups.

This feature is opt-in at build time. The following builds into the usual local build directory, without installing or reloading a driver.

```sh
PHX_LENOVO_HIDPI=1 bash src/vermilion-accel/build.sh "$MKSDK"
```

Use a separate source copy to preserve a previous build directory. Before a live test, verify a recovery copy of the complete previous extension and its matching auxiliary kernel collection. An unusable saved mode or extension could require Recovery. The regular build omits the new mode registration.

## Tests

Run these from the repository root on x86-64 macOS.

```sh
bash tests/mock/hidpi_test.sh
HIDPI_METAL=1 bash tests/mock/hidpi_test.sh
QHD_FRAMES=1 HIDPI_FRAMES=1 bash tests/plugin/test_compositor_waits.sh
bash tests/mock/qhd_test.sh
bash tests/mock/hdmi_audio_test.sh
```

The first test compares every output pixel to an independent reference, checks input and output bounds and places guard pages after the buffers. The optional second test uses a live RX 7700 XT to render alternating full-frame colors into private IOSurfaces. It invokes the filter in the test process. It does not exercise the kernel mapping, cursor, display link or physical flip.

After a normal startup, run the read-only check and inspect System Settings → Displays with Show all resolutions enabled if available.

```sh
swift tests/plugin/check_hidpi.swift
sysctl debug.phxfb_refresh debug.phxfb_flip debug.phxfb_flip_timeouts debug.nvaccel_surface_gpu_timeouts debug.nvaccel_iop_fail
```

Confirm the backing is double the workspace on both axes. An unscaled large pixel size is a different mode. Check the entire desktop, the pointer near every edge, readable text, scrolling, HDMI sound and return to native. For a blank picture after a resolution change, wait 15 seconds and press Esc to request the prior resolution as described in [Apple's display guide](https://support.apple.com/guide/mac-help/change-your-displays-resolution-mchl86d72b76/mac).

## Design references

The project uses the existing Vermilion and NullMoth-derived display pipe. The [IrisXe driver notes](https://github.com/zep245/IrisXe-macos-driver/blob/main/DESIGN.md) describe exposing large driver-owned backing modes. [NullMoth issue 354](https://github.com/nullmoth/nvidia-macos-driver/issues/354) documents differences between CoreGraphics visibility and the Settings picker. These are observations on other hardware. The local filter and tests target this Lenovo only.
