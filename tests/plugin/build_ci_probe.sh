#!/bin/bash
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Test only. Provide the staged executable and an empty output directory.
set -euo pipefail
[[ $# == 2 && "$1" == /* && "$2" == /* && -f "$1" && ! -e "$2" ]]
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# PLUGIN_DEFS uses word splitting for its extra flags.
[[ "$tmp" != *[[:space:]]* ]] || exit 2
bash "$root/tests/plugin/ci_probe_namespace.sh" "$1" >"$tmp/ci-prefix.h"
mkdir -p "$tmp/src" "$tmp/scripts"
cp -R "$root/src/metal-plugin" "$tmp/src/"
cp -R "$root/scripts/build" "$tmp/scripts/"
# The forwarding tables use literal runtime names. Compiling prefixed
# class tokens alone leaves those tables targeting the system plugin.
file="$tmp/src/metal-plugin/NVMTLForward.m"
sed -E 's/"(NVMTL[A-Za-z0-9_]+)"/"RXCIProbe\1"/g' "$file" > "$file.tmp"
mv "$file.tmp" "$file"
grep -q '"RXCIProbeNVMTLTexture"' "$file"
export VULKAN_HEADERS="${VULKAN_HEADERS:-$root/deps/Vulkan-Headers/include}"
export PLUGIN_DEFS="${PLUGIN_DEFS:-} -include $tmp/ci-prefix.h" VERMILION_OUT="$2"
sh "$tmp/scripts/build/plugin.sh"
bash "$root/tests/plugin/ci_probe_namespace.sh" "$1" "$2/NVMTLDriver"
