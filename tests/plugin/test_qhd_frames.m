// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// QHD_FRAMES=1 bash tests/plugin/test_compositor_waits.sh
// Add NVMTL_TEST_CADENCE=1 for timing, NVMTL_TEST_MULTISURFACE=1 for
// two and four simultaneous app targets on the adaptive path.
// Private IOSurfaces only. The companion fixture stubs marks and hardware presentation.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <objc/runtime.h>
#import "nvmtl_private_device.h"
#include <dlfcn.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #x); _exit(1); } } while (0)
enum { N=20 };
static unsigned W=2560, H=1440;
@protocol Swap
- (BOOL)commitAndWaitUntilSubmitted;
@end
static BOOL flag(id obj, NSString *key) { return [[obj valueForKey:key] boolValue]; }
static id<MTLTexture> surface(id<MTLDevice> device, NSString *name, MTLPixelFormat fmt) {
    IOSurfaceRef s=IOSurfaceCreate((__bridge CFDictionaryRef)@{
        (id)kIOSurfaceWidth:@(W), (id)kIOSurfaceHeight:@(H),
        (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfaceBytesPerRow:@((W*4+255u)&~255u),
        (id)kIOSurfacePixelFormat:fmt==MTLPixelFormatBGR10A2Unorm ? @(0x6c313072) : @(0x42475241)});
    CHECK(s);
    IOSurfaceSetValue(s,CFSTR("IOSurfaceName"),(__bridge CFTypeRef)name);
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:W height:H mipmapped:NO];
    td.storageMode=MTLStorageModeShared;
    td.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    id<MTLTexture> t=[device newTextureWithDescriptor:td iosurface:s plane:0];
    CFRelease(s);
    CHECK(t);
    return t;
}
static id<MTLRenderPipelineState> pipeline(id<MTLDevice> d, MTLPixelFormat fmt) {
    NSError *err=nil;
    NSString *s=@"#include <metal_stdlib>\nusing namespace metal;\n"
        "vertex float4 vmain(uint i[[vertex_id]]){return float4(i==1?3.0f:-1.0f,i==2?3.0f:-1.0f,0,1);}\n"
        "fragment float4 fmain(constant float4 &c[[buffer(0)]]){return c;}";
    id<MTLLibrary> lib=[d newLibraryWithSource:s options:nil error:&err];
    if (!lib) NSLog(@"%@",err);
    CHECK(lib);
    MTLRenderPipelineDescriptor *pd=[MTLRenderPipelineDescriptor new];
    pd.vertexFunction=[lib newFunctionWithName:@"vmain"];
    pd.fragmentFunction=[lib newFunctionWithName:@"fmain"];
    MTLRenderPipelineColorAttachmentDescriptor *a=pd.colorAttachments[0];
    a.pixelFormat=fmt;
    a.blendingEnabled=YES;
    a.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
    a.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    id<MTLRenderPipelineState> ps=[d newRenderPipelineStateWithDescriptor:pd error:&err];
    if (!ps) NSLog(@"%@",err);
    CHECK(ps);
    return ps;
}
static void draw(id<MTLCommandBuffer> cb, id<MTLTexture> t, id<MTLRenderPipelineState> ps,
                 BOOL load, unsigned layers, BOOL green, BOOL tile) {
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture=t;
    rp.colorAttachments[0].loadAction=load ? MTLLoadActionLoad : MTLLoadActionClear;
    rp.colorAttachments[0].storeAction=MTLStoreActionStore;
    rp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,1,1);
    id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:rp];
    CHECK(enc);
    [enc setRenderPipelineState:ps];
    CHECK(flag(enc,@"wsUsingTile")==tile);
    if (load) [enc setScissorRect:(MTLScissorRect){0,0,W/2,H}];
    for (unsigned l=0;l<layers;l++) {
        float c[4]={!green,green,0,l+1==layers?1.f:.5f};
        [enc setFragmentBytes:c length:sizeof c atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    [enc endEncoding];
}
static void waitFrame(id<MTLCommandBuffer> cb) {
    [cb waitUntilCompleted];
    if (cb.error) NSLog(@"%@",cb.error);
    CHECK(cb.status==MTLCommandBufferStatusCompleted && !cb.error);
}
static void checkPixels(id<MTLTexture> t,uint32_t left,uint32_t right) {
    IOSurfaceRef s=t.iosurface;
    CHECK(s && !IOSurfaceLock(s,kIOSurfaceLockReadOnly,NULL));
    const unsigned char *base=IOSurfaceGetBaseAddress(s);
    size_t pitch=IOSurfaceGetBytesPerRow(s);
    for (unsigned y=0;y<H;y++) {
        const uint32_t *row=(const uint32_t *)(base+y*pitch);
        for(unsigned x=0;x<W;x++) {
            uint32_t expect=x<W/2 ? left : right;
            if (row[x]!=expect) {
                fprintf(stderr,"pixel %u %u got %08x want %08x\n",x,y,row[x],expect);
                _exit(2);
            }
        }
    }
    CHECK(!IOSurfaceUnlock(s,kIOSurfaceLockReadOnly,NULL));
}
static void pixels(id<MTLTexture> t,BOOL leftGreen,BOOL rightGreen) {
    BOOL ten=t.pixelFormat==MTLPixelFormatBGR10A2Unorm;
    uint32_t red=ten ? 0xfff00000 : 0xffff0000, green=ten ? 0xc00ffc00 : 0xff00ff00;
    checkPixels(t,leftGreen ? green : red,rightGreen ? green : red);
}
// A load preserves all pixels outside the scissor. Deliberately change the
// host image between passes. Reusing stale contents from scratch would make
// the right-hand side fail. This only touches a private test surface.
static void redrawSequence(id<MTLCommandQueue> q, id<MTLTexture> t, id<MTLRenderPipelineState> ps, BOOL promote) {
    BOOL ten=t.pixelFormat==MTLPixelFormatBGR10A2Unorm;
    for (unsigned i=0;i<5;i++) @autoreleasepool {
        BOOL right=i==2 || i==4;
        BOOL left=!right;
        IOSurfaceRef surf=t.iosurface;
        CHECK(surf && !IOSurfaceLock(surf,0,NULL));
        const uint32_t color=right ? (ten ? 0xc00ffc00 : 0xff00ff00) : (ten ? 0xfff00000 : 0xffff0000);
        for(unsigned y=0;y<H;++y) {
            uint32_t *row=(uint32_t *)((uint8_t *)IOSurfaceGetBaseAddress(surf)+y*IOSurfaceGetBytesPerRow(surf));
            for(unsigned x=0;x<W;++x) row[x]=color;
        }
        CHECK(!IOSurfaceUnlock(surf,0,NULL));
        id<MTLCommandBuffer> cb=[q commandBuffer];
        draw(cb,t,ps,YES,i<3 ? 8 : 1,left,promote && (i==2 || i==3));
        [cb commit];waitFrame(cb);pixels(t,left,right);
    }
}
static void aliasAndBlend(id<MTLCommandQueue> q,id<MTLTexture> t,id<MTLRenderPipelineState> ps,BOOL fast) {
    id<MTLCommandBuffer> cb=[q commandBuffer];
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture=t;
    rp.colorAttachments[0].loadAction=MTLLoadActionClear;
    rp.colorAttachments[0].storeAction=MTLStoreActionStore;
    rp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,1,1);
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:rp];
    [e setRenderPipelineState:ps];
    CHECK(flag(e,@"wsUsingTile")==fast);
    float c[4]={1,0,0,1};
    [e setFragmentBytes:c length:sizeof c atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setScissorRect:(MTLScissorRect){0,0,W/2,H}];
    [e setFragmentTexture:t atIndex:3];
    CHECK(!flag(e,@"wsUsingTile"));
    c[0]=0;c[1]=1;c[3]=0.5f;
    [e setFragmentBytes:c length:sizeof c atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    [cb commit];waitFrame(cb);
    checkPixels(t,0x80808000,0xffff0000);
}
static int cmp(const void *a,const void *b) {
    double x=*(const double *)a,y=*(const double *)b; return (x>y)-(x<y);
}
static void bench(id<MTLCommandQueue> q, id<MTLTexture> t, id<MTLRenderPipelineState> ps, BOOL fast, unsigned layers) {
    double elapsed[N];
    for (int i=-3;i<N;i++) @autoreleasepool {
        if (W>2560) usleep(30000);
        uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        id<MTLCommandBuffer> cb=[q commandBuffer];
        draw(cb,t,ps,NO,layers,(i&1)!=0,fast);
        [cb commit];waitFrame(cb);
        if (i>=0) elapsed[i]=(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start)/1e6;
        CHECK(flag(cb,@"wsDisplayOnly")==flag(t,@"wsQHD"));
        if (i<2 || i==N-1) pixels(t,(i&1)!=0,(i&1)!=0);
    }
    qsort(elapsed,N,sizeof(double),cmp);
    printf("QHD enabled=%d layers=%u median_ms=%.3f p95_ms=%.3f\n",fast,layers,(elapsed[9]+elapsed[10])/2,elapsed[18]);
}
// Optional check of CPU submission through GPU completion on a private surface.
// A 10 ms budget is one 100 Hz refresh. Exclude the timer's own wakeup delay
// from the render measurement and keep the driver/display counters separate.
static void cadence(id<MTLCommandQueue> q, id<MTLTexture> t, id<MTLRenderPipelineState> ps,
                    BOOL fast, unsigned targets) {
    enum { count = 180 };
    CHECK(targets == 1 || targets == 2 || targets == 4);
    id<MTLTexture> windows[4] = { t };
    if (targets > 1) {
        // Each new target learns the layered workload on its first render.
        // Include its first scratch allocation in the timed run.
        id<MTLCommandBuffer> warm = [q commandBuffer];
        for (unsigned k = 1; k < targets; ++k) {
            windows[k] = surface(q.device, @"App backing", t.pixelFormat);
            draw(warm, windows[k], ps, NO, 8, NO, NO);
        }
        [warm commit];
        waitFrame(warm);
    }
    double elapsed[count];
    // Capture timings in memory. Printing inside the loop perturbs later
    // samples. The driver's kernel timestamps bracket more than GPU work.
    struct { int frame; double total, encode, commit, wait, start, end, gpu; } late[count];
    unsigned slow = 0;
    for (int i = 0; i < count; i++) @autoreleasepool {
        uint64_t begin = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        id<MTLCommandBuffer> cb = [q commandBuffer];
        for (unsigned k = 0; k < targets; ++k)
            draw(cb, windows[k], ps, NO, 8, ((i+k) & 1) != 0, fast);
        uint64_t encoded = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        [cb commit];
        uint64_t submitted = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        waitFrame(cb);
        uint64_t done = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        uint64_t ns = done - begin;
        elapsed[i] = ns / 1.e6;
        if (ns >= 10000000) {
            double start = cb.kernelStartTime, end = cb.kernelEndTime;
            double gs = cb.GPUStartTime, ge = cb.GPUEndTime;
            late[slow++] = (typeof(late[0])){ i, elapsed[i], (encoded-begin)/1.e6,
                (submitted-encoded)/1.e6, (done-submitted)/1.e6,
                start > 0 ? (start - begin/1.e9)*1000 : -1,
                end > 0 ? (end - begin/1.e9)*1000 : -1,
                gs > 0 && ge >= gs ? (ge-gs)*1000 : -1 };
        }
        else usleep((useconds_t)((10000000 - ns) / 1000));
    }
    for (unsigned k = 0; k < targets; ++k) {
        BOOL green = ((count - 1 + k) & 1) != 0;
        pixels(windows[k], green, green);
    }
    for (unsigned i = 0; i < slow; ++i)
        printf("late frame=%d total_ms=%.3f encode_ms=%.3f commit_ms=%.3f wait_ms=%.3f "
               "worker_start_ms=%.3f worker_end_ms=%.3f gpu_ms=%.3f\n",
               late[i].frame, late[i].total, late[i].encode, late[i].commit, late[i].wait,
               late[i].start, late[i].end, late[i].gpu);
    qsort(elapsed, count, sizeof(double), cmp);
    printf("cadence n=%u p50=%.3f p95=%.3f p99=%.3f max=%.3f misses=%u targets=%u\n",
           count, elapsed[count/2], elapsed[count*95/100-1], elapsed[count*99/100], elapsed[count-1], slow, targets);
}
static void appFrames(id<MTLDevice> d) {
    id<MTLCommandQueue> q=[d newCommandQueue]; CHECK(q);
    id<MTLTexture> t=surface(d,@"App backing",MTLPixelFormatBGRA8Unorm);
    const char *setting=getenv("NVMTL_APP_TILING");
    const BOOL fast=!setting || setting[0]!='0';
    CHECK(flag(t,@"hostOn") && !flag(t,@"wsQHD"));
    id<MTLRenderPipelineState> ps=pipeline(d,t.pixelFormat);
    bench(q,t,ps,NO,1);
    // Start direct, promote only the re-used surface. An unrelated surface
    // in the same process must remain direct, even with identical geometry.
    id<MTLCommandBuffer> cb=[q commandBuffer];
    draw(cb,t,ps,NO,8,NO,NO);
    [cb commit]; waitFrame(cb); pixels(t,NO,NO);
    bench(q,t,ps,fast,8);
    if (getenv("NVMTL_TEST_CADENCE")) cadence(q,t,ps,fast,1);
    if (fast && getenv("NVMTL_TEST_MULTISURFACE")) {
        // Drop temporary windows between runs to stay inside the four-tile limit.
        @autoreleasepool { cadence(q,t,ps,fast,2); }
        @autoreleasepool { cadence(q,t,ps,fast,4); }
    }
    id<MTLTexture> other=surface(d,@"App backing",t.pixelFormat);
    cb=[q commandBuffer];
    draw(cb,other,ps,NO,1,NO,NO);
    draw(cb,t,ps,NO,4,YES,fast);
    draw(cb,t,ps,YES,4,NO,NO);
    [cb commit]; waitFrame(cb); pixels(t,NO,YES); pixels(other,NO,NO);
    // A late input binding publishes the tile and disables the hint.
    aliasAndBlend(q,t,ps,fast);
    cb=[q commandBuffer];
    draw(cb,t,ps,NO,3,YES,NO);
    draw(cb,t,ps,NO,1,NO,fast);
    draw(cb,t,ps,NO,1,YES,NO);
    [cb commit]; waitFrame(cb); pixels(t,YES,YES);
    // Many small draws should not promote a window-sized attachment.
    cb=[q commandBuffer];
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture=t;
    rp.colorAttachments[0].loadAction=MTLLoadActionClear;
    rp.colorAttachments[0].storeAction=MTLStoreActionStore;
    rp.colorAttachments[0].clearColor=MTLClearColorMake(0,1,0,1);
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:rp]; CHECK(e);
    [e setRenderPipelineState:ps];
    [e setScissorRect:(MTLScissorRect){0,0,W/2,H}];
    float red[4]={1,0,0,1};
    [e setFragmentBytes:red length:sizeof red atIndex:0];
    for (int i=0;i<8;i++) [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    [cb commit]; waitFrame(cb); pixels(t,NO,YES);
    cb=[q commandBuffer]; draw(cb,t,ps,NO,1,YES,NO);
    [cb commit]; waitFrame(cb); pixels(t,YES,YES);
    id<MTLTexture> cap=surface(d,@"CoreDisplay Scanout:CaptureSurface",t.pixelFormat);
    cb=[q commandBuffer];
    draw(cb,cap,ps,NO,8,YES,NO); draw(cb,cap,ps,NO,8,NO,NO);
    [cb commit]; waitFrame(cb); pixels(cap,NO,NO);
    puts("APP PASS adaptive layers, direct updates, alias, demotion and capture");
}
// Keep the kernel out of the timing test. Four overlapping writes to the
// same private surface keep its counted hold until the final fence signals.
static void displayBurst(id<MTLCommandQueue> q, id<MTLTexture> t, id<MTLRenderPipelineState> ps,
                         BOOL fast, unsigned (*ahead)(void)) {
    // Avoid a long linear burst on the shared desktop GPU. The driver
    // without tiling is still checked for queue order and pixel integrity.
    const unsigned layers=fast ? 8 : 1;
    @autoreleasepool {
        id<MTLCommandBuffer> frames[4];
        for (unsigned i=0;i<4;i++) {
            frames[i]=[q commandBuffer];
            draw(frames[i],t,ps,NO,layers,i==3,fast);
        }
        uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        unsigned n;
        @synchronized(NSClassFromString(@"NVMTLCommandBuffer")) {
            for (unsigned i=0;i<4;i++) [frames[i] commit];
            n=ahead();
        }
        for (unsigned i=0;i<4;i++) waitFrame(frames[i]);
        double ms=(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start)/1e6;
        printf("QHD burst=%ux%u enabled=%d ahead=%u layers=%u total_ms=%.3f\n",W,H,fast,n,layers,ms);
        CHECK(n==(fast ? 2 : 4));
        pixels(t,YES,YES);
    }
}
#ifndef NVMTL_QHD_TEST_LIBRARY
int main(int argc,char **argv) {
    @autoreleasepool {
        alarm(40);CHECK(argc==2 || (argc==3 && !strcmp(argv[2],"app")));
        void *lib=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);
        CHECK(lib);
        id<MTLDevice> d=rx_private_device(argv[1]);
        CHECK(d && !strcmp(class_getImageName([d class]),argv[1]));
        CHECK([d.name containsString:@"7700"]);
        if (argc==3) { appFrames(d); return 0; }
        unsigned (*ahead)(void)=dlsym(lib,"nvmtl_test_ahead");CHECK(ahead);
        BOOL fast=getenv("NVMTL_WS_QHD") && getenv("NVMTL_WS_QHD")[0]=='1';
        id<MTLCommandQueue> q=[d newCommandQueue];CHECK(q);
        const char *mode=getenv("NVMTL_TEST_BACKING");
        if (mode) {
            CHECK(sscanf(mode,"%ux%u",&W,&H)==2 && W>=2560 && W<=4608 && H>=1440 && H<=2592);
            // A near match and a normal application window both stay off
            // the display path even when the display fast path is enabled.
            CHECK(!flag(surface(d,@"Window",MTLPixelFormatBGRA8Unorm),@"wsQHD"));
            H--;
            CHECK(!flag(surface(d,@"CoreDisplay Scanout",MTLPixelFormatBGRA8Unorm),@"wsQHD"));
            H++;
        }
        id<MTLTexture> t=surface(d,@"CoreDisplay Scanout",MTLPixelFormatBGRA8Unorm);
        CHECK(flag(t,@"hostOn") && flag(t,@"wsQHD")==fast);
        id<MTLRenderPipelineState> ps=pipeline(d,t.pixelFormat);
        bench(q,t,ps,fast,1);
        if (!mode || fast) bench(q,t,ps,fast,8);
        if (mode) {
            usleep(50000);
            displayBurst(q,t,ps,fast,ahead);
            usleep(50000);
        }

        // Same command buffer, two encoders. The partial load must keep the right half.
        id<MTLCommandBuffer> cb=[q commandBuffer];
        draw(cb,t,ps,NO,1,NO,fast);
        draw(cb,t,ps,YES,1,YES,NO);
        [cb commit];waitFrame(cb);pixels(t,YES,NO);
        id<MTLTexture> cap=surface(d,@"CoreDisplay Scanout:CaptureSurface",t.pixelFormat);
        CHECK(!flag(cap,@"wsQHD"));
        cb=[q commandBuffer];
        draw(cb,t,ps,NO,1,YES,fast);draw(cb,cap,ps,NO,1,NO,NO);
        [cb commit];waitFrame(cb);
        CHECK(!flag(cb,@"wsDisplayOnly"));pixels(t,YES,YES);pixels(cap,NO,NO);
        id<MTLTexture> ten=surface(d,@"CoreDisplay Scanout",MTLPixelFormatBGR10A2Unorm);
        cb=[q commandBuffer];
        draw(cb,ten,pipeline(d,ten.pixelFormat),NO,2,NO,fast);
        [cb commit];waitFrame(cb);pixels(ten,NO,NO);
        if (W==4608 && H==2592 && getenv("NVMTL_TEST_REDRAW")) {
            BOOL enabled=fast && !getenv("NVMTL_WS_REDRAW_OFF");
            redrawSequence(q,t,ps,enabled);
            redrawSequence(q,ten,pipeline(d,ten.pixelFormat),enabled);
            redrawSequence(q,cap,ps,NO);
            printf("QHD redraw PASS 8/10-bit host changes, partial loads, demotion and capture. Enabled %d\n",enabled);
        }
        aliasAndBlend(q,t,ps,fast);
        // Keep four tiles alive. The fifth surface must still render correctly.
        NSMutableArray *extra=[NSMutableArray new];
        for (int i=0;i<3;i++) {
            id<MTLTexture> next=surface(d,@"CoreDisplay Scanout",t.pixelFormat);
            [extra addObject:next];
            cb=[q commandBuffer];
            draw(cb,next,ps,NO,1,YES,fast && i<2);
            [cb commit];waitFrame(cb);pixels(next,YES,YES);
        }
        // Force the speculative pass while the execution worker is blocked on the same lock.
        id<MTLCommandBuffer> frames[4];
        for (int i=0;i<4;i++) {
            frames[i]=[q commandBuffer];
            draw(frames[i],t,ps,NO,1,i==3,fast);
        }
        @synchronized(NSClassFromString(@"NVMTLCommandBuffer")) {
            for (int i=0;i<4;i++) [frames[i] commit];
            unsigned n=ahead();
            fprintf(stderr,"ahead=%u enabled=%d\n",n,fast);
            CHECK(n==(fast ? 2 : 4));
        }
        for (int i=0;i<4;i++) waitFrame(frames[i]);
        pixels(t,YES,YES);
        setenv("TEST_DECLINE_MARK","1",1);
        cb=[q commandBuffer];draw(cb,t,ps,NO,1,NO,fast);
        CHECK([(id<Swap>)cb commitAndWaitUntilSubmitted]);
        CHECK(flag(cb,@"wsMarkFailed") && cb.status==MTLCommandBufferStatusCompleted);
        pixels(t,NO,NO);
        puts("QHD PASS pixels, partial load, capture, 10-bit, alias, scratch limit, burst and refused mark");
    }
}
#endif
