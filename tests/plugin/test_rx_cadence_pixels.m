// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Private offscreen regression test. Invoke via the isolated validation
// package only on a healthy boot. No display attachment or screen capture.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <IOKit/IOKitLib.h>
#import <mach-o/dyld.h>
#include <sys/sysctl.h>
#include <time.h>
#include <dlfcn.h>
#include <unistd.h>
#include "../../src/metal-plugin/nvmtl_rx_timeline.h"
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); return 1; } } while(0)
@protocol RXDevice
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end
static int healthy(void) {
    const char *names[]={"debug.nvaccel_surface_gpu_timeouts","debug.phxfb_flip_timeouts",
        "debug.nvaccel_iop_fail","debug.nvaccel_iop_async_drop","debug.phxfb_refresh"};
    for(unsigned i=0;i<5;++i) {
        uint64_t n=0; size_t len=sizeof n;
        if(sysctlbyname(names[i],&n,&len,NULL,0) || n!=(i==4 ? 100000 : 0)) return 0;
    }
    return 1;
}
static int onlyDriver(const char *expected) {
    unsigned count=0;
    for(uint32_t i=0;i<_dyld_image_count();++i) {
        const char *p=_dyld_get_image_name(i);
        if(p && strstr(p,"/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver")) {
            if(strcmp(p,expected)) return 0;
            ++count;
        }
    }
    return count==1;
}
static int ownsClass(Class cls,const char *expected) {
    const char *path=cls ? class_getImageName(cls) : NULL;
    return path && !strcmp(path,expected);
}
enum { Width=320, Height=8 };
static id<MTLTexture> makeTexture(id<MTLDevice> d, BOOL target) {
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:target?Width:1 height:target?Height:1 mipmapped:NO];
    td.storageMode=MTLStorageModeShared;
    td.usage=target?MTLTextureUsageRenderTarget:MTLTextureUsageShaderRead;
    return [d newTextureWithDescriptor:td];
}
int main(int argc,char **argv) {
    @autoreleasepool {
        REQUIRE(argc==2 || argc==3);
        alarm(45);
        REQUIRE(healthy());
        void *image=dlopen(argv[1],RTLD_LOCAL|RTLD_NOW);
        REQUIRE(image);
        // The default device enumerator would also load the system plugin,
        // registering duplicate Objective-C classes in this test process.
        Class cls=NSClassFromString(@"NVMTLDevice");
        REQUIRE(onlyDriver(argv[1]) && ownsClass(cls,argv[1]));
        io_service_t port=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("NMXAccel"));
        REQUIRE(port);
        id<RXDevice> instance=[cls alloc];
        id<MTLDevice> d=(id)[instance initWithAcceleratorPort:port];
        IOObjectRelease(port);
        REQUIRE(d && [d.name containsString:@"7700"] && ownsClass(d.class,argv[1]));
        unsigned (*readTrace)(nvmtl_rx_record *,unsigned,uint64_t *)=dlsym(image,"nvmtl_rx_timeline_read");
        REQUIRE(!!readTrace==(argc==3));
        NSError *err=nil;
        NSString *src=@"#include <metal_stdlib>\nusing namespace metal;\n"
        "vertex float4 vmain(uint i [[vertex_id]]) { return float4(i==1?3.0f:-1.0f,i==2?3.0f:-1.0f,0,1); }\n"
        "fragment float4 fmain(texture2d<float,access::read> tx [[texture(0)]],constant float4 &t [[buffer(0)]])"
        " { return tx.read(uint2(0,0))*t; }";
        id<MTLLibrary> lib=[d newLibraryWithSource:src options:nil error:&err];
        REQUIRE(lib);
        MTLRenderPipelineDescriptor *pd=[MTLRenderPipelineDescriptor new];
        pd.vertexFunction=[lib newFunctionWithName:@"vmain"]; pd.fragmentFunction=[lib newFunctionWithName:@"fmain"];
        pd.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
        id<MTLRenderPipelineState> ps=[d newRenderPipelineStateWithDescriptor:pd error:&err];
        id<MTLCommandQueue> q=[d newCommandQueue];
        REQUIRE(ps && q && ownsClass(q.class,argv[1]));
        REQUIRE(ownsClass(NSClassFromString(@"NVMTLCommandBuffer"),argv[1]));
        const BOOL bench=getenv("RX_PIXEL_BENCH")!=NULL;
        const unsigned rounds=bench ? 24 : 4;
        for (unsigned round=0;round<rounds;++round) @autoreleasepool {
            REQUIRE(healthy() && onlyDriver(argv[1]));
            BOOL fixed=bench && !(round%2);
            id<MTLTexture> a=makeTexture(d,NO), b=makeTexture(d,NO), dst=makeTexture(d,YES);
            REQUIRE(a && b && dst);
            uint8_t ca[4]={255,0,255,255}, cb[4]={0,255,255,255};
            [a replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:ca bytesPerRow:4];
            [b replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:cb bytesPerRow:4];
            MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture=dst;
            rp.colorAttachments[0].loadAction=MTLLoadActionClear;
            rp.colorAttachments[0].storeAction=MTLStoreActionStore;
            id<MTLCommandBuffer> work=[q commandBuffer];
            id<MTLRenderCommandEncoder> enc=[work renderCommandEncoderWithDescriptor:rp];
            REQUIRE(enc);
            [enc setRenderPipelineState:ps];
            float identity[4]={1,1,1,1};
            if (fixed) [enc setFragmentBytes:identity length:sizeof identity atIndex:0];
            uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            for (unsigned x=0;x<Width;++x) {
                float tint[4]={1,1,(float)((x/2+round)%2),1};
                [enc setFragmentTexture:((x+round)%2?a:b) atIndex:0];
                if (!fixed) [enc setFragmentBytes:tint length:sizeof tint atIndex:0];
                [enc setScissorRect:(MTLScissorRect){x,0,1,Height}];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            }
            [enc endEncoding];
            uint64_t encoded=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            [work commit]; [work waitUntilCompleted];
            uint64_t done=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            if (bench) printf("sample %u %s %llu %llu\n",round,fixed?"fixed":"varying",encoded-start,done-start);
            REQUIRE(work.status==MTLCommandBufferStatusCompleted && !work.error);
            uint8_t out[Height][Width][4]={0};
            [dst getBytes:out bytesPerRow:sizeof out[0] fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];
            for (unsigned y=0;y<Height;++y) for (unsigned x=0;x<Width;++x) {
                uint8_t want[4]={((x+round)%2)*255,((x+round+1)%2)*255,(fixed?1:((x/2+round)%2))*255,255};
                if (memcmp(out[y][x],want,4)) {fprintf(stderr,"Mismatch round %u at %u,%u\n",round,x,y);return 1;}
            }
            if (readTrace) {
                nvmtl_rx_record r[RX_TRACE_CAPACITY]; uint64_t lost=0;
                unsigned n=readTrace(r,RX_TRACE_CAPACITY,&lost);
                REQUIRE(n && !lost);
                for (unsigned i=0;i<n;++i) {
                    REQUIRE(r[i].ticket && r[i].status==RX_TRACE_SUCCESS && r[i].lock_request>=r[i].begin &&
                            r[i].lock_acquired>=r[i].lock_request && r[i].submit>=r[i].lock_acquired &&
                            r[i].returned>=r[i].submit && r[i].wake>=r[i].returned);
                    printf("ticket=%llu commit=%llu begin=%llu lock=%llu acquired=%llu submit=%llu return=%llu gpu_start=%llu gpu_end=%llu uncertainty=%llu wake=%llu sets=%u\n",
                           r[i].ticket,r[i].commit,r[i].begin,r[i].lock_request,r[i].lock_acquired,r[i].submit,
                           r[i].returned,r[i].gpu_start,r[i].gpu_end,r[i].uncertainty,r[i].wake,r[i].sets);
                }
            }
        }
        REQUIRE(healthy() && onlyDriver(argv[1]));
        printf("PASS single image, %u draws and %u pixel comparisons\n",rounds*Width,rounds*Width*Height);
        return 0;
    }
}
