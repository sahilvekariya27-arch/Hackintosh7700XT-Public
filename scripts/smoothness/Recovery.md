# RX 7700 XT recovery on this Mac

This kit belongs to build 25G342 with the original Metal executable starting 50e985afb82c. Keep it private. Have a working macOS Recovery boot option and a copy of this page outside the Mac before installing. The i5-13400F has no integrated graphics. The test package alone is not a boot disk.

## Normal desktop

Use Rollback.command and approve the macOS prompt. It checks that the candidate bundle and the matching startup files are still active. It exchanges the complete signed bundle with the original and restores the two startup files. Apps already running keep their loaded image. Save work and use a normal restart when ready to reload WindowServer. If a newer update changed any file, stop and verify the correct backup for that release.

The original files for this exact test are in Original. Backup.command also creates a dated Before folder with a verified Live.zip before installation. A separate privileged copy retaining flags and ownership is kept on the same Data volume when Install.command runs. Restoring a ZIP over the live driver would lose that metadata.

## Black screen or failed login

This procedure is for a failure after the candidate was installed. It cannot address a missing OpenCore picker. No driver from this kit is used before macOS starts.

1. Boot macOS Recovery through the existing boot menu. Unlock and mount the macOS Data volume in Disk Utility. Leave EFI, firmware security, other operating systems and the sealed System volume alone.
2. In Utilities → Terminal run `ls /Volumes`. Set V to the actual mounted Data volume. The example below assumes the usual name. Run each section only after checking its output. Stop if paths, versions or hashes differ, if storage is low, or if a file operation fails.
3. Verify that the active executable starts with **1eaa45982b1d**. Verify the spare and both startup files against the original hashes below. Use the available SHA-256 utility in Recovery. If verification tools are unavailable use a trusted second macOS environment.

```sh
V="/Volumes/Macintosh HD - Data"
G="$V/Library/GPUBundles"
S="$V/Library/RX7700XT"
R="$V/Library/Application Support/RX7700XT-Smoothness-1eaa45982b1d"
M="NVMTLDriver.bundle/Contents/MacOS"
ls -ldO "$G" "$S" "$R"
shasum -a 256 "$G/$M/NVMTLDriver" "$R/$M/NVMTLDriver" "$R/$M/libnvmtl_translate.dylib" "$R/phxboot-navi32.sh" "$R/inventory.sha256"
```

| File | Original SHA-256 |
|---|---|
| NVMTLDriver | 50e985afb82c5e29d34686d1f49fa9ddb27b48ac6a864ee59c59e9feb90361a5 |
| libnvmtl_translate.dylib | 3cab4709940584a6374a8200afb944e5a0c2e6ca422e41205a2b535187c196db |
| phxboot-navi32.sh | 5479d278e36487347eba92479ed525303284ab5535387869b439deb5337c3077 |
| inventory.sha256 | 0a2168db3cff3ac5495b8f3c587050cdc63ade3bd0bb17f06403bfd2e8008c80 |

4. Prepare a verified copy on the Data volume. Keep the spare intact. This procedure preserves the failed build in a separate folder. If the second move fails, put the failed bundle back from that folder before continuing with diagnosis. Do not reboot with the bundle missing.

```sh
T=$(mktemp -d "$R/restore.XXXXXXXX") &&
cp -pR "$R/NVMTLDriver.bundle" "$T/NVMTLDriver.bundle" &&
diff -qr "$T/NVMTLDriver.bundle" "$R/NVMTLDriver.bundle" &&
cp -p "$R/phxboot-navi32.sh" "$T/phxboot-navi32.sh" &&
cp -p "$R/inventory.sha256" "$T/inventory.sha256" &&
mv "$G/NVMTLDriver.bundle" "$T/failed.bundle" &&
mv "$T/NVMTLDriver.bundle" "$G/NVMTLDriver.bundle" &&
mv "$T/phxboot-navi32.sh" "$S/gpu/phxboot-navi32.sh" &&
mv "$T/inventory.sha256" "$S/inventory.sha256"
```

5. Check the results before starting macOS. The three comparisons should be silent and succeed. Confirm root ownership and modes 755 for the script and 644 for the inventory. No kernel collection rebuild is involved.

```sh
diff -qr "$R/NVMTLDriver.bundle" "$G/NVMTLDriver.bundle" &&
cmp "$R/phxboot-navi32.sh" "$S/gpu/phxboot-navi32.sh" &&
cmp "$R/inventory.sha256" "$S/inventory.sha256" &&
ls -lO "$S/gpu/phxboot-navi32.sh" "$S/inventory.sha256"
```

The desktop transaction was tested on private copies. Recovery itself was not booted. Contact the maintainer before proceeding if the bundle is still original but the startup files were partially updated.
