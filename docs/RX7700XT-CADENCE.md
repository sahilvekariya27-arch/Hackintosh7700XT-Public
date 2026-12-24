# RX 7700 XT descriptor and timing experiment

This branch starts from the Metal source at 02f4259f. Keep earlier redraw and cache experiments separate so the results can be attributed to the binding changes. The branch contains source and tests only.

## Changes

- The 256-bit shader mask describes regular bindings. Dirty and copy masks now have six words so slots 256 through 320 cannot index past the array. Those slots map to storage textures 63 through 127. A change in the upper words prevents a stale fast-path hit. A missing storage image without a fallback view is skipped before requesting a copy. This correction applies to every build.
- The optional Navi 32 path jumps between runs of active bindings and resolves changed sampled-view IDs once per stage. It continues to write a new immutable address table whenever a fresh snapshot is needed. Buffer addresses and self pointers are rebuilt each time.
- Small graphics sets can return to an earlier descriptor set inside one recorded command buffer. A single index selects a candidate. A hit requires the exact read mask and slot kinds, handles and offsets, a live allocation and a compatible table page. If the shader reads the table, a hit still takes a fresh snapshot. Storage images, mutable texel buffers, unknown masks, compute, dynamic SSBOs, the legacy cache and sets with more than eight regular bindings bypass this lookup. It shares the existing per-stage key storage with the mutually exclusive legacy cache.
- Consecutive framebuffer reads can keep the same set bound under the same layout within a pass. A new render pass clears the saved fetch handle. A zero set, a non-fetch draw or a changed layout breaks reuse. Every required framebuffer barrier is still emitted.
- The diagnostic variant records commit, command preparation, lock wait, queue submission, available calibrated GPU timestamps and CPU wake time. Read the latest 256 records inside the test process with nvmtl_rx_timeline_read. A contended writer drops the record and increments the loss counter. This variant does no file logging of its own. It records submissions, which may outnumber or fall short of displayed frames. Zero timestamps indicate missing information. Neither the surface marker nor fence return proves a frame reached the monitor.

## Upstream ideas and scope

[RedNavi #67](https://github.com/Helemen7/RedNavi/pull/67) motivated testing many small draws and binding reuse. The [RDNA 4 rendering changes](https://github.com/RX4Darwin/AMDRadeonRDNA4/blob/92b59d5725e699f222563d701785e04587dfe4db/CHANGELOG.md#L257) and [timing design](https://github.com/RX4Darwin/AMDRadeonRDNA4/blob/92b59d5725e699f222563d701785e04587dfe4db/docs/gpu-parallel-plan.md#L25-L46) motivated removing duplicate setup and separating queue work from waits. These are independent implementations for the existing Vulkan backend. No outside binaries, firmware or board data are used.

Keep the current ASRock topology, 256 MiB CPU-visible aperture, scanout, HDMI timing, scaler, power profile, synchronization, translator and codec paths. A Gigabyte DisplayPort test does not establish HDMI compatibility. Full-BAR strategies need a different memory mapping. Navi 44 and 48 register programming is out of scope for Navi 32.

## Reproduce

Use the existing macOS source build prerequisites. Supply VULKAN_HEADERS if the headers are outside the checkout. Use a fresh private output folder per build.

```sh
bash tests/plugin/test_rx_cadence.sh
bash tests/plugin/test_rx_cadence.sh --sanitize
bash tests/plugin/test_rx_cadence.sh --bench > batches.csv
export VERMILION_OUT="$(mktemp -d)"
PLUGIN_DEFS="-DNVMTL_RX7700_TUNED -DNVMTL_RX_CADENCE" sh scripts/build/plugin.sh
```

Add -DNVMTL_RX_TIMELINE to the same flags only for the private diagnostic build. The optional optimizations require AMD 1002:747e and the 7700 XT and NAVI32 device name checks. Leave the diagnostic build out of system directories. The candidate exports the same symbols as the earlier tuned driver. The runtime probe for the older flags is separate.

The CPU test mocks descriptor updates and graphics binding calls. It never submits GPU work. Each pattern runs two warm-up pairs and 32 timed pairs in alternating order. Each timed value is the mean time per draw over 60 batches of 240 draws. Mode 0 disables the new shortcuts and keeps the bounds repair. Mode 15 enables all four. The separate fetch test counts binding calls and barriers. Do not interpret these times as desktop latency or GPU throughput.

The offscreen test test_rx_cadence_pixels.m must run in its own process on a healthy macOS boot. It alternates two textures and changes a fragment constant across 320 columns. It recreates the resources four times, checks the loaded image path and compares each pixel. Its optional timing argument requires the diagnostic variant. Run isolated compute, render, lifecycle, Core Image, large surface and icon checks before considering deployment. Stop on any timeout, fault, output change or mismatch. Keep a verified rollback and recovery path before an approved live change.

## Isolated pixel benchmark

Use the dedicated test executable for texture comparisons. A call to MTLCreateSystemDefaultDevice can cause Metal to load the installed plugin as well as the requested one. The test creates its device using the accelerator port just like tests/smoothness/frames.m, verifies the device, queue and command buffer classes, and checks the loaded images before and after rendering. It exits on a fault counter or refresh mismatch. These checks supplement the package's health, machine and boot checks.

Compile the test with xcrun clang, using -fobjc-arc -O2 and the Foundation, Metal and IOKit frameworks. The executable accepts an absolute path to a private copy of the plugin binary. Supply a second argument only when testing the build containing the diagnostic reader. Keep NVMTL_LOG_PATH, MESA_SHADER_CACHE_DIR and NVMTL_AIRCACHE private to the test. The executable never loads a kernel extension, changes the display or installs a driver.

With RX_PIXEL_BENCH=1 in the test process only, 24 rounds alternate a constant tint with a varying tint. Each round reports an index, the tint mode and two times in nanoseconds. The first time is CPU encoding through endEncoding. The second time spans the same start through command completion, excluding readback. Exclude the first four rounds when comparing warmed medians. A fixed tint still alternates the two input textures. Alternating the launch order between original and candidate reduces ordering bias. Check pixel results and driver identity before using timings. A host-side reduction in descriptor work may have little impact on frame completion when GPU execution or another process is limiting progress.
