// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Optional Tahoe integration test. Run in a fresh process for each size.
// xcrun clang -O2 -fobjc-arc tests/plugin/test_icon_order.m -framework AppKit \
//   -framework Metal -o /tmp/test_icon_order
// /tmp/test_icon_order /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver 128
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>

// Exercise the compositor directly so that a Dock thumbnail cannot mask a
// bad draw. Only read the applications' resources. Neither app is started.
@interface NSObject (IconOrderTest)
+ (id)_iconForURL:(NSURL *)url;
- (id)initWithSize:(NSSize)size scale:(double)scale;
- (id)makeResourceProvider;
- (void)configureProviderFromDescriptor:(id)descriptor;
- (void)resolveIconResource;
+ (id)factoryWithDescriptor:(id)descriptor resourceProvider:(id)provider;
- (id)recipe;
- (id)initWithRecipe:(id)recipe resourceProvider:(id)provider;
- (void)addElement:(id)element;
- (id)imageForSize:(CGSize)size scale:(double)scale;
- (CGImageRef)CGImage;
@end

static NSData *drawIcon(NSString *path, unsigned side) {
    @autoreleasepool {
        CGSize size = CGSizeMake(side, side);
        id icon = [NSClassFromString(@"ISIconFactory") _iconForURL:[NSURL fileURLWithPath:path]];
        id desc = [[NSClassFromString(@"ISImageDescriptor") alloc] initWithSize:size scale:1];
        id provider = [icon makeResourceProvider];
        [provider configureProviderFromDescriptor:desc];
        [provider resolveIconResource];
        id factory = [NSClassFromString(@"ISRecipeFactory") factoryWithDescriptor:desc resourceProvider:provider];
        id element = [[NSClassFromString(@"ISCompositorElement") alloc] initWithRecipe:[factory recipe] resourceProvider:provider];
        id compositor = [NSClassFromString(@"ISCompositor") new];
        [compositor addElement:element];
        __attribute__((objc_precise_lifetime)) id image = [compositor imageForSize:size scale:1];
        CGImageRef cg = [image CGImage];
        if (!cg || CGImageGetWidth(cg) != side || CGImageGetHeight(cg) != side) return nil;
        NSMutableData *data = [NSMutableData dataWithLength:side * side * 4];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(data.mutableBytes, side, side, 8, side * 4, space,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if (!ctx) return nil;
        CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), cg);
        CGContextRelease(ctx);
        const uint8_t *rgba = data.bytes;
        unsigned visible = 0;
        for (unsigned i = 0; i < side * side; ++i) visible += rgba[4 * i + 3] > 100;
        return visible > side * side / 4 ? data : nil;
    }
}

static int exercise(NSString *driver, int size, NSString *dir) {
    setprogname("iconservicesagent");
    setenv("NVMTL_ENABLE", "1", 1);
    setenv("NVMTL_LOG_PATH", [dir stringByAppendingPathComponent:@"test.log"].fileSystemRepresentation, 1);
    setenv("NVMTL_AIRCACHE", [dir stringByAppendingPathComponent:@"aircache"].fileSystemRepresentation, 1);
    setenv("MESA_SHADER_CACHE_DIR", [dir stringByAppendingPathComponent:@"mesa"].fileSystemRepresentation, 1);
    // IconServices always enumerates the installed device. Refuse a
    // staged path before registering any duplicate Objective-C classes.
    if (![driver isEqualToString:@"/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"]) {
        fprintf(stderr, "IconServices requires the installed plugin. Staged path refused.\n");
        return 2;
    }
    for (NSString *name in @[@"IconFoundation", @"IconRendering", @"IconServices"]) {
        NSString *path = [NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", name, name];
        if (!dlopen(path.fileSystemRepresentation, RTLD_LAZY | RTLD_LOCAL)) return 2;
    }
    NSString *target = @"/System/Applications/FindMy.app";
    NSData *first = drawIcon(target, size);
    NSData *other = drawIcon(@"/System/Applications/Dictionary.app", size);
    NSData *last = drawIcon(target, size);
    const char *active = class_getImageName([MTLCreateSystemDefaultDevice() class]);
    if (!active || ![[@(active) stringByResolvingSymlinksInPath] isEqual:driver.stringByResolvingSymlinksInPath] ||
        !first || !other || !last || [first isEqual:other]) {
        fprintf(stderr, "FAIL incorrect driver or missing icon pixels\n");
        return 2;
    }
    if (![first isEqual:last]) {
        fprintf(stderr, "FAIL %d px icon depends on the preceding draw\n", size);
        return 1;
    }
    printf("PASS %d px icon unchanged after a different icon\n", size);
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int size = argc == 3 ? atoi(argv[2]) : 0;
        if (size != 32 && size != 64 && size != 128) return 2;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]) return 2;
        @try { return exercise(@(argv[1]), size, dir); }
        @finally { [fm removeItemAtPath:dir error:NULL]; }
    }
}
