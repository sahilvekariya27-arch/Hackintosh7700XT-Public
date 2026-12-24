// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Opt-in, outside WindowServer. Never select a mode or touch a live screen.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include "../../src/vermilion-accel/accel/phxhidpi_row.h"
#include <algorithm>
#include <chrono>
#include <vector>
#include <cstdio>
#include <cstdlib>
#include <unistd.h>
#define CHECK(c) do { if (!(c)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#c);exit(1); } } while (0)
using Clock=std::chrono::steady_clock;
using namespace phxhidpi;

static void bench(id<MTLDevice> d,id<MTLCommandQueue> q,const Mode &m,bool ten) {
    Plan plan;
    plan.init(m);
    auto fmt=ten?MTLPixelFormatBGR10A2Unorm:MTLPixelFormatBGRA8Unorm;
    IOSurfaceRef surface=IOSurfaceCreate((__bridge CFDictionaryRef)@{
        (id)kIOSurfaceWidth:@(m.w),(id)kIOSurfaceHeight:@(m.h),(id)kIOSurfaceBytesPerElement:@4,
        (id)kIOSurfaceBytesPerRow:@(m.pitch()),(id)kIOSurfacePixelFormat:@(ten?0x6c313072:0x42475241)});
    CHECK(surface);
    auto *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:m.w height:m.h mipmapped:NO];
    td.storageMode=MTLStorageModeShared;
    td.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    id<MTLTexture> t=[d newTextureWithDescriptor:td iosurface:surface plane:0];
    CHECK(t);
    NSError *err=nil;
    id<MTLLibrary> lib=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
        "vertex float4 a(uint i[[vertex_id]]) {return float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0,1);}\n"
        "fragment float4 b(constant float4 &c[[buffer(0)]]) {return c;}" options:nil error:&err];
    CHECK(lib);
    auto *pd=[MTLRenderPipelineDescriptor new];
    pd.vertexFunction=[lib newFunctionWithName:@"a"];
    pd.fragmentFunction=[lib newFunctionWithName:@"b"];
    pd.colorAttachments[0].pixelFormat=fmt;
    id<MTLRenderPipelineState> pipe=[d newRenderPipelineStateWithDescriptor:pd error:&err];
    CHECK(pipe);
    std::vector<uint32_t> output(width*height);
    std::vector<double> timings,scales;
    for (int i=0;i<15;i++) @autoreleasepool {
        bool green=i%2;
        float data[4]={green?0.f:1.f,green?1.f:0.f,0.f,1.f};
        auto start=Clock::now();
        id<MTLCommandBuffer> cb=[q commandBuffer];
        auto *rp=[MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture=t;
        rp.colorAttachments[0].loadAction=MTLLoadActionClear;
        rp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,1,1);
        rp.colorAttachments[0].storeAction=MTLStoreActionStore;
        id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:rp];
        CHECK(enc);
        [enc setRenderPipelineState:pipe];
        [enc setFragmentBytes:data length:sizeof data atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        CHECK(cb.status==MTLCommandBufferStatusCompleted && !cb.error);
        CHECK(!IOSurfaceLock(surface,kIOSurfaceLockReadOnly,nullptr));
        auto ready=Clock::now();
        CHECK(phxhidpi::copy(plan,m,IOSurfaceGetBaseAddress(surface),(uint32_t)IOSurfaceGetBytesPerRow(surface),
              IOSurfaceGetAllocSize(surface),output.data(),4*width,output.size()*4,ten));
        auto stop=Clock::now();
        CHECK(!IOSurfaceUnlock(surface,kIOSurfaceLockReadOnly,nullptr));
        if(i>=3) {
            timings.push_back(std::chrono::duration<double,std::milli>(stop-start).count());
            scales.push_back(std::chrono::duration<double,std::milli>(stop-ready).count());
        }
        for (auto px:output) CHECK(px==(green?0xff00ff00u:0xffff0000u));
        usleep(12000);
    }
    CFRelease(surface);
    std::sort(timings.begin(),timings.end());std::sort(scales.begin(),scales.end());
    printf("PASS %ux%u %s 15 frames. Median draw + scale %.2f ms (scale %.2f ms), >10ms %td/12\n",
        m.w,m.h,ten?"L10R":"BGRA",timings[6],scales[6],timings.end()-std::upper_bound(timings.begin(),timings.end(),10.0));fflush(stdout);
}
int main() {
    @autoreleasepool {
        alarm(60);
        id<MTLDevice> d=MTLCreateSystemDefaultDevice();
        CHECK(d && [d.name containsString:@"7700"]);
        id<MTLCommandQueue> q=[d newCommandQueue]; CHECK(q);
        for (unsigned i=1;i<count;++i) for (bool ten:{false,true}) @autoreleasepool {
            bench(d,q,modes[i],ten);
        }
    }
}
