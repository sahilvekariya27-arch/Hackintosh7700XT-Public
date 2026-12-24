#!/bin/bash
# SPDX-License-Identifier: MIT
# Export only the tested Navi 32 runtime. EFI and user configuration stay separate.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COPYFILE_DISABLE=1
[[ $EUID != 0 && $# == 1 ]] || { echo "Usage: bash $0 NEW_DIRECTORY (without sudo)" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
mkdir "$1"
out=$(cd "$1" && pwd -P)
case "$out/" in "$repo/"*) echo "Choose a private directory outside the repository." >&2; exit 1;; esac
cd "$repo"
installed=${PHX_SOURCE_GPU:-"$HOME/gpu"}
# Follow the configured job after migration. An explicit source still wins
# for offline exports of a previous boot.
if [[ -z ${PHX_SOURCE_GPU:-} && -f /Library/LaunchDaemons/local.phxboot.plist ]]; then
    configured=$(plutil -extract ProgramArguments.1 raw -o - /Library/LaunchDaemons/local.phxboot.plist)
    if [[ $configured == /Library/RX7700XT/gpu/phxboot-navi32.sh ]]; then
        installed=/Library/RX7700XT/gpu
    fi
fi
p="$out/payload"
mkdir -p "$p/gpu/phxctl" "$p/gpu/fw/navi32"
cp -R /Library/Extensions/VermilionAccel.kext /Library/GPUBundles/NVMTLDriver.bundle "$p/"
cp /Library/GPUBundles/nvmtl/libvulkan_radeon.dylib /usr/local/sbin/{mesboot,phxctl} "$p/"
cp "$installed/metaltest" "$p/gpu/"
# A checkout can carry a newer, opt-in handoff test. Export the running
# startup script only when it matches the checkout or a known local build.
boot=phxboot-navi32.sh
cp "$installed/$boot" "$p/gpu/$boot"
plugin=payload/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
candidate=$(shasum -a 256 "$out/$plugin" | cut -d' ' -f1)
base="$repo/scripts/reinstall/verified.sha256"
current="$repo/scripts/reinstall/verified-navi32-25G342.sha256"
previous="$repo/scripts/reinstall/verified-navi32-25G342-7a73636f.sha256"
pins=$base
for manifest in "$current" "$previous"; do
    release=$(awk -v file="$plugin" '$2 == file {print $1}' "$manifest")
    [[ $release =~ ^[0-9a-f]{64}$ ]] || { echo "Invalid plugin pin in $manifest" >&2; exit 1; }
    if [[ $candidate == "$release" ]]; then pins=$manifest; break; fi
done
if [[ $pins == "$current" ]]; then
    # The installed HiDPI startup script differs from the development checkout.
    # Require its independent release pin even when the checkout happens to match.
    expected=$(awk -v file="payload/gpu/$boot" '$2 == file {print $1}' "$current")
    [[ $expected == "$(shasum -a 256 "$p/gpu/$boot" | cut -d' ' -f1)" ]] ||
        { echo "Startup script does not match the verified HiDPI release." >&2; exit 1; }
elif ! cmp -s "tools/phxctl/$boot" "$p/gpu/$boot"; then
    stable=c5a07f3b5a5568fbf514a6b00a4b41ee6ec2c762dc109463801302aad396caf5
    icon_guard=4b69c962d685afac8d427e5c8f17bad6a856403f84fe7c2634d954fbf7f095bf
    readiness=281c635f5fb6e7ebb890db2510c6108f7a3fa6935044ddb4546c4fead820c14f
    scanout=1ad570779aa4dcaf974643a354dc8c0e54026ed129fb7e70b42065676daac9ed
    rebind=71bbb29d30c27603ee33c1dded55545e266e65421f102a0d4f53244da108ca3b
    compositor=8cb06e77440d7bec1be87e675700bee5b6293f4eb7539cdb36dec9c190f9cec7
    lowering=e63a0c4b4611356b67d0e1184bc1a1044ba820af1cd74495ce40f8fdf428b2bb
    logo_auto=f5478601a7bcff81b53c6dbc2a34b8136384aeb131936a6a8acbe4d4149a1b6e
    report_watch=e4f5f645fe1364b7eba75bfcb864e2d98218995360b62cb5fa56a80fd833f708
    case "$(shasum -a 256 "$p/gpu/$boot" | cut -d' ' -f1)" in
        "$logo_auto"|"$report_watch") echo "Exporting the installed startup script with automatic logo protection support." ;;
        "$stable") echo "Exporting the boot-tested startup script instead of the experimental checkout." ;;
        "$icon_guard") echo "Exporting the startup script with the IconServices plugin check." ;;
        "$compositor"|"$lowering") echo "Exporting the startup script with verified IconServices builds." ;;
        "$readiness"|"$scanout"|"$rebind") echo "Exporting the display readiness test build. Faster timing remains off on reinstall." ;;
        *) echo "Unrecognized installed startup script." >&2; exit 1 ;;
    esac
fi
for file in gfx_cg.sh sdma_idle.sh uclk.sh ptwalk.sh smumetrics.py; do
    cmp "tools/phxctl/$file" "$installed/$file"
    cp "tools/phxctl/$file" "$p/gpu/"
done
for file in navi32_up.sh bringup_navi32.sh; do
    cmp "tools/phxctl/$file" "$installed/phxctl/$file"
    cp "tools/phxctl/$file" "$p/gpu/phxctl/"
done
while read -r name hash size; do
    [[ -n $name && $name != \#* ]] || continue
    file="$installed/fw/navi32/$name"
    [[ $(stat -f %z "$file") == "$size" && $(md5 -q "$file") == "$hash" ]] ||
        { echo "Firmware mismatch: $name" >&2; exit 1; }
    cp "$file" "$p/gpu/fw/navi32/"
done <tools/firmware/fw.navi32.lock

cp tools/phxctl/local.phxboot.plist.in scripts/reinstall/restore.sh "$out/"
cp "$pins" "$out/verified.sha256"
cp docs/REINSTALL.md "$out/README.md"
cd "$out"
# Full releases need the IconServices pin. Earlier plugin-only candidates
# still require the original accelerator and translator from the base set.
if [[ $pins != "$base" ]]; then
    grep -Fq "$candidate" "payload/gpu/$boot" || { echo "Startup script lacks this icon driver pin." >&2; exit 1; }
elif [[ $candidate == 48fdead8e1ce6d432739a4633a9bf36eb71b9571186e5082ff607118b5bb4ac1 ||
      $candidate == 6b80c8033c7ba9179505e6ec40dd6a164de9e115b2ed8ca48366da8d90665dfe ||
      $candidate == e504549cd0f0e6ab9a7badaab0d6d3a1aff9055c45378169f726bbb441d81ca5 ||
      $candidate == fa121874296d6755476180a0b6d72e76f482f954a288ec3884ca144b6c30c4d0 ||
      $candidate == 46c72c56818d5ab686f9a43dc55bce5ff40635a4a189a73b698fe680d0a0f74d ||
      $candidate == 0ed20eded3e0f5d1051e93770bc1064cab0b725673d4f71198655bc1942cca28 ||
      $candidate == 07314257a0fa5824e743e3f21341f1a92e9c046c8b3b55b5be59126266411d85 ||
      $candidate == ed3007ae47a1a4c991325b2afefafebe2adfbfb96dd766b05329474043ead5f8 ]]; then
    awk -v file="$plugin" -v hash="$candidate" '
        $2 == file { print hash "  " file; matched++; next }
        { print }
        END { if (matched != 1) exit 1 }
    ' verified.sha256 >verified.new
    mv verified.new verified.sha256
    echo "Candidate Metal plugin. Keep the previous kit until a successful login and desktop check."
    echo "## Candidate Metal plugin" >>README.md
    echo "This plugin passed application tests. Confirm a successful restart and accelerated desktop before using this kit for recovery. Keep the previous boot-tested kit." >>README.md
fi
shasum -a 256 -c verified.sha256
find payload -type f | LC_ALL=C sort | while IFS= read -r file; do
    shasum -a 256 "$file"
done >SHA256SUMS
shasum -a 256 restore.sh local.phxboot.plist.in verified.sha256 README.md >>SHA256SUMS
bash restore.sh --check
echo "Verified private export in $out"
