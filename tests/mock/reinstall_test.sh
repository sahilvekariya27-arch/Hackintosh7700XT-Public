#!/bin/bash
# SPDX-License-Identifier: MIT
# On macOS pass a directory produced by scripts/reinstall/export.sh.
# Test only copies, never the installed driver, boot variables or launchd.
set -euo pipefail
[[ $# == 1 && $EUID != 0 ]] || { echo "Usage: bash $0 PRIVATE_KIT_DIRECTORY (without sudo)"; exit 2; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
kit="$tmp/Private copy"
cp -R "$1" "$kit"
cmp "$repo/scripts/reinstall/restore.sh" "$kit/restore.sh"
bash "$kit/restore.sh" --check
source "$kit/restore.sh"
root="$tmp/Test root"
stage "$root" other_account
pref="$root$system/local.phxboot.plist"
[[ $(plutil -extract EnvironmentVariables.PHX_USER raw -o - "$pref") == other_account ]]
[[ $(plutil -extract EnvironmentVariables.PHXBOOT_HOME raw -o - "$pref") == "$system" ]]
[[ $(plutil -extract EnvironmentVariables.PHXBOOT_G raw -o - "$pref") == "$gpu" ]]
[[ $(plutil -extract EnvironmentVariables.PHXBOOT_WSPTMP raw -o - "$pref") == "$system/private" ]]
[[ -d "$root$system/private" && $(stat -f '%Lp' "$root$system/private") == 700 ]]
[[ $(find "$root$gpu/fw/navi32" -name '*.bin' | wc -l) -eq 13 ]]
[[ -x "$root$gpu/metaltest" && -x "$root$gpu/phxctl.bin" ]]
[[ -f "$root$gpu/phxboot-sdma" && -f "$root$gpu/phxboot-cg" && $(cat "$root$gpu/phxboot-uclk") == 456 ]]
[[ ! -e "$root$job" && ! -e "$root$gpu/phxboot-auto" && ! -e "$root/EFI" ]]
echo "PASS layout, new login, inactive first boot and all 13 firmware files"
check_radeon "$root"
lib="$root$driver/nvmtl/libvulkan_radeon.dylib"
printf 'different driver' > "$lib"
if (check_radeon "$root") 2>"$tmp/error"; then exit 1; fi
grep -q 'Installed Radeon library does not match' "$tmp/error"
cp payload/libvulkan_radeon.dylib "$lib"
check_radeon "$root"
echo "PASS replaced Radeon library detected and restored copy accepted"
check_extensions "$root"
for name in NMXGPU NMXAccel; do
    mkdir "$root/Library/Extensions/$name.kext"
    if (check_extensions "$root") 2>"$tmp/error"; then exit 1; fi
    grep -q 'Conflicting graphics extension' "$tmp/error"
    rmdir "$root/Library/Extensions/$name.kext"
done
mkdir -p "$root/Library/KernelCollections"
touch "$root/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
(
    kmutil() { printf '%s\t0.1\n' org.vermilion.accel; }
    check_extensions "$root"
    kmutil() { printf '%s\t0.1\n' com.nullmoth.NMXAccel; }
    if (check_extensions "$root") 2>"$tmp/error"; then exit 1; fi
    grep -q 'still contains' "$tmp/error"
)
echo "PASS conflicting graphics extensions detected before activation"
if (stage "$root" other_account) 2>"$tmp/error"; then exit 1; fi
grep -q 'No upgrade attempted' "$tmp/error"
echo "PASS existing installation refused"
extra="$kit/payload/extra"
touch "$extra"
if bash restore.sh --check >"$tmp/error" 2>&1; then exit 1; fi
grep -q 'Unexpected payload contents' "$tmp/error"
rm "$extra"
ln -s /dev/null "$extra"
if bash restore.sh --check >"$tmp/error" 2>&1; then exit 1; fi
grep -q 'Unexpected link' "$tmp/error"
rm "$extra"
echo "PASS additional files and symlinks rejected"
# A fresh archive checksum must not bless an accelerator, translator or
# plugin from another release. Exercise the separate release pins.
cp SHA256SUMS "$tmp/original.sums"
for file in payload/VermilionAccel.kext/Contents/MacOS/VermilionAccel \
            payload/NVMTLDriver.bundle/Contents/MacOS/{NVMTLDriver,libnvmtl_translate.dylib}; do
    cp "$file" "$tmp/saved.binary"
    printf 'changed' >>"$file"
    grep -Fv "  $file" "$tmp/original.sums" >SHA256SUMS
    shasum -a 256 "$file" >>SHA256SUMS
    shasum -a 256 -c SHA256SUMS >/dev/null
    if bash restore.sh --check >"$tmp/error" 2>&1; then exit 1; fi
    grep -qi 'checksum' "$tmp/error"
    mv "$tmp/saved.binary" "$file"
done
cp "$tmp/original.sums" SHA256SUMS
bash restore.sh --check >/dev/null
echo "PASS mixed graphics binaries rejected even with regenerated archive checksums"
printf '\n' >> "$kit/payload/gpu/phxboot-navi32.sh"
if bash restore.sh --check >"$tmp/error" 2>&1; then exit 1; fi
grep -i 'checksum' "$tmp/error"
echo "PASS corrupted startup script rejected"
