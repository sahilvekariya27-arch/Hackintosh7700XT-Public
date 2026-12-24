#!/bin/bash
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Generate an Objective-C namespace only for the Core Image test build.
# Use the same flags as the staged build plus -include /path/to/ci-prefix.h.
# Never install or publish that probe as a driver.
set -euo pipefail
classes() {
    xcrun nm -gjU "$1" | sed -n 's/^_OBJC_CLASS_\$_//p' | LC_ALL=C sort -u
}
[[ $# == 1 || $# == 2 ]] || exit 2
names=$(classes "$1")
[[ -n "$names" ]]
if grep -Ev '^NVMTL[A-Za-z0-9_]+$' <<<"$names" >&2; then exit 1; fi
grep -qx 'NVMTLDevice' <<<"$names"
if [[ $# == 1 ]]; then
    awk '{printf "#define %s RXCIProbe%s\n", $1, $1}' <<<"$names"
else
    expected=$(sed 's/^/RXCIProbe/' <<<"$names")
    actual=$(classes "$2")
    [[ "$actual" == "$expected" ]] || { echo 'Unexpected class names in Core Image probe' >&2; exit 1; }
    echo "Verified $(echo "$actual" | awk 'END{print NR}') separate probe classes"
fi
