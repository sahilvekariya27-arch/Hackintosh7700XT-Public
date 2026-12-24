// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Test the exact 2x backing in an isolated process. No window or display marks.
// Build with clang -fobjc-arc -O2 -framework Foundation -framework Metal
// -framework IOKit -framework IOSurface app_backing.m -o app_backing
#define NVMTL_QHD_TEST_LIBRARY
#include "../plugin/test_qhd_frames.m"
#import <IOKit/IOKitLib.h>
#import <mach-o/dyld.h>
#include <sys/sysctl.h>
#include <time.h>
@protocol RXDevice
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end
static void healthy(void) {
    const char *keys[]={"debug.nvaccel_surface_gpu_timeouts","debug.phxfb_flip_timeouts",
        "debug.nvaccel_iop_fail","debug.nvaccel_iop_async_drop","debug.phxfb_refresh"};
    for (int k=0; k<5; k++) {
        uint64_t n=0;
        size_t len=sizeof n;
        CHECK(!sysctlbyname(keys[k],&n,&len,NULL,0) && n==(k==4 ? 100000 : 0));
    }
}
static id<MTLDevice> loadOne(const char *path) {
    CHECK(dlopen(path,RTLD_NOW|RTLD_LOCAL));
    io_service_t port=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("NMXAccel"));
    CHECK(port);
    id<RXDevice> instance=[NSClassFromString(@"NVMTLDevice") alloc];
    id<MTLDevice> device=(id)[instance initWithAcceleratorPort:port];
    IOObjectRelease(port);
    CHECK(device && [device.name containsString:@"7700"]);
    CHECK(!strcmp(class_getImageName([device class]),path));
    unsigned copies=0;
    for (uint32_t i=0; i<_dyld_image_count(); i++) {
        const char *image=_dyld_get_image_name(i);
        if (image && strstr(image,"/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver")) copies++;
    }
    CHECK(copies==1);
    return device;
}
static void limits(id<MTLDevice> d, BOOL enabled) {
    W=4608; H=2592;
    CHECK(!flag(surface(d,@"CoreDisplay Scanout",MTLPixelFormatBGRA8Unorm),@"appTileCandidate"));
    CHECK(!flag(surface(d,@"Preview:CaptureSurface",MTLPixelFormatBGRA8Unorm),@"appTileCandidate"));
    CHECK(!flag(surface(d,@"App backing",MTLPixelFormatBGR10A2Unorm),@"appTileCandidate"));
    H--;
    CHECK(!flag(surface(d,@"App backing",MTLPixelFormatBGRA8Unorm),@"appTileCandidate"));
    H++; W+=64;
    CHECK(!flag(surface(d,@"App backing",MTLPixelFormatBGRA8Unorm),@"appTileCandidate"));
    W-=64;
    id<MTLTexture> target=surface(d,@"App backing",MTLPixelFormatBGRA8Unorm);
    CHECK(flag(target,@"appTileCandidate")==enabled && !flag(target,@"wsQHD"));
}
// Use non-opaque layers and a scissor with odd edges. Comparing every
// pixel against a fresh direct target also catches channel/order errors.
static void comparePixels(id<MTLTexture> a, id<MTLTexture> b) {
    IOSurfaceRef x=a.iosurface, y=b.iosurface;
    CHECK(x && y && x!=y);
    CHECK(!IOSurfaceLock(x,kIOSurfaceLockReadOnly,NULL));
    CHECK(!IOSurfaceLock(y,kIOSurfaceLockReadOnly,NULL));
    for (size_t i=0; i<H; i++) {
        const char *px=(const char *)IOSurfaceGetBaseAddress(x)+i*IOSurfaceGetBytesPerRow(x);
        const char *py=(const char *)IOSurfaceGetBaseAddress(y)+i*IOSurfaceGetBytesPerRow(y);
        CHECK(!memcmp(px,py,4*W));
    }
    CHECK(!IOSurfaceUnlock(y,kIOSurfaceLockReadOnly,NULL));
    CHECK(!IOSurfaceUnlock(x,kIOSurfaceLockReadOnly,NULL));
}
static void alphaPass(id<MTLCommandQueue> q, id<MTLTexture> target,
                      id<MTLRenderPipelineState> state, BOOL tiled) {
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture=target;
    rp.colorAttachments[0].loadAction=MTLLoadActionClear;
    rp.colorAttachments[0].storeAction=MTLStoreActionStore;
    rp.colorAttachments[0].clearColor=MTLClearColorMake(.125,.75,.875,1);
    id<MTLCommandBuffer> cb=[q commandBuffer];
    id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:rp];
    [enc setRenderPipelineState:state];
    CHECK(flag(enc,@"wsUsingTile")==tiled);
    for (unsigned j=0; j<5; ++j) {
        if (j==3) [enc setScissorRect:(MTLScissorRect){213,93,W-327,H-109}];
        float color[4]={.01f+j*.06f,.95f-j*.23f,.8f,j*.125f+.16f};
        [enc setFragmentBytes:color length:sizeof color atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    [enc endEncoding]; [cb commit]; waitFrame(cb);
    CHECK(!flag(cb,@"wsDisplayOnly"));
    usleep(30000);
}
static void compareAndLimit(id<MTLDevice> d, MTLPixelFormat fmt, BOOL fast) {
    id<MTLCommandQueue> q=[d newCommandQueue];
    id<MTLRenderPipelineState> ps=pipeline(d,fmt);
    id<MTLTexture> windows[5];
    for (int i=0;i<5;i++) {
        healthy();
        windows[i]=surface(d,@"App backing",fmt);
        CHECK(flag(windows[i],@"hostOn") && !flag(windows[i],@"wsQHD"));
        alphaPass(q,windows[i],ps,NO);
        if (i) comparePixels(windows[i],windows[0]);
        alphaPass(q,windows[i],ps,fast && i<4);
        if (i) comparePixels(windows[i],windows[0]);
    }
    comparePixels(windows[0],windows[4]);
    printf("PASS %lu full backing, translucent layers, odd scissor, five windows and limit\n",
           (unsigned long)fmt);
}
int main(int argc,char **argv) {
    @autoreleasepool {
        alarm(60);
        CHECK(argc==3 && (!strcmp(argv[2],"tiled") || !strcmp(argv[2],"direct")));
        BOOL fast=!strcmp(argv[2],"tiled");
        healthy();
        id<MTLDevice> d=loadOne(argv[1]);
        @autoreleasepool { limits(d,fast); }
        if (getenv("NVMTL_CHECK_TILES")) {
            @autoreleasepool { compareAndLimit(d,MTLPixelFormatBGRA8Unorm,fast); }
            @autoreleasepool { compareAndLimit(d,MTLPixelFormatBGRA8Unorm_sRGB,fast); }
            healthy();
            return 0;
        }
        if (getenv("NVMTL_CHECK_APP_BACKING")) {
            CHECK(setenv("NVMTL_APP_TILING", fast?"1":"0",1)==0);
            appFrames(d);
            healthy();
            return 0;
        }
        id<MTLCommandQueue> q=[d newCommandQueue]; CHECK(q);
        id<MTLTexture> t=surface(d,@"App backing",MTLPixelFormatBGRA8Unorm);
        CHECK(flag(t,@"hostOn") && !flag(t,@"wsQHD"));
        id<MTLRenderPipelineState> ps=pipeline(d,t.pixelFormat);
        enum { count=48 };
        double samples[count];
        for (int i=-4; i<count; ++i) @autoreleasepool {
            if (!(i%8)) healthy();
            uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            id<MTLCommandBuffer> cb=[q commandBuffer];
            draw(cb,t,ps,NO,8,i&1,fast && i!=-4);
            [cb commit];
            waitFrame(cb);
            uint64_t ns=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
            CHECK(ns<500000000 && !flag(cb,@"wsDisplayOnly"));
            if (i>=0) samples[i]=ns/1000.;
            if (i==-4 || i==-3 || i==count-1) pixels(t,i&1,i&1);
            usleep(20000);
        }
        healthy();
        puts("frame,completed_us");
        for (int i=0;i<count;i++) printf("%d,%.3f\n",i,samples[i]);
    }
}
