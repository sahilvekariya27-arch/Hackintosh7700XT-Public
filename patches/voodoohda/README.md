# Lenovo L27q-4A HDMI output

This patch targets the RX 7700 XT audio function 1002:ab30 on pin 9. It uses the live Lenovo display data published by VermilionBoot build 135 on a successful QHD RGB audio boot. It refreshes deferred VoodooHDA engines after framebuffer matching and exposes one master output level and mute for the monitor.

Apply `lenovo-hdmi.patch` to the root of [VoodooHDA v3.7.1-alpha](https://github.com/CloverHackyColor/VoodooHDA/tree/d9e642d033812f2200050d5a67a940e3285bd415) and copy `LenovoVolume.h` to its `tranc` folder. Use the bootloader target with MacKernelSDK revision `3f750085caa17ec3a7880f11c11bf4f48cd6a164`. Keep the GPU-only personality and the existing device UID. The upstream source and its license notices remain in the external checkout.

The route uses stereo 16-bit PCM, the format the tested pin exposes. It omits AC3 passthrough on this PCM-only monitor. Gain is applied before conversion. Full scale uses the original converter unchanged. Mute preserves the saved level. The initial level is 72 of 96 steps, subject to macOS restoring a previously saved value.

Run `tests/mock/hdmi_audio_test.sh` for host tests. To use the actual converter in the volume test, build `tests/mock/hdmi_volume_test.cpp` with `-DUSE_HDA_BLITTER` and link the driver's x86_64 `PCMBlitterLibX86.cpp.o`.

Automatic renewal requires the existing automatic RGB boot markers plus `phxboot-qhd-hdmi` in the daemon's GPU directory. A successful desktop boot must report pin 9, the framebuffer handoff, and the matching VoodooHDA engine before the daemon renews `qhd-rgb-audio`. If the audio check fails, the existing RGB-only path remains available. Removing the HDMI marker stops future renewal. It does not clear a request already saved for the next boot.
