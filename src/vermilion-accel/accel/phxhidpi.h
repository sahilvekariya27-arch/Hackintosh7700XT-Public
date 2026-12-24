// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// CoreDisplay mode geometry. The AMD display engine never leaves the QHD timing.
// No kernel dependencies so the exact same filter runs on generated host images.
#pragma once
#include <stdint.h>
#include <stddef.h>

namespace phxhidpi {
constexpr uint32_t width = 2560, height = 1440;
struct Mode {
    uint32_t id, w, h; // 2x backing pixels, not points
    constexpr uint32_t pitch() const { return (4 * w + 255u) & ~255u; }
    constexpr uint32_t bytes() const { return (pitch() * h + 4095u) & ~4095u; }
};
// Native id 1 supplies both 2560x1440 at 1x and 1280x720 at 2x.
// Distinct ids keep saved selections independent of the old 1080p table.
inline constexpr Mode modes[] = {{1,width,height},{0x7101,3414,1920},{0x7102,3840,2160},
                          {0x7103,4096,2304},{0x7104,4608,2592}};
constexpr unsigned count = sizeof(modes) / sizeof(modes[0]);
constexpr uint32_t capacity = modes[count-1].bytes();
constexpr const Mode *lookup(uint32_t id) {
    for (const Mode &m : modes) if (m.id == id) return &m;
    return nullptr;
}
constexpr bool fits(uint32_t w, uint32_t h, uint32_t pitch, uint64_t length) {
    return w && h && !(pitch & 3) && pitch >= 4ull*w && length >= (uint64_t)pitch * h;
}
// initFramebufferResource needs a desktop-sized allocation. The present
// request always asks for the physical QHD target instead.
constexpr uint32_t desktopRequest = 0x48445251u;
constexpr uint32_t tag = 0x48440000u;
constexpr const Mode *source(uint32_t flags, unsigned head, uint32_t sw, uint32_t sh,
                             uint32_t dw, uint32_t dh) {
    if (head || (flags & 0xffff0000u) != tag || dw != width || dh != height) return nullptr;
    const Mode *m = lookup(flags & 0xffffu);
    return m && m->id != 1 && sw == m->w && sh == m->h ? m : nullptr;
}
// Sample at pixel centers. All the offered scales are reductions in [1,2).
// Two adjacent destinations span at most four source pixels, even at 3414.
struct Tap { uint32_t i, fraction; };
constexpr Tap tap(unsigned x, unsigned in, unsigned out) {
    const unsigned n = (2*x+1)*in-out;
    return {n/(2*out), ((n%(2*out))*64)/(2*out)};
}
struct alignas(16) Pair {
    uint8_t shuffle[16], weights[16];
    uint32_t offset;
};
struct Plan {
    uint32_t id;
    Pair pairs[width/2];
    Tap rows[height];
    void init(const Mode &m) {
        id = m.id;
        for (unsigned j=0; j<width/2; ++j) {
            Pair &p = pairs[j];
            const Tap a = tap(j*2,m.w,width), b = tap(j*2+1,m.w,width);
            const unsigned base = a.i < m.w-4 ? a.i : m.w-4;
            p.offset = 4*base;
            for (unsigned i=0; i<16; ++i) {
                const Tap t = i<8 ? a : b;
                p.shuffle[i] = (uint8_t)((t.i-base+(i&1))*4+(i%8)/2);
                p.weights[i] = (uint8_t)((i&1) ? t.fraction : 64-t.fraction);
            }
        }
        for (unsigned y=0; y<height; ++y) rows[y] = tap(y,m.h,height);
    }
};
} // namespace phxhidpi
