// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// QHD_FRAMES=1 bash tests/plugin/test_compositor_waits.sh
// Private IOSurfaces only. The companion fixture stubs marks and hardware presentation.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #x); _exit(1); } } while (0)
enum { W=2560, H=1440, N=20 };
@protocol Swap
- (BOOL)commitAndWaitUntilSubmitted;
@end
static BOOL flag(id obj, NSString *key) { return [[obj valueForKey:key] boolValue]; }
static id<MTLTexture> surface(id<MTLDevice> device, NSString *name, MTLPixelFormat fmt) {
    IOSurfaceRef s=IOSurfaceCreate((__bridge CFDictionaryRef)@{
        (id)kIOSurfaceWidth:@(W), (id)kIOSurfaceHeight:@(H),
        (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfaceBytesPerRow:@(W*4),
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
int main(int argc,char **argv) {
    @autoreleasepool {
        alarm(40);CHECK(argc==2 || (argc==3 && !strcmp(argv[2],"app")));
        void *lib=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);
        CHECK(lib);
        id<MTLDevice> d=MTLCreateSystemDefaultDevice();
        CHECK(d && !strcmp(class_getImageName([d class]),argv[1]));
        CHECK([d.name containsString:@"7700"]);
        if (argc==3) { appFrames(d); return 0; }
        unsigned (*ahead)(void)=dlsym(lib,"nvmtl_test_ahead");CHECK(ahead);
        BOOL fast=getenv("NVMTL_WS_QHD") && getenv("NVMTL_WS_QHD")[0]=='1';
        id<MTLCommandQueue> q=[d newCommandQueue];CHECK(q);
        id<MTLTexture> t=surface(d,@"CoreDisplay Scanout",MTLPixelFormatBGRA8Unorm);
        CHECK(flag(t,@"hostOn") && flag(t,@"wsQHD")==fast);
        id<MTLRenderPipelineState> ps=pipeline(d,t.pixelFormat);
        bench(q,t,ps,fast,1);
        bench(q,t,ps,fast,8);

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
