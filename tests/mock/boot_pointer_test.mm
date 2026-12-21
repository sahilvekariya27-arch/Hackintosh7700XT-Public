// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Render the local AppKit cursor into private memory. No screen access.
#import <AppKit/AppKit.h>
#include <cassert>
#include <vector>
#include "../../src/vermilion-accel/accel/phxbootframe.h"

using phxbootframe::Gate;
static constexpr unsigned w = 2560, h = 1440;
using Image = std::vector<uint32_t>;
static bool submit(Gate &gate, uint64_t ms, const Image &frame) {
    return gate.begin() && gate.hold(ms, frame.data(), w, h, w * 4, true);
}

static void render(Image &frame, NSCursor *cursor, unsigned x, unsigned y, unsigned scale) {
    NSImage *image = cursor.image;
    NSRect rect = NSMakeRect(0, 0, image.size.width * scale, image.size.height * scale);
    CGImageRef source = [image CGImageForProposedRect:&rect context:nil hints:nil];
    assert(source);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(frame.data(), w, h, 8, w * 4, space,
        (uint32_t)kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
    assert(ctx);
    CGContextDrawImage(ctx, CGRectMake(x, y, rect.size.width, rect.size.height), source);
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        const Image clear(w * h, 0xff000000), visible(w * h, 0xff112233);
        // Frame arrival times relative to the first transaction of this boot.
        auto replay = [&](const Image &test, bool match, uint64_t at = 224) {
            Gate gate{};
            assert(gate.arm(26000));
            for (int offset : {0,14,71}) assert(submit(gate, 28000 + offset, clear));
            assert(submit(gate, 28000 + at, test) == match);
            assert(gate.held == 3 && gate.heldArrow == match);
            assert(!submit(gate, 28001 + at, clear));
            assert(!submit(gate, 29959, visible));
            assert(!gate.arm(31000));
        };
        Image frame;
        for (unsigned x : {0u, 1u, 2u, 3u, 1280u, 2528u}) {
            frame = clear;
            render(frame, NSCursor.arrowCursor, x, 720, 1);
            replay(frame, true);
            replay(frame, false, 450);
            frame.back() ^= 1;
            replay(frame, false);
        }
        frame = clear;
        render(frame, NSCursor.arrowCursor, 1280, 720, 1);
        Gate first{};
        assert(first.arm(26000) && !submit(first, 28000, frame));
        render(frame, NSCursor.arrowCursor, 1280, 680, 1);
        replay(frame, false);
        for (NSCursor *cursor in @[NSCursor.IBeamCursor, NSCursor.crosshairCursor]) {
            frame = clear;
            render(frame, cursor, 1280, 720, 1);
            replay(frame, false);
        }
        frame = clear;
        render(frame, NSCursor.arrowCursor, 1280, 720, 2);
        replay(frame, false);
        replay(visible, false);
        frame = clear;
        frame[32] = 0xff010101;
        replay(frame, false);
        for (unsigned y=0; y<18; ++y)
            for (unsigned x=0; x<11; ++x)
                frame[y*w + 32 + x] = (x+y)%2 ? 0xffffffff : 0xff777777;
        replay(frame, false);
        puts("PASS local 1x pointer, timing, first content, extra pixels, other cursors and visible frames");
    }
}
