// SPDX-License-Identifier: BSD-2-Clause
#pragma once

// The L27q-4A accepts stereo PCM. Keep mute independent of the saved level.
// Convert to gain before the one and only float -> PCM quantisation step.
namespace lenovo {
constexpr int full = 96, initial = 72;
constexpr int minDb = -3156528; // -48.1648 dB, IOFixed 16.16
constexpr char label[] = "Lenovo L27q-4A (HDMI)";

inline bool matches(unsigned controller, int pin, const unsigned char *edid, unsigned bytes) {
    return controller == 0xab301002 && pin == 9 && edid && bytes == 256 &&
        edid[8] == 0x30 && edid[9] == 0xae && edid[10] == 0xbf && edid[11] == 0x67;
}

class Volume {
    int level = initial;
    int muted = 0;
public:
    bool setLevel(int v) {
        if (v < 0 || v > full) return false;
        __atomic_store_n(&level, v, __ATOMIC_RELAXED);
        return true;
    }
    void setMute(bool v) { __atomic_store_n(&muted, int(v), __ATOMIC_RELAXED); }
    float gain() const {
        if (__atomic_load_n(&muted, __ATOMIC_RELAXED)) return 0;
        const int v = __atomic_load_n(&level, __ATOMIC_RELAXED);
        if (v <= 0 || v > full) return 0;
        // Twelve steps halve the amplitude. No math library on the audio thread.
        static constexpr float scale[] = {
            1.f, .94387431f, .89089872f, .84089642f, .79370053f, .74915354f,
            .70710678f, .66741993f, .62996052f, .59460356f, .56123102f, .52973155f
        };
        const unsigned down = static_cast<unsigned>(full - v);
        return scale[down % 12] / float(1u << (down / 12));
    }

    template<class Blit> void render(const float *src, short *dst, unsigned count, Blit blit) const {
        const float g = gain();
        if (!count) return;
        if (g == 1.f) { blit(src, dst, count); return; }
        if (g == 0.f) {
            for (unsigned i = 0; i < count; ++i) dst[i] = 0;
            return;
        }
        // Never modify Core Audio's shared mix buffer or allocate in the callback.
        alignas(16) float block[64];
        while (count) {
            const unsigned n = count < 64 ? count : 64;
            for (unsigned i = 0; i < n; ++i) block[i] = src[i] * g;
            blit(block, dst, n);
            src += n;
            dst += n;
            count -= n;
        }
    }
};
}
