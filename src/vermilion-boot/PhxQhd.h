// SPDX-License-Identifier: MIT
// Primary HDMI on Navi 32. A single, fixed EDID pair. Only during the
// pre-claim window, with exclusive ownership of display and DDC.
// No register, timing or command comes from an external file.
#pragma once
#include "PhxDdc.h"
#include "PhxDmub.h"

namespace phxqhd {

enum Request { Off, Survey, Trial, Desktop, Rgb100, Rgb100Audio };
// The existing phxfb-squat request is consumed and synced by the
// squatter. Ordinary '1', malformed input or an old kext mean no switch.
inline Request request(const void *data, unsigned size) {
    const char *s = static_cast<const char *>(data);
    if (!s) return Off;
    static const char *const names[] = {"", "qhd-survey", "qhd-trial", "qhd-desktop", "qhd-rgb", "qhd-rgb-audio"};
    for (unsigned i = Survey; i <= Rgb100Audio; ++i) {
        unsigned j = 0;
        while (j < size && names[i][j] && s[j] == names[i][j]) ++j;
        if (j == size && !names[i][j]) return static_cast<Request>(i);
    }
    return Off;
}
enum Result { Refused, Surveyed, Returned60, Active100, FellBack, Lost };
struct Report {
    Result result = Refused;
    const char *reason = "preflight";
    const char *restore = "-";
    uint32_t low = 0, high = 0, back = 0;
    uint32_t mismatch = 0, observed = 0;
    uint32_t missingCounters = 0;
    const char *lastLinkFailure = "-";
};

// No counter validity bit means "unavailable" (scdcErrCount == -1).
// The Lenovo can report this for all three channels on a locked link.
// A missing count says nothing about actual errors. Require a second
// independent lock/configuration sample in that case.
inline const char *checkLink(const phxddc::ScdcStatus &s, bool high, uint32_t &missing) {
    missing = 0;
    if (s.sinkVersion != 1) return "version";
    if (s.tmdsConfig != (high ? 3 : 0)) return "TMDS";
    if ((s.scrambler & 1) != static_cast<unsigned>(high)) return "scrambler";
    if (!phxddc::scdcLocked(s)) return "unlocked";
    for (unsigned i = 0; i < 3; ++i) {
        const int count = phxddc::scdcErrCount(s, i);
        if (count > 0) return "character-errors";
        if (count < 0) missing |= 1u << i;
    }
    return nullptr;
}

// The first twelve bytes encode pixel clock, active, blank, porches and
// pulse widths. The last byte also fixes polarity and progressive scan.
inline bool timing(const uint8_t *p, bool high) {
    static const uint8_t dtd[][12] = {
        {0x56,0x5e,0,0xa0,0xa0,0xa0,0x29,0x50,0x30,0x20,0x35,0},
        {0x5a,0xa0,0,0xa0,0xa0,0xa0,0x46,0x50,0x30,0x20,0x35,0}
    };
    for (unsigned i = 0; i < 12; ++i) if (p[i] != dtd[high][i]) return false;
    return p[15] == 0 && p[16] == 0 && p[17] == 0x1a;
}
inline bool monitor(const uint8_t *p, unsigned len, bool needFullRgb = false) {
    static const uint8_t id[] = {0,255,255,255,255,255,255,0,0x30,0xae,0xbf,0x67};
    if (!p || len != 256 || p[126] != 1 || !phxddc::blockOk(p) || !phxddc::blockOk(p+128)) return false;
    for (unsigned i = 0; i < sizeof id; ++i) if (p[i] != id[i]) return false;
    if (!timing(p+54, false)) return false;
    const uint8_t *x = p+128;
    if (x[0] != 2 || x[1] != 3 || x[2] < 4 || x[2] > 109) return false;
    bool scdc = false, rgbSelectable = false;
    for (unsigned i = 4; i < x[2];) {
        const unsigned n = x[i] & 31;
        if (i+1+n > x[2]) return false;
        // CTA Video Capability Data Block, selectable RGB quantization.
        if (x[i] == 0xe2 && x[i+1] == 0 && (x[i+2] & 0x40)) rgbSelectable = true;
        // HDMI Forum VSDB with SCDC and >= 415 MHz max TMDS.
        if ((x[i] >> 5) == 3 && n >= 7 && x[i+1] == 0xd8 && x[i+2] == 0x5d && x[i+3] == 0xc4 &&
            x[i+4] == 1 && x[i+5] >= 83 && (x[i+6] & 0x80)) scdc = true;
        i += n+1;
    }
    if (needFullRgb && !rgbSelectable) return false;
    for (unsigned i = x[2]; scdc && i+18 <= 127 && (x[i] || x[i+1]); i += 18)
        if (timing(x+i, true)) return true;
    return false;
}

// Same atom commands as the HDMI secondary plan, restricted to DIG3,
// four lanes, PLL3 and CRTC0. Keep the general DMUB allow-list unchanged.
enum Cmd { Ping, Disable, PllOff, Clock60, Clock100, Stream60, Stream100, Enable60, Enable100, Count };
static constexpr uint32_t kCmd[Count][phxdmub::kCmdDw] = {
    {0x0c000006},
    {0x3c000180, 0x00030003, 0, 0xf60c0001},
    {0x10000280, 0, 0x010f0017, 255},
    {0x10000280, 2415000, 0x00032017, 0}, // units of 100 Hz
    {0x10000280, 4105000, 0x00032017, 0},
    {0x0c000080, 0x04030f03, 24150},      // units of 10 kHz
    {0x0c000080, 0x04030f03, 41050},
    {0x3c000180, 0x04030103, 24150, 0xf6000001},
    {0x3c000180, 0x04030103, 41050, 0xf6000001}
};
inline bool exact(const uint32_t *cmd, const void *ctx, const char **why) {
    const unsigned n = ctx ? *static_cast<const Cmd *>(ctx) : Count;
    if (cmd && n < Count) {
        unsigned i = 0;
        while (i < phxdmub::kCmdDw && cmd[i] == kCmd[n][i]) ++i;
        if (i == phxdmub::kCmdDw) return true;
    }
    if (why) *why = "QHD command mismatch";
    return false;
}

// 2720 x 1510 totals. Only the vertical timing changes. Fixed refresh,
// V_TOTAL_MIN/MAX selectors remain off as on the Mac firmware framebuffer.
// The DLG geometry fields are from the two identical 410.5 MHz captures.
// Keep linear surface, pitch, VM, DCC, memory delivery and audio untouched.
struct Field { uint32_t reg, mask, value; };
static constexpr Field kTiming[] = {
    {0x4fef, 0x7fff, 1509}, {0x4ff6, 0x7fff7fff, 0x004305e3},
    {0x5046, 0x3ff, 69}, {0x5047, 0x03ffffff, 0x00f702a8}, {0x5048, 0xffff, 328},
    {0x39ee, 0x7fff7fff, 0x05e30001}, {0x41d0, 0x3fff3fff, 0x004305e3},
    {0x3b03, 0x7fff1fff, 0x0043000d}, {0x3b04, 0x3ffff, 0x1790},
    {0x3b05, 0x1fffff, 0x14b4d}, {0x3b1c, 0x1fffff, 0xf973}
};
static constexpr unsigned kFields = sizeof kTiming / sizeof kTiming[0];

// AVI v2. RGB, active picture 16:9, full range, no pixel repetition.
// QHD 100 is a detailed timing without a CTA VIC. Same packet layout as
// the non-CEA DIG3 HDMI plan in phx_s2_plan_1080p165.inc. Slot zero is
// used only if the firmware left it disabled.
static constexpr uint32_t kAvi[] = {0x000d0282, 0x0828102f, 0, 0, 0, 0, 0, 0, 0};
static constexpr Field kPacket[] = {
    {0x5867, 0x1000, 0x1000},  // HDMI_DB_DISABLE
    {0x5858, 0x0031, 0x0031},  // NULL and continuous general control
    {0x585f, 0xffff, 2},       // generic slot 0, line 2
    {0x585b, 0x0003, 3}        // slot 0 continuous send, enabled last
};
static constexpr unsigned kPacketFields = sizeof kPacket / sizeof kPacket[0];
struct Env {
    phxdmub::Io io;
    uint64_t vramBytes;
    phxdmub::St *dmub;
    uint64_t (*nowUs)(void *);
    bool (*clocks)(void *);
    int (*readSink)(void *, phxddc::ScdcStatus *);
    bool (*config)(void *, bool);
};

struct Switch {
    const Env &e;
    Report &r;
    uint32_t saved[kFields];
    uint32_t fe, hdmi;
    bool rgb = false, packetTouched = false;
    uint32_t packetSaved[kPacketFields]{};
    uint32_t rd(uint32_t reg) const { return e.io.rd(e.io.c, reg); }
    void delay(uint32_t us) const { e.io.delayUs(e.io.c, us); }
    bool sink(bool high) {
        for (unsigned sample = 0; sample < 2; ++sample) {
            phxddc::ScdcStatus s{};
            if (e.readSink(e.io.c, &s) != phxddc::kOk) {
                r.lastLinkFailure = "SCDC-read";
                return false;
            }
            uint32_t missing;
            if (const char *err = checkLink(s, high, missing)) {
                r.lastLinkFailure = err;
                return false;
            }
            r.missingCounters |= missing;
            if (!missing || sample == 1) return true;
            delay(50000);
        }
        return false;
    }
    void set(uint32_t reg, uint32_t mask, uint32_t val) const {
        e.io.wr(e.io.c, reg, (rd(reg) & ~mask) | (val & mask));
    }
    bool wait(uint32_t reg, uint32_t mask, uint32_t val, uint32_t us) const {
        const uint64_t start = e.nowUs(e.io.c);
        do {
            if ((rd(reg) & mask) == val) return true;
            delay(50);
        } while (e.nowUs(e.io.c) - start < us);
        return false;
    }
    bool send(Cmd n) const {
        const char *why = nullptr;
        return phxdmub::submitWith(e.io, *e.dmub, e.vramBytes, kCmd[n], exact, &n, &why) == phxdmub::kOk;
    }
    bool single() const {
        for (unsigned i = 0; i < 5; ++i)
            if (i != 3 && (rd(phxddc::kDig0BeEnCntl + phxddc::kDigStride*i) & 1)) return false;
        return !(rd(0x5081) & 0x10001) && !(rd(0x5101) & 0x10001) && !(rd(0x5181) & 0x10001) &&
               (rd(0x53d4) & 2) && (rd(0x584b) & 7) == 0 && (rd(0x5871) & 0x70077f00) == 0x30800;
    }
    bool clean() const {
        return !(rd(0x3ab3) & 0x70000001) && !(rd(0x4f8a) & 0x2400) &&
               (rd(0x5851) & 0x3000007f) == 0x1d;
    }
    bool packetReady() {
        // No other stream may own this slot. Do not change bit depth,
        // color conversion, audio or the other generic packet slots.
        if ((rd(0x584b) & 0xd0000000) || (rd(0x585e) & 1) ||
            (rd(0x585b) & 3) || (rd(0x5867) & 0x100)) return false;
        for (unsigned i = 0; i < kPacketFields; ++i) {
            packetSaved[i] = rd(kPacket[i].reg);
            if (packetSaved[i] == 0xffffffff) return false;
        }
        return true;
    }
    bool packetMatches(bool high) const {
        for (unsigned i = 0; i < kPacketFields; ++i) {
            const auto &f = kPacket[i];
            if ((rd(f.reg) ^ (high ? f.value : packetSaved[i])) & f.mask) return false;
        }
        return !(rd(0x584b) & 0xd0000000) && !(rd(0x585e) & 1);
    }
    bool videoPacket(bool high) {
        if (!high) {
            // Disable the slot first. The old slot was unused.
            if (packetTouched) for (unsigned i = kPacketFields; i-- > 0;) {
                const auto &f = kPacket[i];
                set(f.reg, f.mask, packetSaved[i]);
            }
            return true;
        }
        if ((rd(0x585b) & 3) || !wait(0x582c, 3, 0, 2000)) return false;
        packetTouched = true;
        set(0x5867, 0x1000, 0x1000);
        set(0x5858, 0x31, 0x31);
        const uint32_t index = rd(0x5828) & 0xff;
        e.io.wr(e.io.c, 0x582c, 0x10); // clear stale VPG conflict
        set(0x5828, 0xff, 0);
        for (uint32_t word : kAvi) e.io.wr(e.io.c, 0x5829, word);
        set(0x5828, 0xff, index);
        if (rd(0x582c) & 2) return false;
        e.io.wr(e.io.c, 0x582b, 1); // immediate update of slot zero only
        set(0x585f, 0xffff, 2);
        set(0x585b, 3, 3);
        return true;
    }
    // Time actual OTG edges, including wraps. Do not infer Hz from totals.
    bool measure(bool high, uint32_t &mhz) const {
        const uint64_t begin = e.nowUs(e.io.c);
        const uint32_t initial = rd(0x500c) & 0xffffff;
        uint32_t first = initial;
        uint64_t start = begin;
        do {
            delay(1000);
            const uint32_t frame = rd(0x500c) & 0xffffff;
            const uint64_t now = e.nowUs(e.io.c);
            if (first == initial) {
                if (frame != initial) { first = frame; start = now; }
                continue;
            }
            const uint32_t frames = (frame-first) & 0xffffff;
            if (frames < 30) continue;
            if (frames > 36 || now <= start) return false;
            mhz = static_cast<uint32_t>(frames*1000000000ull/(now-start));
            return high ? (mhz >= 99000 && mhz <= 101000) : (mhz >= 59000 && mhz <= 61000);
        } while (e.nowUs(e.io.c)-begin < 750000);
        return false;
    }
    bool preflight() {
        phxdmub::Ring ring{};
        if (e.dmub->dead || rd(phxdmub::kScratch1) != 0x07008748 || !(rd(phxdmub::kCntl) & 0x10000) ||
            !phxdmub::ringGeometry(e.io, e.vramBytes, &ring, nullptr) || ring.size != 8192 ||
            ring.rptr != ring.wptr || ring.wptr >= ring.size || ring.wptr % 64) {
            r.reason = "display firmware or ring"; return false;
        }
        static constexpr Field base[] = {
            {0x5001,0x10001,0x10001}, {0x504a,0x101,0}, {0x4d14,1,0},
            {0x4fea,0x7fff,2719}, {0x4feb,0x7fff7fff,0x00700a70}, {0x4fec,0x7fff7fff,0x200000},
            {0x4fed,1,0}, {0x4fef,0x7fff,1480}, {0x4ff3,3,0}, {0x4ff6,0x7fff7fff,0x002605c6},
            {0x4ff7,0x7fff7fff,0x50000}, {0x4ff8,1,1}, {0x39ee,0xffff7fff,0x85c60000},
            {0x3aa7,0xffffffff,0x80}, {0x3ada,3,0}, {0x3ab3,0x70000001,0}, {0x4f8a,0x2000,0},
            {0x103,0x1ff,0x103}, {0x140,0x333b,0}, {0x163,0x701,0x301}, {0x176,1,0},
            {0x584b,0xd117f177,0x01000000}, {0x584e,0x1f,0x1f}, {0x5872,0x101,0x101},
            {0x5854,0x313f021f,0x10011}, {0x5851,0x3000007f,0x1d}, {0x39bc,3,2}
        };
        if (!single()) { r.reason = "not single primary HDMI"; return false; }
        for (const auto &f : base) {
            const uint32_t v = rd(f.reg);
            if ((v & f.mask) == f.value) continue;
            r.mismatch = f.reg; r.observed = v;
            r.reason = "unexpected 60 Hz layout"; return false;
        }
        if (!measure(false, r.low)) { r.reason = "60 Hz frame rate"; return false; }
        if (!sink(false)) { r.reason = "60 Hz link"; return false; }
        for (unsigned i = 0; i < kFields; ++i) {
            saved[i] = rd(kTiming[i].reg);
            if (saved[i] == 0xffffffff) { r.reason = "unreadable timing field"; return false; }
        }
        fe = rd(0x584b); hdmi = rd(0x5854);
        return true;
    }
    bool frequencies() const {
        const uint32_t v = rd(0x124);  // DISPCLK and DPPCLK, read only
        const unsigned disp = v & 127, live = (v >> 8) & 127, dpp = (v >> 24) & 127;
        return live == disp && disp && dpp && disp <= 0x29 && dpp <= 0x29 && !(rd(0x176) & 1);
    }
    bool fifo() const {
        // Reset only the DIG3 resync FIFO. Error bits are W1C.
        const uint32_t errors = rd(0x5851) & 0x30000000;
        if (errors) set(0x5851, 0x30000000, errors);
        set(0x5851, 0x3000007f, 0x1f);
        const bool ack = wait(0x5851, 0x100000, 0x100000, 50000);
        set(0x5851, 0x3000007f, 0x1d);
        return ack && wait(0x5851, 0x100000, 0, 50000);
    }
    const char *change(bool high, uint32_t &mhz) {
        // The frame dimensions and HUBP address do not change. Keep
        // the plane blank until the timing generator is running again.
        set(0x3ab3, 0xf0000001, 1);
        if (!wait(0x3ab3, 3, 3, 50000)) return "HUBP blank";
        set(0x5871, 0x800, 0);
        if (!send(Disable)) return "PHY off";
        set(0x5001, 1, 0);
        if (!wait(0x5001, 0x10000, 0, 200000)) return "OTG stop";
        set(0x39ee, 0x80000000, 0);
        if (!wait(0x5045, 0x10000, 0, 100000)) return "OTG busy";
        if (!send(PllOff) || !send(high ? Clock100 : Clock60)) return "PLL3";
        set(0x103, 0x131, 0x103);
        for (unsigned i = 0; i < kFields; ++i) {
            const Field &f = kTiming[i];
            set(f.reg, f.mask, high ? f.value : saved[i]);
        }
        set(0x39ee, 0x80000000, 0x80000000);
        set(0x5001, 1, 1);
        if (!wait(0x5001, 0x10000, 0x10000, 100000)) return "OTG start";
        set(0x584b, 0x100, high ? 0x100 : fe);
        if (!send(high ? Stream100 : Stream60)) return "DIG3 stream";
        set(0x5854, 0x313f021f, high ? 0x1001f : hdmi);
        if (rgb && !videoPacket(high)) return "AVI update";
        if (!e.config(e.io.c, high)) return "SCDC config";
        set(0x5871, 0x800, 0x800);
        // As in the DIG3 plan, prime while disabled. RESET_DONE is
        // polled only after PHY enable when the symbol clock is present.
        set(0x5851, 0x300001ff, 0x1c);
        set(0x5851, 0x300001ff, 0x1e);
        set(0x5851, 0x300001ff, 0x1c);
        set(0x5851, 0x300001ff, 0x1d);
        if (!send(high ? Enable100 : Enable60)) return "PHY enable";
        set(0x5871, 0x800, 0);
        set(0x5871, 0x800, 0x800);
        if (!fifo()) return "DIG3 resync";
        set(0x3ab3, 0xf0000001, 0);
        delay(100000);
        if (rgb && !packetMatches(high)) return "AVI readback";
        for (unsigned i = 0; i < kFields; ++i) {
            const Field &f = kTiming[i];
            if ((rd(f.reg) ^ (high ? f.value : saved[i])) & f.mask) return "timing readback";
        }
        if (!single() || (rd(0x5872) & 0x101) != 0x101 || (rd(0x584e) & 31) != 31 ||
            (rd(0x5001) & 0x10001) != 0x10001 || (rd(0x4fea) & 0x7fff) != 2719 ||
            (rd(0x584b) & 0x01000107) != (high ? 0x01000100u : 0x01000000u) ||
            ((rd(0x5854) ^ (high ? 0x1001fu : hdmi)) & 0x313f021f)) return "HDMI readback";
        // Ignore only old sticky bits and the blanking interval. No
        // underflow is allowed during the actual measurement.
        if (rd(0x4f8a) & 0x2000) return "OPTC underflow";
        if (rd(0x4f8a) & 0x400) set(0x4f8a, 0x1400, 0x1000);
        if (rd(0x3ab3) & 0x70000000) {
            set(0x3ab3, 0xf0000000, 0x80000000);
            set(0x3ab3, 0xf0000000, 0);
        }
        if (!measure(high, mhz)) return "measured rate";
        // Allow the monitor time to acquire the new TMDS clock.
        for (unsigned i = 0; i < 20; ++i) {
            if (sink(high)) {
                if (!clean() || (high && !frequencies())) return "unstable scanout";
                return nullptr;
            }
            delay(50000);
        }
        return "HDMI lock or errors";
    }
    const char *highMode() {
        if (!single() || !frequencies()) return "primary path changed";
        const char *err = change(true, r.high);
        if (err) return err;
        delay(1000000);
        if (!measure(true, r.high) || !single() || !frequencies() || !clean() ||
            (rgb && !packetMatches(true)) || !sink(true))
            return "100 Hz did not hold";
        return nullptr;
    }
    bool restore() {
        r.back = 0;
        r.restore = e.dmub->dead ? "firmware timeout" : change(false, r.back);
        if (r.restore) { r.result = Lost; return false; }
        r.restore = "verified";
        return true;
    }
    void run(Request req) {
        if (req < Survey || req > Rgb100 || !preflight()) return;
        if (req == Survey) { r.result = Surveyed; r.reason = "matched"; return; }
        rgb = req == Rgb100;
        if (rgb && !packetReady()) { r.reason = "AVI slot or RGB layout"; return; }
        if (!send(Ping)) { r.reason = "DMUB ping"; return; }
        if ((!frequencies() && !e.clocks(e.io.c)) || !frequencies()) { r.reason = "display clocks"; return; }
        if (!preflight()) return;

        // Only the diagnostic requests rehearse the return to 60.
        // On a regular QHD boot do one transition and retain the saved
        // firmware timing for automatic fallback on a failed switch.
        if (!rgb) {
            const char *err = change(false, r.back);
            if (!err) err = highMode();
            r.reason = err ? err : "round trip";
            if (!restore()) return;
            if (err) { r.result = FellBack; return; }
            if (req == Trial) { r.result = Returned60; return; }
        }
        const char *err = highMode();
        if (!err) { r.result = Active100; r.reason = "measured"; return; }
        r.reason = err;
        if (restore()) r.result = FellBack;
    }
};

} // namespace phxqhd
