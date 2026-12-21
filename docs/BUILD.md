# Building Vermilion

All builds are x86_64 and run on macOS with the Command Line Tools (`xcrun clang`). The scripts in
[`../scripts/build`](../scripts/build) take every outside path from the environment and write to `build/`
(`VERMILION_OUT` to change it); none of them knows a user name, host or home directory. Every compile line carries
`-ffile-prefix-map` / `-fdebug-prefix-map` for the checkout and `$HOME`, and each script fails if a binary still names
either (`homecheck` in `scripts/build/lib.sh`).

Dependencies may sit in `deps/`, which git ignores: `deps/MacKernelSDK` (pass it as `MKSDK`), `deps/Vulkan-Headers` and `deps/ffmpeg-lib/prefix`.

| Script | Builds | Needs |
|---|---|---|
| `kext.sh` | `VermilionBoot.kext` | `MKSDK` (https://github.com/acidanthera/MacKernelSDK), the firmware of [FIRMWARE.md](FIRMWARE.md) (`PHX_FW`, default `~/gpu/fw/navi32` for RX 7700 XT) for the generated `phx_c3_image.inc` |
| `accel.sh` | `VermilionAccel.kext` (ad-hoc signed) | `MKSDK`; optional link gate with export lists from `linkgate_exports.sh` (needs `ipsw` and the target's KernelCollections) |
| `plugin.sh` | `NVMTLDriver` (Metal plugin, ad-hoc signed) | `VULKAN_HEADERS` (Vulkan-Headers include dir) |
| `translator.sh` | `libnvmtl_translate.dylib` (shader translator, x86_64, ad-hoc signed) | Rust 1.87+ (`cargo`) with the `x86_64-apple-darwin` target; network for the first crate fetch (or `CARGO_NET_OFFLINE=true` with a filled cache); `TRANSLATOR_TEST=1` runs the wrapper tests ([`../src/translator/README.md`](../src/translator/README.md)) |
| `radv.sh apply` / `radv.sh` | `libvulkan_radeon.dylib` | `MESA_DIR` = Mesa checkout at f5cb8ee0; meson, ninja, glslangValidator, python3 with mako, pyyaml, markupsafe, packaging |
| `phxdec.sh` | `libphxdec_hevc.dylib` | `FFMPEG_PREFIX` = FFmpeg n7.1 + `patches/ffmpeg` built as shared `libavcodec_phx` / `libavutil_phx` (LGPL, no GPL parts); `VULKAN_HEADERS` |
| `tools.sh` | `phxctl`, `mesboot`, `vcn_write_test`, `submit_test` | - |
| `metaltest.sh` | `metaltest` (the boot daemon's Metal-device probe, `tools/metaltest/metaltest.m`) | - |

Plugins, dylibs and kexts must be ad-hoc signed (`codesign -fs -`): WindowServer falls back to the firmware
framebuffer with an unsigned plugin. The scripts do it.

## Faster RADV loading on Intel macOS

After building RADV, you can relink the standalone driver to avoid thousands of
optional Vulkan symbol lookups at app launch. Keep the original build and use a
new output filename. The command reads the Ninja build, compiles four generated
tables in a temporary directory and checks all dispatch slots, imports and exports
before signing the new library. It targets the pinned x86_64 Darwin build above.

```sh
mkdir -p build/dispatch
python3 scripts/build/radv_dispatch.py "$MESA_DIR/build-x86_64" build/dispatch/libvulkan_radeon.dylib
NVMTL_ICD_LIB="$PWD/build/dispatch/libvulkan_radeon.dylib" build/metaltest
```

Check the driver path in the NVMTL log and verify the compute result. Test drawing
and readback before installing. Keep a separate copy of the working RADV library.
For an existing installation, replace only the RADV file in [section 5.4](INSTALL.md#54-install-the-translator-and-radv).
Running apps retain their loaded library until they exit.

## Translator bindings

The standalone translator uses the descriptors reported by shader reflection.
The NVMTL wrapper enables `TransformOptions::bindless_textures` for its shared heap.
Build a candidate in a separate directory with `VERMILION_OUT="$PWD/build/candidate" scripts/build/translator.sh`.
Keep the installed plugin and its translator together until the candidate passes isolated validation.

## Tests (no hardware)

```sh
(cd src/translator/translator && cargo test --locked --features serde --no-fail-fast)
bash tests/mock/run.sh            # boot daemon (Navi 32 by default, DAEMON=.../phxboot-navi31.sh for Navi 31)
bash tests/mock/navi32_up_test.sh # firmware, queue adoption and SDMA status with fake hardware
bash tests/mock/b15test.sh        # display power recipe and watchdog (tools/phxctl/b15_boot.sh)
bash tests/mock/m7test.sh         # second monitor at boot (m7_boot.sh, m7_phase.sh)
bash tests/mock/dettest.sh        # det.sh
bash tests/mock/phxctl_serve_test.sh
bash tests/mock/faultdef_test.sh  # GFX hub fault default page sequence (src/vermilion-boot/PhxFaultDef.h)
bash tests/mock/recover_test.sh   # automatic recovery of a fault-stalled queue (src/vermilion-boot/PhxRecover.h)
bash tests/mock/fd3_shader_test.sh  # submit_test fd3 shader probe encodings and IB (tools/phxctl/fd3_shader.h)
```
The mutation runners (`*_mut.sh`, `hotplug0_mut.py`) check that the suites catch broken variants; see
[`../tests/mock/README.md`](../tests/mock/README.md). `p0prefetch_test.sh` needs a register dump of the target
(`P0PF_DUMP`) and is skipped without one.

## RX 7700 XT compositor tests on macOS

On a 7700 XT with the Vermilion stack installed, run this from the checkout.

```sh
QHD_FRAMES=1 bash tests/plugin/test_compositor_waits.sh
```

The test builds a temporary bundle and draws into private 2560 × 1440 IOSurfaces.
It simulates WindowServer's process checks and kernel completion marks and disables
hardware presentation in the test copy. It verifies frame contents, queue depth,
callback order, capture waits and the fallback when the kernel refuses a mark.
The reported render times include waiting for the GPU. They exclude monitor presentation.

The optimized path targets direct CoreDisplay imports in WindowServer on an RX 7700 XT.
Only full clears of a single compatible color attachment can use tiled scratch space.
An encoder that needs existing pixels uses the original backing. Each queue can submit
up to two eligible display buffers ahead. Mixed surface writes and event splits retain
the standard scheduling and publication paths. Set `NVMTL_WS_QHD=0` in a test process
before it imports surfaces to compare against direct rendering.
