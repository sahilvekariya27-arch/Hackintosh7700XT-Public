# RX 7700 XT compositor redraw checks

These changes apply to the tuned build only. Test them with the installed driver left in place. A synthetic display texture exercises the selection logic in an isolated process. The compositor fixture replaces the display mark calls with local stubs and disables hardware presentation. It cannot establish whether a live missed deadline was caused by a heavy redraw.

## Preserving existing pixels

The optimization is restricted to a direct CoreDisplay scanout IOSurface on the RX 7700 XT with a 4608 × 2592 backing and an explicit load and store. The encoder estimates the area covered by blended triangle draws with a full viewport. Each eligible scissor must cover at least half the image. After two qualifying passes on the same texture, each totaling at least four screen areas, the next eligible pass can use the existing scratch image pool. A simple redraw clears the prediction for the next pass. Actual fragment coverage can be lower than the estimate, and one simple frame following heavy work can pay for an unnecessary copy.

The original surface remains authoritative. Each promoted load starts by copying all rows into the tile on the same command stream. Normal publication copies the result back. No previous scratch contents are trusted. Capture surfaces, aliases, declined allocations, mixed writers and event ordering retain their existing checks. No change to refresh timing or timeouts is required.

From the checkout on the test Mac with Vulkan headers available, run

```sh
PLUGIN_DEFS=-DNVMTL_RX7700_TUNED QHD_FRAMES=1 HIDPI_FRAMES=1 bash tests/plugin/test_compositor_waits.sh
```

Check for two redraw passes, one disabled and one enabled. The fixture changes the host image before each draw and checks every pixel on both sides of a partial redraw. It covers BGRA8, BGR10A2 and a capture surface. Set NVMTL_WS_REDRAW_OFF=1 on the test command alone to exercise the direct fallback for both runs.

## System library identity

WindowServer can encounter different device numbers across boots. Only root-owned framework metallibs on a local read-only APFS root qualify for volume-based reuse. The original device number comparison is still mandatory across a live read. The new records use the existing volume namespace, file identity, timestamps, size and content edge checks. An unavailable UUID falls back to the legacy device-based path. The translator is excluded from this WindowServer rule. NVMTL_WS_VOLUME_OFF=1 restores the old selection within a test process.

Run the compile command in tests/plugin/test_translator_tag.m with -DNVMTL_RX7700_TUNED to include the system library replay. The test uses a private cache with the installed QuartzCore library as read-only input. It modifies the recorded device number and exercises damaged records. It does not require WindowServer cache access.

## Binding reuse on Navi 32

Build the RX 7700 XT plugin with both `-DNVMTL_RX7700_TUNED` and `-DNVMTL_RX_CADENCE`. The masked path handles dirty graphics sets on a known pipeline with an address table and no direct buffers, storage images, dynamic slots or texel-buffer bindings. It checks the set lifetime, coverage, page and dirty slots. Every changed bindless texture still gets a fresh immutable address snapshot. Unknown masks take the conservative path. An explicit NVMTL_FASTGATE setting retains its previous meaning. No system environment setting is required.

Run `bash tests/plugin/test_rx_cadence.sh` and `bash tests/plugin/test_rx_cadence.sh --sanitize` with VULKAN_HEADERS pointing to the Vulkan include directory. These tests exercise the real snapshot builder with a mock Vulkan sink. They check changing table entries, direct reads after a pipeline switch, both stages, page changes, unsupported configurations and rejection of foreign wrapper objects before shader compilation.

## Testing Core Image safely

The system device enumerator can register the installed plugin even after the test has opened a second copy. Never open an ordinary staged plugin in an IconServices or Core Image process. Core Image can invoke enumeration even when a command queue was supplied explicitly. Use separate processes for the following checks.

1. Run test_icon_order and the string-kernel test in test_core_image with the installed executable. Both programs reject ordinary private plugin paths. Keep security and graphics rules unchanged.
2. Run the unmodified staged binary through the direct device tests for rendering, compute, texture changes and command scheduling. These exit on an extra driver image. The simulated scanout fixture stubs kernel marks and presentation.
3. For a Core Image comparison, create a private test build with unique Objective-C names. Use the same plugin flags and Vulkan headers as the staged build. Set STAGE to the absolute path of its executable and TEST to a fresh, private folder with its physical path resolved. From the repository root run

~~~sh
bash tests/plugin/build_ci_probe.sh "$STAGE" "$TEST/probe-bin"
bundle="$TEST/NVMTLDriver.bundle"
ditto /Library/GPUBundles/NVMTLDriver.bundle "$bundle"
cp "$TEST/probe-bin/NVMTLDriver" "$bundle/Contents/MacOS/NVMTLDriver"
codesign -fs - "$bundle"
codesign --verify --strict --deep "$bundle"
xcrun clang -O2 -fobjc-arc -Wno-deprecated-declarations tests/plugin/test_core_image.m \
    -framework Foundation -framework CoreImage -framework CoreGraphics \
    -framework IOKit -framework Metal -o "$TEST/ci"
export NVMTL_ENABLE=1 CI_USE_MTL_DAG_FOR_CIKL_SRC=1
export MESA_SHADER_CACHE_DIR="$TEST/mesa" NVMTL_AIRCACHE="$TEST/air" NVMTL_LOG_PATH="$TEST/metal.log"
mkdir -p "$MESA_SHADER_CACHE_DIR" "$NVMTL_AIRCACHE"
"$TEST/ci" /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver >"$TEST/system.rgba"
"$TEST/ci" "$bundle/Contents/MacOS/NVMTLDriver" --probe >"$TEST/probe.rgba"
~~~

The private binary is exclusively for testing. Its build also updates the forwarding table literals to refer to its own classes. The test checks the source of the classes, texture forwarding methods, queue, command buffer and texture. The private test uses built-in clamp and channel-swap filters because string kernels can originate on the installed device. Each run compares 2,048 pixels with expected values. A pass does not establish that private string kernels or the system desktop are working on the new build.

For an optional icon comparison, set RX_CI_ICON_FIXTURES to a folder with subfolders 32, 64 and 128, each containing the same 74 numbered PNGs starting at 0. Then compare both 6,365,184-byte RGBA files using cmp. This exercises filtering existing assets. It cannot measure the Dock's time to obtain an icon or to complete a login transition.
