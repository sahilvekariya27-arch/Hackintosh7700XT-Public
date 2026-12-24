# Full-size HiDPI app backing test

The RX 7700 XT tuned build accepts a 4608 × 2592 app surface at a 2304 × 1296 workspace. The display remains 2560 × 1440. The original 2560 × 1440 size limit applies to other large window shapes. This checks the additional size in the app renderer only. WindowServer, screen capture, the monitor signal and HDMI audio are outside the scope of the change.

The first clear draws directly. Reusing that surface after at least three blended draws with a full viewport and scissor allows the next clear to use GPU-local storage. The driver copies the result back before ending the encoder. A subsequent lightweight frame demotes it. The existing four-slot limit allows up to about 182.25 MiB of unpadded pixel storage per process for this path, plus driver metadata. Unallocated slots and partial loads use direct drawing.

## Running the isolated check

Run from the source root on the 100 Hz test system with a working Vermilion driver, the expected RX 7700 XT, and healthy counters. Specify the absolute path to the executable inside a separately built signed Metal bundle. Select `tiled` for the revised build compiled with `-DNVMTL_RX7700_TUNED` or `direct` for the prior build. Supply only trusted local driver code.

```sh
(
  set -eu
  : "${DRIVER:?Set DRIVER to the absolute Metal executable path}"
  : "${MODE:?Set MODE to tiled or direct}"
  test "$(sysctl -n debug.phxfb_flip)" = 1
  test "$(sysctl -n debug.phxscan)" = 0
  sysctl -n debug.phxfaultdef_stat | grep -q 'fault STATUS 0x00000000'
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  xcrun clang -fobjc-arc -O2 -framework Foundation -framework Metal \
    -framework IOKit -framework IOSurface tests/smoothness/app_backing.m -o "$tmp/check"
  export NVMTL_ENABLE=1 NVMTL_LOG_PATH="$tmp/log"
  export NVMTL_AIRCACHE="$tmp/air" MESA_SHADER_CACHE_DIR="$tmp/mesa"
  mkdir "$tmp/air" "$tmp/mesa"
  unset NVMTL_APP_TILING NVMTL_CHECK_TILES NVMTL_CHECK_APP_BACKING
  NVMTL_CHECK_TILES=1 "$tmp/check" "$DRIVER" "$MODE"
  NVMTL_CHECK_APP_BACKING=1 "$tmp/check" "$DRIVER" "$MODE"
  NVMTL_APP_TILING=0 NVMTL_CHECK_TILES=1 "$tmp/check" "$DRIVER" direct
  "$tmp/check" "$DRIVER" "$MODE"
)
```

The first check compares all pixels on five private targets, including a fifth direct fallback and odd scissor edges. Both BGRA8 and its sRGB variant are covered. The second covers capture exclusion, partial updates, same-surface sampling and demotion. The third checks opt-out. The final command prints microseconds from encoding through completion for 48 eight-layer frames after four warm-up frames. Sleep time and pixel checks are outside the timed interval. Alternate the order of builds and keep the same translator. A duration over 10 ms exceeds one nominal refresh budget. Only a live display test can measure desktop presentation.
