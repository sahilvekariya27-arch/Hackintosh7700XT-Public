// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Offscreen probes that already loaded a private plugin must not ask
// Metal to enumerate the system plugin and register a second class set.
#pragma once
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@protocol RXProbeDeviceInit
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end

static int rx_only_image(const char *expected) {
    unsigned count = 0;
    for (uint32_t i=0; i<_dyld_image_count(); ++i) {
        const char *path = _dyld_get_image_name(i);
        if (!path || !strstr(path, "/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver")) continue;
        if (strcmp(path, expected)) return 0;
        ++count;
    }
    return count == 1;
}

// expected points into argv and remains valid for the process lifetime.
static id<MTLDevice> rx_private_device(const char *expected) {
    Class cls = NSClassFromString(@"NVMTLDevice");
    const char *owner = cls ? class_getImageName(cls) : NULL;
    if (!owner || strcmp(owner,expected) || !rx_only_image(expected)) return nil;
    io_service_t port = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (!port) return nil;
    id<RXProbeDeviceInit> obj = [cls alloc];
    id<MTLDevice> device = (id)[obj initWithAcceleratorPort:port];
    IOObjectRelease(port);
    if (!device || !rx_only_image(expected) || atexit_b(^{
        if (!rx_only_image(expected)) _exit(31);
    })) return nil;
    return device;
}
