// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Included once from nvmtl_vk.c in the diagnostic build only. No file I/O,
// private window contents, new GPU queries, fence waits or threads.
static pthread_mutex_t rx_trace_lock = PTHREAD_MUTEX_INITIALIZER;
static nvmtl_rx_record rx_ring[RX_TRACE_CAPACITY];
static uint64_t rx_ticket, rx_misses;
static unsigned rx_head, rx_used;

static void nvmtl_rx_finish_record(nvk_cmdbuf *c, int status)
{
    nvmtl_rx_record r = c->rx_trace;
    r.status = status;
    r.sets = c->nsets;
    double start, end;
    if (status == RX_TRACE_SUCCESS && !nvmtl_vk_interval_seconds(&c->timing, &start, &end)) {
        r.gpu_start = (uint64_t)(start * 1e9 + .5);
        r.gpu_end = (uint64_t)(end * 1e9 + .5);
        r.uncertainty = c->timing.clock.uncertainty_ns;
    }
    if (pthread_mutex_trylock(&rx_trace_lock)) {
        __atomic_fetch_add(&rx_misses, 1, __ATOMIC_RELAXED);
        return;
    }
    if (rx_used == RX_TRACE_CAPACITY) {
        rx_head = (rx_head + 1) % RX_TRACE_CAPACITY;
        --rx_used;
        __atomic_fetch_add(&rx_misses, 1, __ATOMIC_RELAXED);
    }
    rx_ring[(rx_head + rx_used++) % RX_TRACE_CAPACITY] = r;
    pthread_mutex_unlock(&rx_trace_lock);
}

unsigned nvmtl_rx_timeline_read(nvmtl_rx_record *out, unsigned capacity, uint64_t *misses)
{
    if (misses) *misses = __atomic_load_n(&rx_misses, __ATOMIC_RELAXED);
    if (!out || !capacity || pthread_mutex_trylock(&rx_trace_lock)) return 0;
    unsigned count = capacity < rx_used ? capacity : rx_used;
    for (unsigned i = 0; i < count; ++i) out[i] = rx_ring[(rx_head + i) % RX_TRACE_CAPACITY];
    rx_head = (rx_head + count) % RX_TRACE_CAPACITY;
    rx_used -= count;
    pthread_mutex_unlock(&rx_trace_lock);
    return count;
}
