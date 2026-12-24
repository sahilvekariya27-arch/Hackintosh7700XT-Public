#!/bin/bash
# SPDX-License-Identifier: MIT
# The input is the private directory produced by export.sh, never a source checkout.
set -euo pipefail
umask 022
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COPYFILE_DISABLE=1
cd "$(dirname "${BASH_SOURCE[0]}")"
die() { echo "$*" >&2; exit 1; }
system=/Library/RX7700XT
gpu="$system/gpu"
driver=/Library/GPUBundles
kext=/Library/Extensions/VermilionAccel.kext
job=/Library/LaunchDaemons/local.phxboot.plist
fresh() { [[ ! -e "$1" && ! -L "$1" ]] || die "Existing installation or conflict at $1. No upgrade attempted."; }

verify() {
    [[ -f SHA256SUMS && -d payload && -f verified.sha256 ]] || die "Run from the extracted private kit."
    [[ -z $(find payload ! -type f ! -type d -print) ]] || die "Unexpected link or special file."
    shasum -a 256 -c SHA256SUMS >/dev/null
    shasum -a 256 -c verified.sha256 >/dev/null
    [[ $(find payload -type f | LC_ALL=C sort) == "$(cut -c67- SHA256SUMS | grep '^payload/' | LC_ALL=C sort)" ]] ||
        die "Unexpected payload contents."
    codesign --verify --strict --deep payload/VermilionAccel.kext
    codesign --verify --strict --deep payload/NVMTLDriver.bundle
    codesign --verify --strict payload/libvulkan_radeon.dylib
    echo "Payload hashes and signatures passed."
}

# VermilionAccel also publishes an NMXAccel personality for the RX 7700 XT.
# A second stack can be present on disk before it shows in kmutil showloaded.
check_extensions() {
    local name path ids
    for name in NMXGPU NMXAccel; do
        path="${1:-}/Library/Extensions/$name.kext"
        [[ ! -e $path && ! -L $path ]] ||
            die "Conflicting graphics extension at $path. Check the active and next-boot drivers before continuing."
    done
    path="${1:-}/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
    if [[ -f $path ]]; then
        ids=$(kmutil inspect -a x86_64 --show-kext-uuids -A "$path") ||
            die "Cannot verify the next-boot extension collection."
        if grep -Eq '^com\.nullmoth\.NMX(Accel|GPU)[[:space:]]' <<<"$ids"; then
            die "The next-boot extension collection still contains a conflicting NullMoth driver."
        fi
    fi
}

hardware() {
    check_extensions
    [[ $(uname -m) == x86_64 && $(sw_vers -buildVersion) == 25G342 ]] ||
        die "This private runtime was verified on Intel Tahoe 26.7.3 (25G342) only."
    ioreg -r -c IOPCIDevice -d1 -l | grep -F '"pci1002,747e"' >/dev/null || die "Expected an RX 7700 XT."
    ioreg -r -c PhxBringup -d1 | grep -E '"phx-build" = 135$' >/dev/null || die "Boot from the matching build 135 USB."
    kmutil showloaded 2>/dev/null | grep -F 'org.voodoo.driver.VoodooHDA ' >/dev/null || die "Missing USB HDMI audio kext."
}

# Another installer can replace RADV while the running desktop still has
# the original image mapped. Check the file new apps and the next boot load.
check_radeon() {
    local lib="${1:-}$driver/nvmtl/libvulkan_radeon.dylib" expected
    expected=$(awk '$2 == "payload/libvulkan_radeon.dylib" {print $1}' verified.sha256)
    [[ $expected =~ ^[0-9a-f]{64}$ && -f $lib && ! -L $lib &&
       $(shasum -a 256 "$lib" | cut -d' ' -f1) == "$expected" ]] ||
        die "Installed Radeon library does not match this kit. Check $lib before restarting or enabling acceleration."
}

# Both the preview and clean install use this layout. Privileged boot code
# stays in a root-owned directory even if the new login name changes.
stage() {
    local root="$1" user="$2" base="$1$system" bundles="$1$driver" plist="$1$system/local.phxboot.plist"
    for target in "$system" "$kext" "$driver/NVMTLDriver.bundle" "$driver/nvmtl" "$driver/nvmtl-allow.txt" \
                  "$job" /usr/local/sbin/{phxctl,mesboot} /var/db/phxboot.pending; do
        fresh "$root$target"
    done
    [[ "$user" =~ ^[a-zA-Z0-9._-]+$ ]] || die "Unsupported login name."
    mkdir -p "$base" "$root/Library/Extensions" "$root/usr/local/sbin" "$bundles"/nvmtl/{aircache,spvcache}
    cp -R payload/gpu "$base/"
    cp -R payload/VermilionAccel.kext "$root$kext"
    cp -R payload/NVMTLDriver.bundle "$bundles/"
    install -m 755 payload/libvulkan_radeon.dylib "$bundles/nvmtl/"
    install -m 755 payload/mesboot payload/phxctl "$root/usr/local/sbin/"
    install -m 755 payload/phxctl "$base/gpu/phxctl.bin"
    printf '# Metal probe only until GPU bring-up\n' > "$bundles/nvmtl-allow.txt"
    touch "$base/gpu"/phxboot-{sdma,cg}
    printf '456\n' >"$base/gpu/phxboot-uclk"
    sed -e "s|@PHX_ROOT@|$gpu|g" -e "s|@PHX_USER@|$user|g" local.phxboot.plist.in > "$plist"
    plutil -insert EnvironmentVariables.PHXBOOT_G -string "$gpu" "$plist"
    plutil -insert EnvironmentVariables.PHXBOOT_HOME -string "$system" "$plist"
    plutil -insert EnvironmentVariables.PHXBOOT_WSPTMP -string "$system/private" "$plist"
    plutil -lint "$plist"
    [[ $(plutil -extract ProgramArguments.1 raw -o - "$plist") == "$gpu/phxboot-navi32.sh" ]]
    chmod -R go-w,a+rX "$base" "$root$kext" "$bundles/NVMTLDriver.bundle" "$bundles/nvmtl"
    chmod 755 "$base/gpu/metaltest" "$base/gpu/"*.sh "$base/gpu/phxctl/"*.sh
    # Keep the probe log and WindowServer preference scratch files private.
    mkdir -m 700 "$base/private"
    if [[ -z "$root" ]]; then
        chown -R root:wheel "$base" "$root$kext" "$bundles/NVMTLDriver.bundle" "$bundles/nvmtl" \
            "$bundles/nvmtl-allow.txt" "$root/usr/local/sbin/"{phxctl,mesboot}
        chown _windowserver:wheel "$bundles"/nvmtl/{aircache,spvcache}
    fi
    codesign --verify --deep --strict "$root$kext"
    codesign --verify --deep --strict "$bundles/NVMTLDriver.bundle"
    cmp payload/libvulkan_radeon.dylib "$bundles/nvmtl/libvulkan_radeon.dylib"
    cmp payload/gpu/phxboot-navi32.sh "$base/gpu/phxboot-navi32.sh"
}

latest_boot() {
    local boot started
    boot=$(sysctl -n kern.boottime | awk '{gsub(",", "", $4); print $4}')
    started=$(date -r "$boot" '+%Y-%m-%d %H:%M:%S')
    awk -v start="$started" '/^== .* phxboot\(navi32,/ { lines=""; active=(($2 " " $3) >= start) }
        active { lines=lines $0 "\n" } END { printf "%s",lines }' /var/log/phxboot.log
}

# The test harness sources only the functions to exercise a temporary root.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then return 0; fi

case ${1:-} in
    --check)
        [[ $EUID != 0 ]] || die "Check as the desktop user."
        verify
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        stage "$tmp" "$(id -un)"
        echo "Temporary layout passed. No system files changed."
        exit 0 ;;
    --status)
        hardware
        check_radeon
        latest_boot | grep -E '^== |^navi32 up|^NMXAccel|^SUCCESS|^phxfb-squat |^no desktop|^done |^HDMI'
        ioreg -r -c PhxBringup -d1 | grep -E 'phx-qhd-status|phx-hdmi-audio-status|phx-hdmi-framebuffer' || echo "No HDMI status yet."
        nvram phxfb-squat 2>/dev/null || echo "No next desktop request."
        exit 0 ;;
    --install|--start|--enable) ;;
    *) die "Usage: bash restore.sh --check|--install|--start|--enable|--status" ;;
esac

[[ $EUID == 0 && -n ${SUDO_USER:-} && $SUDO_USER != root ]] || die "Run this stage with sudo from the new desktop account."
verify
hardware
for key in phxfb-squat phxfb-boot; do
    if nvram "$key" >/dev/null 2>&1; then die "A framebuffer request already exists. Stop and check $key."; fi
done
if [[ $1 == --install ]]; then
    stage "" "$SUDO_USER"
    echo "System files staged. The boot daemon is still inactive."
    if ! kmutil load -p "$kext"; then
        echo "Kext load did not complete. Check approval in Privacy & Security and review the kmutil message before --start." >&2
        exit 1
    fi
    echo "Continue with --start after the kext is approved."
    exit 0
fi

check_radeon
cmp payload/gpu/phxboot-navi32.sh "$gpu/phxboot-navi32.sh"
[[ $(plutil -extract EnvironmentVariables.PHX_USER raw -o - "$system/local.phxboot.plist") == "$SUDO_USER" ]] ||
    die "Use the same desktop account as --install."
kmutil showloaded 2>/dev/null | grep -F 'org.vermilion.accel ' >/dev/null ||
    kmutil load -p "$kext"
kmutil showloaded 2>/dev/null | grep -F 'org.vermilion.accel ' >/dev/null || die "Accelerator still unavailable."
if [[ $1 == --start ]]; then
    fresh "$job"
    install -o root -g wheel -m 644 "$system/local.phxboot.plist" "$job"
    echo "Daemon installed for next boot. Restart via USB and wait for the firmware-display pass."
    exit 0
fi

cmp "$system/local.phxboot.plist" "$job"
for flag in "$gpu"/phxboot-{failed,off,auto,desktop,qhd-rgb,qhd-hdmi} /var/db/phxboot.pending; do fresh "$flag"; done
log=$(latest_boot)
for line in '^navi32 up: compute \+ gfx queues ready' '^NMXAccel up' '^no desktop arm: GOP \+ Metal for apps' '^done '; do
    grep -E "$line" <<<"$log" >/dev/null || die "Missing a successful firmware-display boot. Read /var/log/phxboot.log."
done
probe=$(sudo -u "$SUDO_USER" "$gpu/metaltest" 2>&1) || die "Metal test failed."
[[ $probe == *"using device: "*"7700"* && $probe == *"COMPUTE RESULT: 4096/4096 correct"* ]] || die "Unverified compute result."
touch "$gpu"/phxboot-{qhd-rgb,qhd-hdmi,auto}
if ! nvram phxfb-squat=qhd-rgb-audio || [[ $(nvram phxfb-squat) != $'phxfb-squat\tqhd-rgb-audio' ]]; then
    rm -f "$gpu"/phxboot-{qhd-rgb,qhd-hdmi,auto}
    nvram -d phxfb-squat || true
    die "Could not confirm the next boot request. Check NVRAM before restarting."
fi
sync
echo "Next USB boot requested 100 Hz RGB with HDMI audio. No restart performed."
