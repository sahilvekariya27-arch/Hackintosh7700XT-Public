#!/bin/bash
# Run from the unpacked private kit, or pass the paths to the kit and headers.
set -euo pipefail
umask 077
src=$(cd "$(dirname "$0")/../.." && pwd -P)
kit=${1:-"$(dirname "$src")"}
headers=${2:-"$kit/Headers"}
dir=$(mktemp -d "${TMPDIR:-/tmp}/RX7700-rebuild-XXXXXXXX")
echo "Rebuilding into $dir"
export VULKAN_HEADERS="$headers"
unset PLUGIN_DEFS
for variant in Candidate Probe; do
    case "$variant" in
        Candidate) export PLUGIN_DEFS=-DNVMTL_RX7700_TUNED ;;
        Probe) export PLUGIN_DEFS=-DNVMTL_RX_PROBE ;;
    esac
    path="$dir/$variant/NVMTLDriver.bundle"
    ditto "$kit/Original/NVMTLDriver.bundle" "$path"
    export VERMILION_OUT="$path/Contents/MacOS"
    /bin/sh "$src/scripts/build/plugin.sh"
    codesign -fs - "$path"
    codesign --verify --deep --strict "$path"
    diff -rq "$path" "$kit/$variant/NVMTLDriver.bundle"
    echo "$variant matches the packaged bundle."
done
xcrun clang -fobjc-arc -O2 -Wall -Werror "$src/tests/smoothness/frames.m" -framework Foundation -framework IOKit -framework Metal -o "$dir/frames"
xcrun clang -fobjc-arc -O2 "$src/tests/smoothness/presentation.m" -framework Cocoa -framework QuartzCore -o "$dir/presentation"
