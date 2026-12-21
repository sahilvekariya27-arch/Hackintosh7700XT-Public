#!/bin/sh
# SPDX-License-Identifier: MIT
# Optionally pass the local EDID file and the folder with two Ubuntu captures.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"${CXX:-clang++}" -std=c++17 -Wall -Wextra -Werror -I"$here/../../src/vermilion-boot" \
    "$here/hdmi_audio_test.cpp" -o "$tmp/hdmi"
"$tmp/hdmi"
"${CXX:-clang++}" -std=c++17 -Wall -Wextra -Werror -I"$here/../../src/vermilion-boot" \
    "$here/hdmi_route_test.cpp" -o "$tmp/route"
"$tmp/route"
"${CXX:-clang++}" -std=c++17 -Wall -Wextra -Werror "$here/hdmi_volume_test.cpp" -o "$tmp/volume"
"$tmp/volume"
if [ "$#" = 2 ]; then
    "$tmp/route" "$1"
    python3 -I "$here/hdmi_audio_capture.py" "$2" >"$tmp/values"
    "$tmp/hdmi" "$1" "$tmp/values"
fi
