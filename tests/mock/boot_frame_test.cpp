// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Build with clang++ -std=c++17 -O2 tests/mock/boot_frame_test.cpp -o /tmp/boot_frame_test
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <vector>
#include "../../src/vermilion-accel/accel/phxbootframe.h"

using phxbootframe::Gate;
static std::vector<uint32_t> pixels(2560 * 1440, 0xff000000);
static bool submit(Gate &gate, uint64_t t) {
    return gate.begin() && gate.hold(t, pixels.data(), 2560, 1440, 10240, true);
}

int main() {
    Gate off{};
    assert(!submit(off, 26000) && !off.arm(26001));
    Gate late{};
    assert(!late.arm(40000));

    // Relative timestamps from four boots. Synthetic all-black surfaces
    // exercise the fully black case, which the 64-point logs cannot prove.
    unsigned traces[][4] = {{0,16,81,127}, {0,14,66,902}, {0,23,86,229}, {0,15,68,1185}};
    for (const auto &trace : traces) {
        Gate gate{};
        assert(gate.arm(26254));
        for (auto ms : trace) assert(submit(gate, 27180 + ms));
        assert(!gate.arm(28400));
        pixels.back() |= 1;
        assert(!submit(gate, 28500));
        pixels.back() = 0xff000000;
        assert(gate.held == 4 && !submit(gate, 28510) && !gate.arm(28511));
    }
    for (unsigned idx : {0u, 1u, 2u, 3u, 1280u + 720*2560, 2560u*1440 - 1}) {
        for (unsigned channel : {1u, 256u, 65536u}) {
            Gate gate{};
            assert(gate.arm(26000));
            pixels[idx] = channel;
            assert(!submit(gate, 27000));
            pixels[idx] = 0;
            assert(!submit(gate, 27001));
        }
    }
    Gate bounded{};
    assert(bounded.arm(12000));
    for (unsigned i=0; i<8; ++i) assert(submit(bounded, 13000 + i * 10));
    assert(!submit(bounded, 13080));
    Gate elapsed{};
    assert(elapsed.arm(20000) && submit(elapsed, 21000));
    assert(!submit(elapsed, 22600));
    Gate expired{};
    assert(expired.arm(20000) && !submit(expired, 26000));
    Gate reversed{};
    assert(reversed.arm(20000) && !submit(reversed, 19999));
    Gate race{};
    assert(race.arm(15000) && race.begin() && !race.begin());
    assert(!race.hold(15100, pixels.data(), 2560, 1440, 10240, true));
    Gate cancelled{};
    assert(cancelled.arm(15000));
    cancelled.close();
    assert(!submit(cancelled, 15001));
    for (int i = 0; i < 5; ++i) {
        Gate bad{};
        assert(bad.arm(25000) && bad.begin());
        assert(!bad.hold(25100, i == 0 ? nullptr : pixels.data(), i == 1 ? 1920 : 2560,
                         i == 2 ? 1080 : 1440, i == 3 ? 10244 : 10240, i != 4));
        assert(!submit(bad, 25200));
    }
    std::puts("PASS boot frame tests");
}
