// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#pragma once
#include <stdint.h>
// Diagnostic builds only, in-process. All times are CLOCK_UPTIME_RAW ns.
// Zero indicates an unavailable stage. The ID is process-local and tracks
// one command buffer, not a displayed frame. UINT32_MAX means many surfaces.
typedef struct {
    uint64_t ticket, commit, begin, lock_request, lock_acquired, submit, returned;
    uint64_t gpu_start, gpu_end, uncertainty, wake;
    uint32_t surface, sets;
    int32_t status;
    uint32_t reserved;
} nvmtl_rx_record;
enum { RX_TRACE_CAPACITY = 256, RX_TRACE_SUCCESS = 0, RX_TRACE_SUBMIT_FAILED = 1,
       RX_TRACE_FENCE_FAILED = 2, RX_TRACE_WITNESS_FAILED = 3 };
#ifdef __cplusplus
extern "C" {
#endif
// Non-blocking drain, in completion order. Misses accumulate for the process.
__attribute__((visibility("default")))
unsigned nvmtl_rx_timeline_read(nvmtl_rx_record *out, unsigned capacity, uint64_t *misses);
#ifdef __cplusplus
}
#endif
