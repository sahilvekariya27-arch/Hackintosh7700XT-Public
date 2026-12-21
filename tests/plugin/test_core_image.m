// Build with xcrun clang -O2 -fobjc-arc -Wno-deprecated-declarations \
//   tests/plugin/test_core_image.m -framework Foundation -framework CoreImage \
//   -framework CoreGraphics -framework Metal -o /tmp/test_core_image
// Run with CI_USE_MTL_DAG_FOR_CIKL_SRC=1 /tmp/test_core_image /absolute/path/to/NVMTLDriver
#import <CoreImage/CoreImage.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <string.h>

#define CHECK(test) do { if (!(test)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #test); return 1; } } while (0)

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2 && dlopen(argv[1], RTLD_NOW | RTLD_LOCAL));
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        CHECK(device && !strcmp(class_getImageName([device class]), argv[1]));
        // On Tahoe these libraries have no direct compute or render entries.
        // Both Metal loading methods should still expose their filter names.
        NSBundle *coreImage = [NSBundle bundleForClass:CIContext.class];
        for (NSString *name in @[@"CIPortraitBlurStitchableV3", @"ci_filters_stitchable"]) {
            NSURL *url = [coreImage URLForResource:name withExtension:@"metallib"];
            if (!url) continue;
            id<MTLLibrary> file = [device newLibraryWithFile:url.path error:NULL];
            id<MTLLibrary> library = [device newLibraryWithURL:url error:NULL];
            CHECK(file && library && file.functionNames.count);
            CHECK([[NSSet setWithArray:file.functionNames] isEqual:[NSSet setWithArray:library.functionNames]]);
        }
        CIContext *context = [CIContext contextWithMTLDevice:device];
        CHECK(context);
        // The alpha filter used to crash while Core Image built its reflection.
        // Also permute channels to distinguish a rendered image from a passthrough.
        CIColorKernel *clamp = [CIColorKernel kernelWithString:
            @"kernel vec4 clampAlpha(__sample s) { return vec4(s.rgb, clamp(s.a, 0.0, 1.0)); }"];
        CIColorKernel *swap = [CIColorKernel kernelWithString:
            @"kernel vec4 swapRB(__sample s) { return s.bgra; }"];
        CHECK(clamp && swap);
        CGRect bounds = CGRectMake(0, 0, 32, 32);
        CIImage *red = [CIImage imageWithColor:[CIColor colorWithRed:1 green:0 blue:0 alpha:1]];
        CIImage *blue = [CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:1 alpha:1]];
        CIImage *left = [red imageByCroppingToRect:CGRectMake(0, 0, 16, 32)];
        CIImage *input = [left imageByCompositingOverImage:[blue imageByCroppingToRect:bounds]];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CHECK(space);
        unsigned matches = 0;
        for (CIColorKernel *kernel in @[clamp, swap]) {
            CIImage *result = [kernel applyWithExtent:bounds arguments:@[input]];
            CHECK(result);
            unsigned char pixels[32 * 32][4] = {0};
            [context render:result toBitmap:pixels rowBytes:32 * 4 bounds:bounds format:kCIFormatRGBA8 colorSpace:space];
            for (unsigned i = 0; i < 32 * 32; i++) {
                BOOL expectRed = (i % 32 < 16) == (kernel == clamp);
                matches += pixels[i][0] == (expectRed ? 255 : 0) && pixels[i][1] == 0 &&
                           pixels[i][2] == (expectRed ? 0 : 255) && pixels[i][3] == 255;
            }
        }
        CGColorSpaceRelease(space);
        CHECK(matches == 2048);
        puts("PASS Core Image alpha clamp and red/blue swap, 2048 pixels");
    }
}
