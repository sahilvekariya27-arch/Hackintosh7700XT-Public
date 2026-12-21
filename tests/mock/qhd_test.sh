#!/bin/sh
# SPDX-License-Identifier: MIT
# Host simulation only. Optional argument is the private capture directory.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"${CXX:-clang++}" -std=c++17 -Wall -Wextra -Werror -I"$here/../../src/vermilion-boot" \
    -I"$here/../../src/vermilion-accel/accel" "$here/qhd_test.cpp" -o "$tmp/qhd"
"$tmp/qhd"
if [ "$#" = 1 ]; then
    python3 -I "$here/qhd_capture.py" "$1" > "$tmp/registers"
    "$tmp/qhd" "$1/edid.bin" "$tmp/registers"
fi
