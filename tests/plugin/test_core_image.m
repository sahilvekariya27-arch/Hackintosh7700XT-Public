// Build with xcrun clang -O2 -fobjc-arc -Wno-deprecated-declarations \
//   tests/plugin/test_core_image.m -framework Foundation -framework CoreImage \
//   -framework CoreGraphics -framework IOKit -framework Metal -o /tmp/test_core_image
// Run with CI_USE_MTL_DAG_FOR_CIKL_SRC=1 /tmp/test_core_image /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
#import <CoreImage/CoreImage.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <string.h>
#import <IOKit/IOKitLib.h>
#import <mach-o/dyld.h>
#include <unistd.h>

@protocol RXDeviceInit
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end

// Core Image can enumerate the installed Metal plugin on its own, even
// with an explicit queue. Never load a second set of the same classes.
static NSString *const installed = @"/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver";
static BOOL probeNamesSafe(NSString *path) {
    NSTask *nm = [[NSTask alloc] init];
    nm.executableURL = [NSURL fileURLWithPath:@"/usr/bin/nm"];
    nm.arguments = @[@"-gjU",path];
    NSPipe *out = [NSPipe pipe];
    nm.standardOutput = out;
    if (![nm launchAndReturnError:NULL]) return NO;
    NSData *data = [out.fileHandleForReading readDataToEndOfFile];
    [nm waitUntilExit];
    if (nm.terminationStatus != 0) return NO;
    NSString *names = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *symbol = @"_OBJC_CLASS_$_";
    BOOL found = NO;
    for (NSString *line in [names componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:symbol]) continue;
        NSString *name = [line substringFromIndex:symbol.length];
        if (![name hasPrefix:@"RXCIProbeNVMTL"] || NSClassFromString(name)) return NO;
        if ([name isEqualToString:@"RXCIProbeNVMTLDevice"]) found = YES;
    }
    return found;
}

static BOOL ownsClasses(const char *image, const char *prefix) {
    unsigned count = 0;
    const char **names = objc_copyClassNamesForImage(image, &count);
    BOOL ok = names && count;
    for (unsigned i=0; ok && i<count; ++i) {
        Class cls = objc_lookUpClass(names[i]);
        const char *owner = cls ? class_getImageName(cls) : NULL;
        if (!owner || strcmp(owner, image) || strncmp(names[i], prefix, strlen(prefix))) ok = NO;
    }
    free(names);
    return ok;
}

static BOOL ownsForwarder(NSString *name, const char *path) {
    Class c = NSClassFromString(name);
    Dl_info info = {0};
    return c && dladdr((const void *)class_getMethodImplementation(c,@selector(forwardInvocation:)), &info)
           && info.dli_fname && !strcmp(info.dli_fname,path);
}

static BOOL checkImages(const char *path, BOOL probe) {
    unsigned systemCount = 0, probeCount = 0;
    for (unsigned i=0; i<_dyld_image_count(); ++i) {
        const char *image = _dyld_get_image_name(i);
        if (!image) continue;
        if (!strcmp(image, installed.fileSystemRepresentation)) ++systemCount;
        else if (probe && !strcmp(image, path)) ++probeCount;
        else if (strstr(image, "/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver")) return NO;
    }
    return systemCount == 1 && probeCount == (probe ? 1 : 0) &&
           ownsClasses(installed.fileSystemRepresentation, "NVMTL") &&
           ownsForwarder(@"NVMTLTexture", installed.fileSystemRepresentation) &&
           (!probe || (ownsClasses(path,"RXCIProbeNVMTL") &&
                       ownsForwarder(@"RXCIProbeNVMTLTexture",path)));
}

#define CHECK(test) do { if (!(test)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #test); return 1; } } while (0)

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2 || (argc == 3 && !strcmp(argv[2],"--probe")));
        BOOL probe = argc == 3;
        NSString *path = @(argv[1]);
        CHECK(path.isAbsolutePath);
        if (probe) { CHECK(probeNamesSafe(path)); }
        else { CHECK([path isEqualToString:installed]); }
        alarm(30);
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        CHECK(device && !strcmp(class_getImageName(device.class), installed.fileSystemRepresentation));
        if (probe) {
            CHECK(dlopen(argv[1], RTLD_NOW | RTLD_LOCAL));
            io_service_t port = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
            CHECK(port);
            id<RXDeviceInit> alloc = [NSClassFromString(@"RXCIProbeNVMTLDevice") alloc];
            device = (id)[alloc initWithAcceleratorPort:port];
            IOObjectRelease(port);
        }
        CHECK(device && !strcmp(class_getImageName(device.class), argv[1]));
        CHECK(checkImages(argv[1], probe));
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
        id<MTLCommandQueue> ownsQueue = [device newCommandQueue];
        CHECK(ownsQueue && !strcmp(class_getImageName([ownsQueue class]), argv[1]));
        CIContext *context = [CIContext contextWithMTLCommandQueue:ownsQueue];
        CHECK(context && ownsQueue.device == device);
        // The alpha filter used to crash while Core Image built its reflection.
        // Also permute channels to distinguish a rendered image from a passthrough.
        // String kernels are compiled against the system default device.
        // Use built-in filters for the private queue so the two images
        // never exchange compiled functions.
        CIColorKernel *clamp = probe ? nil : [CIColorKernel kernelWithString:
            @"kernel vec4 clampAlpha(__sample s) { return vec4(s.rgb, clamp(s.a, 0.0, 1.0)); }"];
        CIColorKernel *swap = probe ? nil : [CIColorKernel kernelWithString:
            @"kernel vec4 swapRB(__sample s) { return s.bgra; }"];
        CHECK(probe || (clamp && swap));
        CGRect bounds = CGRectMake(0, 0, 32, 32);
        CIImage *red = [CIImage imageWithColor:[CIColor colorWithRed:1 green:0 blue:0 alpha:1]];
        CIImage *blue = [CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:1 alpha:1]];
        CIImage *left = [red imageByCroppingToRect:CGRectMake(0, 0, 16, 32)];
        CIImage *input = [left imageByCompositingOverImage:[blue imageByCroppingToRect:bounds]];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CHECK(space);
        unsigned matches = 0;
        for (int pass = 0; pass < 2; ++pass) {
            CIImage *result;
            if (!probe) {
                CIColorKernel *kernel = pass ? swap : clamp;
                result = [kernel applyWithExtent:bounds arguments:@[input]];
            } else if (!pass) {
                result = [input imageByApplyingFilter:@"CIColorClamp" withInputParameters:@{
                    @"inputMinComponents":[CIVector vectorWithX:0 Y:0 Z:0 W:0],
                    @"inputMaxComponents":[CIVector vectorWithX:1 Y:1 Z:1 W:1]}];
            } else {
                result = [input imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{
                    @"inputRVector":[CIVector vectorWithX:0 Y:0 Z:1 W:0],
                    @"inputBVector":[CIVector vectorWithX:1 Y:0 Z:0 W:0]}];
            }
            CHECK(result);
            unsigned char pixels[32 * 32][4] = {0};
            MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:32 height:32 mipmapped:NO];
            td.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsageRenderTarget;
            td.storageMode=MTLStorageModeShared;
            id<MTLTexture> dst=[device newTextureWithDescriptor:td];
            id<MTLCommandBuffer> work=[ownsQueue commandBuffer];
            CHECK(dst && work && dst.device == device && !strcmp(class_getImageName(dst.class),argv[1]));
            CHECK(!strcmp(class_getImageName(work.class),argv[1]) && work.device==device);
            [context render:result toMTLTexture:dst commandBuffer:work bounds:bounds colorSpace:space];
            [work commit]; [work waitUntilCompleted];
            CHECK(work.status==MTLCommandBufferStatusCompleted && !work.error);
            [dst getBytes:pixels bytesPerRow:32*4 fromRegion:MTLRegionMake2D(0,0,32,32) mipmapLevel:0];
            for (unsigned i = 0; i < 32 * 32; i++) {
                BOOL expectRed = (i % 32 < 16) == (pass == 0);
                matches += pixels[i][0] == (expectRed ? 255 : 0) && pixels[i][1] == 0 &&
                           pixels[i][2] == (expectRed ? 0 : 255) && pixels[i][3] == 255;
            }
        }
        // Optional, same inputs and kernel for both runs. Compare the
        // raw RGBA streams, excluding metadata and color-profile headers.
        if (getenv("RX_CI_ICON_FIXTURES")) {
            NSString *dir = @(getenv("RX_CI_ICON_FIXTURES"));
            for (unsigned side=32; side<=128; side*=2) {
                MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                    width:side height:side mipmapped:NO];
                desc.storageMode=MTLStorageModeShared;
                desc.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsageRenderTarget;
                id<MTLTexture> target=[device newTextureWithDescriptor:desc];
                CHECK(target && target.device==device && !strcmp(class_getImageName(target.class),argv[1]));
                NSMutableData *rgba=[NSMutableData dataWithLength:side*side*4];
                for (unsigned i=0; i<74; ++i) @autoreleasepool {
                    NSString *file=[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%u/%u.png",side,i]];
                    CIImage *img=[CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:file]];
                    CGRect rect=CGRectMake(0,0,side,side);
                    CHECK(img && CGRectEqualToRect(img.extent,rect));
                    CIImage *filter=[img imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{
                        @"inputRVector":[CIVector vectorWithX:0 Y:0 Z:1 W:0],
                        @"inputBVector":[CIVector vectorWithX:1 Y:0 Z:0 W:0]}];
                    id<MTLCommandBuffer> cb=[ownsQueue commandBuffer];
                    CHECK(filter && cb && cb.device==device && !strcmp(class_getImageName(cb.class),argv[1]));
                    [context render:filter toMTLTexture:target commandBuffer:cb bounds:rect colorSpace:space];
                    [cb commit];
                    [cb waitUntilCompleted];
                    CHECK(cb.status==MTLCommandBufferStatusCompleted && !cb.error);
                    [target getBytes:rgba.mutableBytes bytesPerRow:side*4 fromRegion:MTLRegionMake2D(0,0,side,side) mipmapLevel:0];
                    const unsigned char *bytes=rgba.bytes;
                    unsigned visible=0;
                    for (unsigned j=3; j<rgba.length; j+=4) visible+=bytes[j]>0;
                    CHECK(visible && fwrite(bytes,1,rgba.length,stdout)==rgba.length);
                    usleep(5000);
                }
            }
            CHECK(!fflush(stdout));
            fprintf(stderr,"PASS 222 filtered icon inputs, RGBA on stdout\n");
        }
        CGColorSpaceRelease(space);
        CHECK(matches == 2048 && checkImages(argv[1], probe));
        fprintf(stderr,"PASS explicit device, queue, command buffer and output texture, 2048 pixels\n");
        return 0;
    }
}
