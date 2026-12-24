# Reinstall on the same RX 7700 XT PC

Use this path for the original Intel PC, Lenovo L27q-4A on the same HDMI port, working OpenCore USB with VermilionBoot build 135 and the GPU-only VoodooHDA audio kext, and **macOS Tahoe 26.7.3 (25G342)**. The private kit checks that build exactly. A different macOS release needs separate testing. Recovery may offer a different release.

The repository holds source and scripts. The private runtime contains the exact installed Metal plugin and translator pair, optimized Radeon library, accelerator kext, firmware and boot tools. The kit excludes optional login helpers. Keep the runtime and personal EFI offline. A copy on the boot USB helps after reinstalling macOS but does not protect against losing or formatting that USB. Back up personal files and keep another copy of the kit on separate storage before erasing anything. This kit does not install macOS, partition a disk or restore personal files.

## Before leaving the working Mac

Use the setup archive for the boot-tested runtime. The source archive and `REVISION.txt` identify the Git checkout and may include newer changes that have only passed isolated tests. The setup archive carries its own checksum manifest. Keep the files from each export together.

1. Verify the files in the USB reinstall folder with `shasum -a 256 -c SHA256SUMS` from that folder. Keep the original USB EFI and Windows boot partition intact. The private EFI ZIP is for recovery on this PC only. The existing USB already has the working EFI.
2. The accelerated system normally arms the next boot. The installer has no matching desktop daemon. **Only when ready to boot the installer**, wait for `done` in the latest block of `/var/log/phxboot.log`. In Terminal run the following to remove just the next framebuffer requests. Do not reset all NVRAM.

```sh
for key in phxfb-squat phxfb-boot; do
    if nvram "$key" >/dev/null 2>&1; then sudo nvram -d "$key"; fi
done
nvram phxfb-squat
nvram phxfb-boot
```

Both final reads should say the variable was not found. If either still has a value, stop. Booting the old accelerated system again can re-arm the request. Do not format the USB that holds this kit. The USB recovery files are separate from this kit.

## On the clean macOS desktop

Boot through that same USB. Use the same administrator account throughout the following steps. Its name can differ from the old one. Leave automatic login off. No compiler or Python is needed for the exported runtime.

1. Open the USB reinstall folder in Finder. In Terminal type `cd ` with a space, drag the folder into Terminal and press Return. Run each line separately. Stop on errors. Use a new destination if the setup folder already exists.

```sh
shasum -a 256 -c SHA256SUMS
mkdir "$HOME/RX7700XT-Setup"
tar -xzf RX7700XT-Setup.tar.gz -C "$HOME/RX7700XT-Setup"
cd "$HOME/RX7700XT-Setup"
bash restore.sh --check
```

2. Check `sw_vers` for build 25G342. The scripts refuse to overwrite installed components. Disable automatic system sleep on this driver, then stage the accelerator and libraries.

```sh
sudo pmset -a sleep 0
sudo bash restore.sh --install
```

3. If macOS asks to approve the extension, use System Settings → Privacy & Security, approve it and restart via USB as requested. A failed `kmutil` load can have other causes. Resolve any load error before proceeding. Once files are staged, **do not repeat --install**. In a fresh Terminal run the following.

```sh
cd "$HOME/RX7700XT-Setup"
sudo bash restore.sh --start
```

4. Restart via USB. This first pass deliberately keeps firmware display timing. Wait for `no desktop arm: GOP + Metal for apps` and `done` in the latest boot log. Keep the Lenovo connected to the tested port.

```sh
cd "$HOME/RX7700XT-Setup"
tail -50 /var/log/phxboot.log
sudo bash restore.sh --enable
```

5. Only after that command confirms the request, restart via USB. The daemon keeps the RGB and HDMI requests active after successful boots. Failure can leave the system on firmware timing or RGB without audio. Repeatedly forcing a rejected mode can leave a black screen. Wait for `done` and check the result.

```sh
cd "$HOME/RX7700XT-Setup"
bash restore.sh --status
```

Check for `SUCCESS`, a measured rate near 100000 mHz, pin 9, and the next request `qhd-rgb-audio`. Confirm the physical picture has no warning, pink line or blackouts. In Sound choose Lenovo L27q-4A (HDMI) or pair the AirPods and choose them manually. Test sound and volume keys. The USB holds the Bluetooth and restart fixes. The kit never selects an audio output.

If another graphics installer has run, use `bash restore.sh --status` from the matching private kit before restarting. It checks for NMXGPU and NMXAccel in both `/Library/Extensions` and the auxiliary kernel collection, then compares the installed Radeon library with the kit's SHA-256. An already running desktop can keep drawing with an older copy while new processes find zero Metal devices. Resolve any conflict before using `--start` or `--enable`.

6. Optional faster login timing. After confirming a stable 100 Hz RGB boot and working HDMI audio in step 5, you can enable the same timing used on the trial installation. Run this once on the installed system.

```sh
sudo mkdir -m 700 /Library/RX7700XT/gpu/phxboot-fast-login-auto
```

The daemon consumes the empty directory on the next boot. It renews the request only after successful display and GPU checks. If the request disappears, use standard timing while investigating. To return to standard timing yourself, remove only that empty directory with `sudo rmdir /Library/RX7700XT/gpu/phxboot-fast-login-auto` after startup has finished.

The setup leaves interface preferences to the new account. To match the trial desktop, choose Dark appearance, Tinted Liquid Glass, a menu bar background, Reduce Transparency off, Genie minimization, opening animation on and natural scrolling off. The kit excludes keyboard remaps, pairing records, personal preferences and the local System Settings login job.

## Recovery

The new daemon uses `/Library/RX7700XT/gpu` in place of the manual guide's `~/gpu`. To stop acceleration on a bootable desktop, create the kill switch with `sudo touch /Library/RX7700XT/gpu/phxboot-off`, clear the two pending requests as above and restart. If the desktop is unavailable, use Recovery to move **only** `Library/LaunchDaemons/local.phxboot.plist` out of LaunchDaemons on the installed Data volume and clear those same pending requests. Keep the USB EFI intact. Check the latest log before re-enabling. The general uninstall guide is in `docs/INSTALL.md` in the source archive.

## Rebuilding a private runtime from the working installation

This step belongs on the working Mac before reinstalling. The supplied archive already contains its output. From a checkout with Command Line Tools installed, run `bash scripts/reinstall/export.sh "$HOME/RX7700XT-Private"` with a new directory outside Git. The exporter follows the protected startup job under `/Library/RX7700XT/gpu` when configured. To export an earlier copy, set `PHX_SOURCE_GPU` explicitly. The 25G342 Navi 32 manifest verifies the accelerator, plugin and translator together with the four shared binaries. The exporter verifies the runtime and firmware hashes and compares the active scripts to the checkout. It also accepts the pinned pre-experiment startup script. The export always copies the installed startup script. A mismatch in the driver or translator stops the export. Keep the last boot-tested kit until a new pair has been verified. It never copies EFI, preferences, logs or caches. The resulting directory can run `bash restore.sh --check` directly.
