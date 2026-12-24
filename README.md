# Hackintosh7700XT

Experimental macOS graphics drivers for the **AMD Radeon RX 7700 XT**. This fork of [Vermilion](https://github.com/leolivm/vermilion) brings the Navi 32 GPU online at startup and gives WindowServer and compatible apps a Metal device backed by Mesa RADV.

The tested desktop runs **macOS Tahoe 26.7.3** at **2560 × 1440, 100 Hz** with full-range RGB and HDMI audio on a Lenovo L27q-4A. The repository contains source code, patches and tests. You supply your own working OpenCore configuration, firmware and build dependencies.

[What works](#what-works) · [Limitations](#what-doesnt-work-or-remains-unverified) · [Build and install](#build-and-install) · [Tests](#run-the-tests) · [Credits](#upstream-projects-and-credits)

> [!WARNING]
> The tested configuration relaxes macOS security checks system-wide. Third-party microphone and camera prompts can be blocked, and protected video playback can fail. Full system sleep can leave the display black. Read the [prerequisites](docs/INSTALL.md#1-prerequisites) and [recovery instructions](docs/INSTALL.md#9-rollback-and-uninstall) before modifying a bootable system.

## What works

These results describe one Intel x86-64 PC with a Navi 32 card (PCI `1002:747e`, GC 11.0.3), macOS build `25G342` and a single direct HDMI connection.

| Feature | Observed on the reference system |
| --- | --- |
| Metal and the desktop | macOS reports Metal 3. WindowServer composites the desktop on the GPU. Compute, rendering and image readback tests run on the card. |
| Display | The Lenovo runs at 2560 × 1440 and 100 Hz with full-range RGB. The startup script checks display readiness and can renew the mode for the next boot. |
| HDMI audio | The [VoodooHDA patch](patches/voodoohda/README.md) exposes stereo PCM on the Lenovo, with working volume keys, mute and on-screen feedback. |
| Login and recovery | Fast login uses readiness checks and standard waits on failure. A startup watchdog can fall back to the firmware framebuffer after a failed desktop handoff. |
| First displayed frames | An optional filter can retain the boot image through initial black frames. It stops at visible content or its limits. See the [frame tests and opt-in markers](tests/mock/README.md#initial-qhd-frames). |
| Apps and icons | Finder and Safari Share panels render their backgrounds on the tested build. App shader caches and volume-aware icon records reduce repeat work. A first launch or a cache rebuild can still take time. |

## What doesn't work or remains unverified

| Status | Feature | What to expect |
| --- | --- | --- |
| Unsupported | Full system sleep and wake | The GPU may fail to restore the display. Use Lock Screen when leaving the computer unattended. |
| Known limitation | App privacy prompts | With the tested [AMFI configuration](docs/INSTALL.md#what-amfi0x80-costs), macOS can deny microphone or camera access before a permission switch appears. |
| Known limitation | DRM-protected playback | FairPlay playback, including protected Apple TV titles, can fail. HDMI sound and protected video use different paths. |
| Intermittent | Startup, restart and animation | A short blank interval, delayed login, Core Animation timeouts or a slow shutdown can occur. A blank screen before the OpenCore picker occurs before this macOS startup script runs. |
| Partial | App acceleration | Selected processes, including Preview, Contacts, Control Center and the Dock, use software drawing for stability. WindowServer still composites their windows. IconServices acceleration requires a verified driver combination. |
| Partial | Video decoding | The tree includes optional HEVC and AV1 decoder work. The AppleGVA bundle is a placeholder. Hardware decoding across apps remains unverified. |
| Unverified | Other displays and systems | DisplayPort audio, other HDMI monitors and refresh rates, FileVault, other macOS builds and other RDNA 3 cards need separate testing. The driver exposes at most two display heads. |

## Build and install

1. Start with a Mac-compatible Intel system that already boots through OpenCore. Back up your EFI and keep an independent recovery path. Check the [hardware and boot requirements](docs/INSTALL.md#1-prerequisites).
2. Follow the [firmware guide](docs/FIRMWARE.md) using the [Navi 32 lock file](tools/firmware/fw.navi32.lock). The firmware and generated header stay local.
3. Follow the [build guide](docs/BUILD.md) for the kernel extensions, Metal plugin, translator, patched RADV and tools. Use the [Lenovo HDMI instructions](patches/voodoohda/README.md) only for the tested audio route.
4. Follow the [manual installation guide](docs/INSTALL.md) in order. Verify Metal with the firmware framebuffer first. Wait for the startup log to reach `done` before restarting or enabling the accelerated desktop.

The [reinstall guide](docs/REINSTALL.md) applies only to a verified private export for the same computer. The export script checks a pinned set of binaries. The 25G342 HiDPI export verifies seven binaries and the exact startup script together. The previous Navi 32 release retains its own manifest. Keep a known-good export and leave the checksum checks intact.

## How the driver fits together

| Component | Role |
| --- | --- |
| [VermilionBoot.kext](src/vermilion-boot) | OpenCore injects the boot extension. Build 135 initializes the GPU and exposes display information for the HDMI audio route. |
| [VermilionAccel.kext](src/vermilion-accel) | The accelerator in the macOS auxiliary kernel collection provides the framebuffer, display timing and presentation path. |
| [NVMTLDriver](src/metal-plugin) | Implements Metal operations through Vulkan and manages render and shader caches. |
| [Shader translator](src/translator) and [Mesa patches](patches/mesa) | Convert Metal AIR to SPIR-V and run it through the Darwin port of RADV, including the Navi 32 changes in patch 0018. |
| [Startup script](tools/phxctl/phxboot-navi32.sh) and [Metal probe](tools/metaltest) | The system LaunchDaemon runs GPU initialization and verifies the desktop. The tested configuration requires no per-user login helper. |
| [Video decoder](src/video-decoder) and [FFmpeg patches](patches/ffmpeg) | Optional video work, separate from HDMI audio and display initialization. |

## Run the tests

From the repository root, run the simulated startup, display and audio tests with Bash and a C++17 compiler. The simulations use fake boot services and synthetic inputs. They do not restart the computer or change EFI.

```sh
bash tests/mock/run.sh
sh tests/mock/qhd_test.sh
sh tests/mock/hdmi_audio_test.sh
```

To exercise the shader translator with Rust and the SPIR-V tools installed, run the following regression suite.

```sh
cargo test --locked --manifest-path src/translator/translator/Cargo.toml --test sampler_descriptor_arrays
```

See [the mock test guide](tests/mock/README.md) for frame and cursor checks. [Metal integration tests](tests/plugin) have additional macOS and driver requirements. A passing simulation cannot establish that a new card, monitor or macOS version will boot.

## Upstream projects and credits

| Project | Contribution |
| --- | --- |
| [Vermilion](https://github.com/leolivm/vermilion) by leolivm | Direct upstream. Its Navi 31 driver, startup sequence, tools and tests form the base of this Navi 32 fork. |
| [nullarc](https://github.com/luuumi-dev/nullarc) by luuumi-dev | AMD adaptation of the accelerator, boot extension structure, user-client interface, tools and Mesa patches 0010–0015. |
| [NullMoth macOS driver](https://github.com/nullmoth/nvidia-macos-driver) | Original accelerator and Metal-on-Vulkan implementation, plus the translator wrapper. |
| [metal2vulkan](https://github.com/steelbrain/metal2vulkan) by Anees Iqbal | AIR-to-SPIR-V compiler core. This fork includes local changes to texture handling and translation. |
| [Cobalt64](https://github.com/Almosst-DEV/Cobalt64) | RADV Darwin backend, Mesa patches 0001–0009, GPU startup techniques and the boot simulation approach. |
| [RX4Darwin](https://github.com/RX4Darwin/AMDRadeonRDNA4.kext) and [RedNavi](https://github.com/Helemen7/RedNavi) | Display communication, hot-plug handling, mode programming and VBIOS parsing techniques. |
| [Linux amdgpu and DC](https://github.com/torvalds/linux/tree/master/drivers/gpu/drm/amd), [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware) and [Mesa RADV](https://gitlab.freedesktop.org/mesa/mesa) | AMD register and display logic, externally fetched microcode and the Vulkan implementation. |
| [VoodooHDA](https://github.com/CloverHackyColor/VoodooHDA) and [FFmpeg](https://github.com/FFmpeg/FFmpeg) | Upstream sources for the HDMI audio and optional video patches, respectively. |
| [OpenCore](https://github.com/acidanthera/OpenCorePkg), [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK) and [Lilu](https://github.com/acidanthera/Lilu) | Bootloader, build headers and external boot environment used by the reference configuration. |

[1401](https://github.com/nullmoth/1401) was used for the original boot setup. [RadeArc](https://github.com/Kreytus/RadeArc) was studied as a reference. The reference boot configuration also uses AMFIPass from [OpenCore Legacy Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher). See the [full credits](CREDITS.md) for source contributions, dependencies and design references.

## License and notices

This independent project is **source-available with noncommercial components**. The Metal plugin and accelerator carry the [PolyForm Noncommercial 1.0.0 license](LICENSES/PolyForm-Noncommercial-1.0.0.txt). The translator is LGPL-3.0-or-later. Other components retain their respective terms.

> Required Notice: Copyright (c) 2026 NullMoth Systems (https://nullmothsystems.com)

See [LICENSE](LICENSE), [NOTICE](NOTICE), [third-party notices](THIRD_PARTY_NOTICES.md) and [license texts](LICENSES/). The upstream projects and hardware vendors do not endorse or support this fork. Keep personal EFI files, identifiers, firmware and runtime backups out of public reports and commits.
