#!/bin/bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/rp13400.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
flags=(-std=c11 -Wall -Wextra -Werror)
if [[ "${1:-}" == --this-cpu ]]; then flags+=(-DLOCAL_CPUID); fi
clang "${flags[@]}" -O2 test.c -o "$tmp/unit"
"$tmp/unit"
clang "${flags[@]}" -O1 -fsanitize=address,undefined -fno-sanitize-recover=all test.c -o "$tmp/checked"
"$tmp/checked"
if [[ "$(uname -sm)" == 'Darwin x86_64' ]]; then
    ./build.sh
    module=build/Raptor13400F.kext/Contents/MacOS/Raptor13400F
    nm -u "$module" | LC_ALL=C sort > "$tmp/imports"
    diff -u imports.txt "$tmp/imports"
    codesign --verify --strict --deep build/Raptor13400F.kext
    strings "$module" > "$tmp/strings"
    if grep -e '/Users/' -e 'raptor13400f_trial' -e 'HybridPM' -e 'VermilionAccel' "$tmp/strings"; then
        echo 'Unexpected path, active feature or dependency' >&2
        exit 1
    fi
    echo "Read-only build and import checks passed"
fi
