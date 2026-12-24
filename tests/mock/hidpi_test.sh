#!/bin/bash
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Generated pixels by default. HIDPI_METAL=1 also runs offscreen Metal on the target.
set -euo pipefail
cd "$(dirname "$0")"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
flags=(-std=c++17 -Wall -Wextra -Werror -O2)
"${CXX:-clang++}" "${flags[@]}" hidpi_test.cpp -o "$scratch/pixels"
"$scratch/pixels" bench
if [[ "${HIDPI_METAL:-0}" == 1 ]]; then
    clang++ "${flags[@]}" -fobjc-arc -framework Foundation -framework IOSurface -framework Metal \
        ../plugin/test_hidpi.mm -o "$scratch/offscreen"
    "$scratch/offscreen"
fi
