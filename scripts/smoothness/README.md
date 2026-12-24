# RX 7700 XT local test kit

The private package is built for one machine running 25G342. Do not redistribute the installed files. The code changes are confined to the Metal plugin. Use a test directory with no other files. Do not overwrite an existing Original directory.

- Build the Metal source with the existing scripts/build/plugin.sh. The packaged driver uses PLUGIN_DEFS=-DNVMTL_RX7700_TUNED. The comparison build uses -DNVMTL_RX_PROBE and reads NVMTL_RX_PROBE_MODE at process initialization. Normal builds leave both paths off. Neither build changes global settings.
- The baseline is the installed build reproduced from b712843. Use the kit's Headers directory for VULKAN_HEADERS. Source/scripts/smoothness/rebuild.sh builds in a new temporary directory and checks both plugin bundles against the kit. It needs Apple's command-line tools and the original signed translator from the private kit.
- prepare.py generates only the candidate copy of the startup script and inventory. switch.py pins both exact signed bundles and both startup versions. It refuses a different build. Never retarget its hashes without repeating the comparisons and recovery tests.
- Run the manual Benchmark.command in the kit to compare the original with the release. It measures offscreen work in separate processes and observes the current desktop with a seven-second nonactivating test panel. The panel closes automatically. It does not load the candidate into WindowServer.
- To repeat the instrumented comparison, run the following in the kit directory using an unused output directory.

```sh
/usr/bin/python3 -I compare.py "$PWD" "$PWD/NewMatrix" matrix 5 80
/usr/bin/python3 -I kit.py Rehearse
/usr/bin/python3 -I Source/scripts/smoothness/rehearse-recovery.py "$PWD"
```

## Method

Each scene uses one queue, a shared BGRA8 render target, real Metal draw calls translated to Vulkan and a CPU wait for completed status. A six-frame warm-up precedes timing. Full-image readbacks after warm-up and the last frame check the expected alpha composite with a one-code-value RGB tolerance and exact alpha. The render target is cleared to blue on every frame. Pipeline construction and pixel readback are outside the timed region.

| Scene | Work per command buffer |
|---|---|
| 0 | 1,024 indexed triangles in 512 scissor regions at 2560 × 1440, changing offsets per row |
| 1 | 64 indexed triangles in 32 regions with a programmable read of the previous color at 2560 × 1440 |
| 2 | Four full-surface source-alpha layers at 2560 × 1440 |
| 3 | Four full-surface source-alpha layers at 4608 × 2592, the actual HiDPI backing size |

Elapsed time runs from command buffer creation through completion on the calling thread. It includes CPU scheduling and driver work. Encoding time ends after endEncoding. The nearest-rank P95 and P99 use the pooled frames of each scene. Each run rotates the order of variants. The first scene also checks 4,096 GPU compute results per process.

Probe modes 0, 1, 2 and 3 represent control, command reuse, fetch descriptor reuse and both. The probe prints the number of topology hits, vertex hits, index hits, index binds, descriptor hits, descriptor allocations, fetch barriers and existing pipeline hits in that order. Probe counts include warm-up. A mismatched active mode, unexpected count, second loaded driver image, failed completion or bad pixel fails the test. The release has no counters or mode selector.

The binding state is local to one command buffer. Switching pipelines or starting a render pass clears the validity mask. Patch draws invalidate primitive state. Dynamic binding strides are validated before any hit. Four direct-mapped vertex entries store slot, handle, offset and stride. Both direct and indirect indexed drawing use the same range checks and cache. The programmable blending path reuses the same immutable input-attachment descriptor only within a pass and for the same fetch mask. Every bind and every dependency between a color write and an input-attachment read remains. Fixed-function alpha blending already avoids those barriers.

## Limitations

The isolated device initializer depends on this driver's NMXAccel service and macOS private Metal stack. There is no API compatibility promise for a later OS. Timings do not cover every vertex format, tessellation, multisample pattern, third-party application or shader. The display sampler reads software counters approximately every 1.1 ms. It cannot observe panel light output or identify which process caused a missed refresh. Compare like-for-like desktop runs only.

Before timing, compare.py tests the original and candidate on twelve small targets. The first eight exercise new buffer identities, offsets, index widths and pass-local attachments. The last four change stride at a fixed offset, switch between static and dynamic pipelines, alternate direct and indirect indexed drawing, and switch from triangle lists to strips. The expected coverage differs if a stale binding survives. The presentation sampler returns failure if counters disappear, health checks fail or its worker times out.
