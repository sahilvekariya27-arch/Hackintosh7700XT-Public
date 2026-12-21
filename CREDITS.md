# Credits

Hackintosh7700XT builds on [Vermilion](https://github.com/leolivm/vermilion) and the projects below.
The table covers both inherited work and additions in this fork. See [third-party notices](THIRD_PARTY_NOTICES.md)
and [license texts](LICENSES) for the corresponding terms.

**This is an independent fork.** Please direct questions about its Navi 32 changes to this project.

| Project | Link | Contribution |
|---|---|---|
| **Vermilion** (leolivm and contributors) | https://github.com/leolivm/vermilion | Direct upstream for the driver stack, kernel extensions, startup scripts, test harness and documentation. Hackintosh7700XT adapts the Navi 31 work for Navi 32 and adds a tested Lenovo HDMI path. |
| **VoodooHDA** (CloverHackyColor) | [source revision](https://github.com/CloverHackyColor/VoodooHDA/tree/d9e642d033812f2200050d5a67a940e3285bd415) | External audio driver targeted by the [Lenovo HDMI patch](patches/voodoohda/README.md). Its matching engine and PCM converter are used for stereo output and volume control. |
| **NullMoth** — NVIDIA driver for macOS | https://github.com/nullmoth/nvidia-macos-driver | The kernel accelerator and framebuffer design that `VermilionAccel.kext` (formerly `PhxAccel.kext`) is derived from (NVRM accelerator, AGDC, the IOAcceleratorFamily2 interoperability headers) and the Metal plugin (`src/metal-plugin`, Metal on Vulkan). PolyForm Noncommercial 1.0.0, Required Notice in [`LICENSE`](LICENSE). Also the shader translator's wrapper (`src/translator/wrapper`, LGPL-3.0-or-later) and the copy of metal2vulkan it ships (tag v2.6.5). |
| **metal2vulkan** (Anees Iqbal) | https://github.com/steelbrain/metal2vulkan | The Metal AIR to Vulkan SPIR-V translator core in [the compiler core](src/translator/translator), based on the version shipped by NullMoth. This tree modifies translation and adds regression tests. LGPL-3.0-or-later. |
| **1401** (NullMoth) | https://github.com/nullmoth/1401 | No code. The OpenCore setup the reference machine started from was generated with it. |
| **nullarc** (luuumi-dev) | https://github.com/luuumi-dev/nullarc | The starting point of this tree: the boot kext skeleton (`PhxBringup`, now `VermilionBoot.kext`) and its user-client ABI, the AMD adaptation of NullMoth's accelerator (`PhxAccel`), `phxctl`, `mesboot`, the license layout this repository mirrors, and Mesa patches 0010-0015. nullarc targets the Radeon 780M (AMD "Phoenix" APU); the `Phx` prefix of the kexts, tools and `debug.phx*` sysctls comes from there and does not refer to any product. The nullarc name and mark are © luuumi-dev and are not used as this project's name. |
| **Cobalt64** (Navi48-MacOS) | https://github.com/Almosst-DEV/Cobalt64 · https://cobalt64.com | The RADV Darwin backend (Mesa patches 0001-0009), the user-client ABI layout (`PhxNativeABI.h` after `Navi48NativeABI.h`), the PSP ring method (`phx_psp_smu.cpp` after `psp_v14_0.cpp`), the boot ordering (one clean WindowServer restart) and the mock-harness pattern of `tests/mock/run.sh`. |
| **RX4Darwin** (AMDRadeonRDNA4.kext, Sunneva N. Mariu) | https://github.com/RX4Darwin/AMDRadeonRDNA4.kext | AUX transaction defer handling, the DMUB inbox protocol and MM_INDEX/MM_DATA access, HPD debounce and EDID retry timing (`PhxDdc.h`, `PhxDmub.h`, `PhxHpd.h`); its probe captured the HDMI monitor EDID used as a fallback example. |
| **RedNavi** | https://github.com/Helemen7/RedNavi | The AUX transfer sequence, the pipe quiesce / program / mode-set order and the VBIOS object walk (`PhxDdc.h`, `PhxPipe0.h`, `PhxVbios.h`), followed as methods. |
| **RadeArc** (Kreytus) | https://github.com/Kreytus/RadeArc | No code. Studied as a sibling nullarc downstream (damage-only frame copy, BO-handle ceiling). |
| **Linux amdgpu / DC** (AMD and the amdgpu developers) | https://git.kernel.org/ (`drivers/gpu/drm/amd/`) | Register definitions, firmware message numbers, the bring-up order, the display algorithms (regamma, watermarks, DET, prefetch) and two header files; MIT. |
| **Mesa RADV** | https://gitlab.freedesktop.org/mesa/mesa | The Vulkan driver the plugin runs on (base f5cb8ee0 + `patches/mesa`); MIT. |
| **FFmpeg** | https://ffmpeg.org | The HEVC/AV1 decode libraries `src/video-decoder` links (n7.1 + `patches/ffmpeg`); LGPL-2.1-or-later. |
| **linux-firmware** (AMD microcode) | https://gitlab.com/kernel-firmware/linux-firmware | The GPU firmware the bring-up loads; downloaded by `tools/firmware/fetch_firmware.sh`, never shipped. |
| **Acidanthera** | https://github.com/acidanthera | [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK) supplies build headers. [OpenCore](https://github.com/acidanthera/OpenCorePkg) boots the reference machine. Its external configuration also uses [Lilu](https://github.com/acidanthera/Lilu) with AMFIPass. |
| The AMD-OSX / Hackintosh community | | Years of shared knowledge about running macOS on PC hardware. |
