#!/bin/bash
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Run from the desktop of a machine with the Vermilion stack installed.
# Builds and removes its own offscreen test bundle. No live rule changes.
# QHD_FRAMES=1 HIDPI_FRAMES=1 includes the four larger backing sizes.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/../.." && pwd)
src=${1:-"$root/src/metal-plugin"}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/nvmtl-waits.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
# Compare the probe's loaded classes against dyld's physical image path.
tmp=$(cd "$tmp" && pwd -P)
mkdir -p "$tmp/src" "$tmp/scripts"
cp -R "$src" "$tmp/src/metal-plugin"
cp -R "$root/scripts/build" "$tmp/scripts/build"
bundle="$tmp/NVMTLDriver.bundle"
cp -R /Library/GPUBundles/NVMTLDriver.bundle "$bundle"
export VERMILION_OUT="$bundle/Contents/MacOS"
export VULKAN_HEADERS=${VULKAN_HEADERS:-"$root/deps/mesa/include"}

xcrun clang -O2 -fobjc-arc -framework Foundation -framework Metal -framework IOKit -framework IOSurface \
  "$root/tests/plugin/test_compositor_waits.m" -o "$tmp/probe"
export NVMTL_LOG_PATH="$tmp/metal.log" MESA_SHADER_CACHE_DIR="$tmp/mesa" NVMTL_AIRCACHE="$tmp/air"
mkdir "$MESA_SHADER_CACHE_DIR" "$NVMTL_AIRCACHE"
export NVMTL_ENABLE=1 NVMTL_ASYNC_COMMIT=1
unset NVMTL_TEST_REDRAW
case " ${PLUGIN_DEFS:-} " in
    *" -DNVMTL_RX7700_TUNED "*) export NVMTL_TEST_REDRAW=1 ;;
esac
unset NVMTL_WS_WAIT_COMPLETION NVMTL_DEBUG_WAIT_EACH NVMTL_WS_SCANOUT_TILED NVMTL_WS_SCANOUT_VRAM
build_probe_driver() {
    /bin/sh "$tmp/scripts/build/plugin.sh" >"$tmp/build.log" 2>&1 || { tail -80 "$tmp/build.log"; exit 1; }
    codesign --force --sign - "$bundle"
    codesign --verify --strict --deep "$bundle"
}
probe_wait() {
    local mode=$1
    if ! "$tmp/probe" "$VERMILION_OUT/NVMTLDriver" "$mode" >"$tmp/$mode.log" 2>&1; then
        tail -8 "$tmp/$mode.log" >&2
        exit 1
    fi
    echo "$mode $(tail -1 "$tmp/$mode.log")"
}

# Cover ordinary clients first, before the compositor-only test edits.
build_probe_driver
probe_wait app
probe_wait shared
probe_wait direct
if [[ "${QHD_FRAMES:-0}" == 1 ]]; then
    xcrun clang -O2 -fobjc-arc -framework Foundation -framework Metal -framework IOKit -framework IOSurface \
      "$root/tests/plugin/test_qhd_frames.m" -o "$tmp/frames"
    for mode in 0 1; do
        if ! NVMTL_APP_TILING=$mode "$tmp/frames" "$VERMILION_OUT/NVMTLDriver" app >"$tmp/app-$mode.log" 2>&1; then
            tail -10 "$tmp/app-$mode.log" >&2
            exit 1
        fi
        grep -E '^(QHD |late frame=|cadence |APP PASS)' "$tmp/app-$mode.log"
    done
fi

# Exercise the same branches without renaming this process, submitting
# surface marks to the kernel or turning on any display presentation code.
# Fail if the fixture stops matching the implementation.
python3 - "$tmp/src/metal-plugin" <<'PY'
import sys
from pathlib import Path
src = Path(sys.argv[1])
qhd = 'static BOOL nvmtl_ws_qhd_scanout(' in (src/'NVMTLDevice.m').read_text()
for filename, signature in [
    ('NVMTLDevice.m', 'static BOOL nvmtl_ws_qhd_scanout('),
    ('NVMTLEventSync.m', 'static BOOL nvmtl_ws_kernel_waits(void) {'),
    ('NVMTLWSCapture.m', 'static BOOL nvmtl_ws_capture_log_on(void) {'),
    ('NVMTLObjects.m', '- (BOOL)commitAndWaitUntilSubmitted {'),
]:
    if filename == 'NVMTLDevice.m' and not qhd:
        continue
    path = src / filename
    source = path.read_text()
    begin = source.index(signature)
    end = source.index('\n}', begin)
    body = source[begin:end]
    if body.count('getprogname()') != 2:
        raise SystemExit('Unexpected compositor check in ' + filename)
    body = body.replace('getprogname()', '"WindowServer"')
    if filename == 'NVMTLEventSync.m':
        body = body.replace('nvmtl_vk_surface_gpu_mark(0, 0) == 0', '1')
    source = source[:begin] + body + source[end:]
    if filename == 'NVMTLEventSync.m':
        source = source.replace('(void)nvmtl_vk_surface_gpu_mark(sid, pending);', '(void)sid; (void)pending;')
        source = source.replace('return nvmtl_vk_surface_gpu_mark(sid, pending) == 0;',
                                '(void)sid; return !pending || !getenv("TEST_DECLINE_MARK");')
        if 'nvmtl_vk_surface_gpu_mark(' in source:
            raise SystemExit('Unexpected display mark in test copy')
        if qhd:
            source += '''
// Test holds the class lock so the worker cannot concurrently retire these submissions.
unsigned nvmtl_test_ahead(void) {
    nvmtl_gsub_ahead_pass();
    return atomic_load(&gsub_inflight);
}
'''
    path.write_text(source)
path = src/'NVMTLWSPresent.m'
source = path.read_text()
for fn in ('nvmtl_ws_gpu_present_on', 'nvmtl_ws_gpu_async_on'):
    start = source.index('static BOOL '+fn+'(void) {')
    end = source.index('\n}',start)
    source = source[:source.index('{',start)+1]+' return NO;'+source[end:]
path.write_text(source)
PY

build_probe_driver
probe_wait schedule
probe_wait capture
if [[ "${QHD_FRAMES:-0}" == 1 ]]; then
    for mode in 0 1; do
        if ! NVMTL_WS_QHD=$mode "$tmp/frames" "$VERMILION_OUT/NVMTLDriver" >"$tmp/qhd-$mode.log" 2>&1; then
            tail -10 "$tmp/qhd-$mode.log" >&2
            tail -8 "$NVMTL_LOG_PATH" >&2
            exit 1
        fi
        grep '^QHD ' "$tmp/qhd-$mode.log"
        if [[ "${HIDPI_FRAMES:-0}" == 1 ]]; then
            for size in 3414x1920 3840x2160 4096x2304 4608x2592; do
                log="$tmp/qhd-$mode-$size.log"
                if ! NVMTL_WS_QHD=$mode NVMTL_TEST_BACKING=$size \
                    "$tmp/frames" "$VERMILION_OUT/NVMTLDriver" >"$log" 2>&1; then
                    tail -12 "$log" >&2
                    exit 1
                fi
                echo "Backing $size"
                grep '^QHD ' "$log"
            done
        fi
    done
fi
export NVMTL_WS_WAIT_COMPLETION=1
probe_wait fallback
