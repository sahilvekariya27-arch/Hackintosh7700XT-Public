#!/bin/sh
# SPDX-License-Identifier: MIT
# fetch_firmware.sh [--target navi31|navi32] [dest]: download the AMD microcode listed in fw.lock (or fw.navi32.lock)
# from linux-firmware (amdgpu/) and check each file's md5 against the lock file.
# Default target: navi32 -> $HOME/gpu/fw/navi32. Use --target navi31 for RX 7900 XT.
# The files are AMD's, redistributable in binary form under LICENSE.amdgpu (LICENSES/LICENSE.amdgpu.txt); this
# repository does not ship them. The files come from the linux-firmware commit pinned in the lock file
# (`linux-firmware-commit:`); LINUX_FIRMWARE_REF overrides it with another commit. A file whose md5 differs from
# the lock is rejected, since the bring-up offsets and sizes were measured on those revisions.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TARGET=${TARGET:-navi32}
if [ "${1:-}" = "--target" ]; then
  TARGET=${2:?missing target after --target}; shift 2
fi
case "$TARGET" in
  navi31) LOCK_NAME=fw.lock; DEFAULT_DEST="$HOME/gpu/fw/navi31" ;;
  navi32) LOCK_NAME=fw.navi32.lock; DEFAULT_DEST="$HOME/gpu/fw/navi32" ;;
  *) echo "unknown target '$TARGET' (expected navi31 or navi32)" >&2; exit 2 ;;
esac
LOCK=${FW_LOCK:-"$HERE/$LOCK_NAME"}
DEST=${1:-$DEFAULT_DEST}
PIN=$(sed -n 's/^# linux-firmware-commit: *\([0-9a-f]\{40\}\).*/\1/p' "$LOCK")
REF=${LINUX_FIRMWARE_REF:-$PIN}
[ -n "$REF" ] || { echo "$LOCK has no linux-firmware-commit line" >&2; exit 1; }
BASES=${LINUX_FIRMWARE_URL:-"https://gitlab.com/kernel-firmware/linux-firmware/-/raw/$REF/amdgpu https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/amdgpu?id=$REF"}
mkdir -p "$DEST"
grep -v '^#' "$LOCK" | while read -r f sum size; do
  [ -n "$f" ] || continue
  if [ -f "$DEST/$f" ] && [ "$(md5 -q "$DEST/$f")" = "$sum" ]; then echo "ok      $f"; continue; fi
  got=0
  for b in $BASES; do
    case $b in *\?id=*) url="${b%%\?id=*}/$f?id=${b#*\?id=}";; *) url="$b/$f";; esac
    if curl -fsSL --retry 3 -o "$DEST/$f.tmp" "$url" && [ "$(md5 -q "$DEST/$f.tmp")" = "$sum" ]; then
      mv "$DEST/$f.tmp" "$DEST/$f"; echo "fetched $f"; got=1; break
    fi
    rm -f "$DEST/$f.tmp"
  done
  [ $got = 1 ] || { echo "FAILED  $f: no copy with md5 $sum at ref $REF (the pinned commit is in $LOCK_NAME)" >&2; exit 1; }
done
echo "firmware in $DEST matches $LOCK_NAME"
