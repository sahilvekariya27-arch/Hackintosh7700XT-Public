// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#pragma once

// Called only on first presentation. No saved pixels, timer or allocation.
// Outside the initial QHD boot handoff, present every frame normally.
namespace phxbootframe {
// The cursor window can appear before the login background. The 1x
// system arrow over black occupied 11 x 18 pixels on this QHD display.
// Require a narrow, upper-left tip, a wider body and a connected run
// of rows. Reject colour and any stray visible content anywhere else.
// The caller has already checked the prefix and the surface dimensions.
inline bool loneArrow(const volatile uint32_t *src, unsigned start) {
    unsigned x0 = 2560, x1 = 0, y0 = 1440, y1 = 0;
    unsigned tip0 = 2560, tip1 = 0, n = 0, bright = 0;
    for (unsigned i = start; i < 2560u * 1440u; ++i) {
        const unsigned rgb = src[i] & 0xffffffu;
        if (!rgb) continue;
        const unsigned gray = rgb & 255u;
        if (rgb != gray * 0x010101u || ++n > 160) return false;
        if (gray > 160) ++bright;
        const unsigned x = i % 2560, y = i / 2560;
        if (n == 1) y0 = y;
        else if (y > y1 + 1) return false;
        y1 = y;
        if (x < x0) x0 = x;
        if (x > x1) x1 = x;
        if (x1 - x0 >= 14 || y1 - y0 >= 21) return false;
        if (y < y0 + 4) {
            if (x < tip0) tip0 = x;
            if (x > tip1) tip1 = x;
        }
    }
    return n >= 40 && bright >= 16 && bright < n && x1 - x0 >= 8 && y1 - y0 >= 15 &&
           tip0 - x0 <= 2 && tip1 - tip0 < 7 && tip1 + 3 <= x1;
}

struct Gate {
    enum : unsigned { Off, Checking, Ready, Closed };
    unsigned phase;
    unsigned held;
    bool heldArrow;
    uint64_t armedMs, firstMs;

    bool change(unsigned from, unsigned to) {
        return __atomic_compare_exchange_n(&phase, &from, to, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
    }
    unsigned status() const { return __atomic_load_n(&phase, __ATOMIC_ACQUIRE); }
    void close() { __atomic_store_n(&phase, Closed, __ATOMIC_RELEASE); }

    bool arm(uint64_t now) {
        if (now == 0 || now >= 40000 || !change(Off, Checking)) return false;
        armedMs = now;
        return change(Checking, Ready);
    }

    // Reserve at the start of a transaction. An earlier, concurrent or
    // unsupported transaction ends the test, even on an early return.
    bool begin() {
        if (status() == Closed) return false;
        if (change(Ready, Checking)) return true;
        close();
        return false;
    }

    // Only the owner of a successful begin() may call this. Source is the
    // already validated, CPU-mapped IOSurface. Never read back display VRAM.
    bool hold(uint64_t now, const volatile uint32_t *src, unsigned width,
              unsigned height, unsigned pitch, bool eligible) {
        if (!eligible || !src || width != 2560 || height != 1440 || pitch != 10240 ||
            now - armedMs >= 6000 || (held && now - firstMs >= 1600)) {
            close();
            return false;
        }
        // The 8x8 diagnostic grid misses small elements. After consecutive
        // clears, allow just one early cursor-only frame, then retire even
        // if the next frame is black. No delay or retry on uncertainty.
        for (unsigned i = 0; i < 2560u * 1440u; i += 4) {
            if ((src[i] | src[i + 1] | src[i + 2] | src[i + 3]) & 0x00ffffffu) {
                if (held >= 2 && held <= 4 && now - firstMs < 450 && loneArrow(src, i)) {
                    heldArrow = true;
                    return change(Checking, Closed);
                }
                close();
                return false;
            }
        }
        if (!held) firstMs = now;
        return change(Checking, ++held == 8 ? Closed : Ready);
    }
};
} // namespace phxbootframe
