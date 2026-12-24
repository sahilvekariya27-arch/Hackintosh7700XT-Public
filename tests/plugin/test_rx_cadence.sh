#!/bin/bash
# CPU tests only. No GPU device creation, installation or administrator access.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
headers="$PWD/deps/Vulkan-Headers/include"
if [[ ! -r "$headers/vulkan/vulkan.h" ]]; then headers="$PWD/deps/mesa/include";fi
headers=${VULKAN_HEADERS:-"$headers"}
[[ -r "$headers/vulkan/vulkan.h" ]] || { echo 'Set VULKAN_HEADERS to the Vulkan include directory.' >&2; exit 1; }
options=()
case "$#" in
    0) ;;
    1) case "$1" in
        --sanitize) options=(-fsanitize=address,undefined -fno-sanitize-recover=all);;
        --bench) ;;
        *) exit 2;;
    esac;;
    *) exit 2;;
esac
# Apple bash 3.2 treats an empty array as unset under nounset.
set +u
xcrun clang -fobjc-arc -O2 -Wno-protocol -Wno-incomplete-implementation -I "$headers" \
    tests/plugin/test_rx_cadence.m -framework Foundation -framework Metal -framework IOSurface \
    -framework IOKit -framework CoreFoundation -o "$tmp/host" "${options[@]}"
if [[ "$1" == --bench ]]; then
    env -i PATH=/usr/bin:/bin HOME="$tmp" NVMTL_LOG_PATH="$tmp/test.log" "$tmp/host" --bench
    exit 0
fi
set -u
for variant in RX_TEST_DEFAULT=1 NVMTL_FASTGATE=0 NVMTL_FASTGATE=1 NVMTL_DYNBUF=4 NVMTL_SETCACHE=1 RX_TEST_SSBO=1 NVMTL_NO_DIRTYONLY=1; do
    env -i PATH=/usr/bin:/bin HOME="$tmp" NVMTL_LOG_PATH="$tmp/test.log" "$variant" "$tmp/host"
done
