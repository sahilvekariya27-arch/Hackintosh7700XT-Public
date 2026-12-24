// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Run through test_compositor_waits.sh in a desktop session. A callback
// or a direct caller occupies the serial queue that must eventually deliver
// both inner handlers. Neither handler can run until submission returns.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <objc/runtime.h>
#import "nvmtl_private_device.h"
#include <dlfcn.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); _exit(1); } } while (0)
@protocol SubmitWait
- (BOOL)commitAndWaitUntilSubmitted;
@end
@protocol CallbackTarget
- (void)setCompletionQueue:(dispatch_queue_t)queue;
@end
typedef enum { DefaultTarget, CustomTarget, SharedTarget, DirectTarget } Target;
static void run(id<MTLDevice> d, BOOL capture, BOOL fromScheduled, Target target) {
    id<MTLCommandQueue> q=[d newCommandQueue];
    CHECK(q);
    id<MTLCommandQueue> innerQueue=target==SharedTarget ? [d newCommandQueue] : q;
    CHECK(innerQueue);
    dispatch_queue_t serial=dispatch_queue_create("test.callback-target",DISPATCH_QUEUE_SERIAL);
    if(target!=DefaultTarget) {
        [(id<CallbackTarget>)q setCompletionQueue:serial];
        if(target==SharedTarget) [(id<CallbackTarget>)innerQueue setCompletionQueue:serial];
    }
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    id<MTLCommandBuffer> outer=[q commandBuffer];
    __block id<MTLCommandBuffer> inner=nil;
    __block int step=0;
    MTLCommandBufferHandler submit=^(id<MTLCommandBuffer> prior) {
        @autoreleasepool {
            CHECK(!prior.error);
            inner=[innerQueue commandBuffer];
            CHECK(inner);
            IOSurfaceRef sf=NULL;
            id<MTLSharedEvent> gate=nil;
            if(capture){
                sf=IOSurfaceCreate((__bridge CFDictionaryRef)@{
                    (id)kIOSurfaceWidth:@64, (id)kIOSurfaceHeight:@64,
                    (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfaceBytesPerRow:@256,
                    (id)kIOSurfacePixelFormat:@(0x42475241)});
                CHECK(sf);
                IOSurfaceSetValue(sf,CFSTR("IOSurfaceName"),CFSTR("Test:CaptureSurface"));
                MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
                td.usage=MTLTextureUsageRenderTarget; td.storageMode=MTLStorageModeShared;
                id<MTLTexture> tex=[d newTextureWithDescriptor:td iosurface:sf plane:0];
                CHECK(tex);
                gate=[d newSharedEvent];
                CHECK(gate);
                [inner encodeWaitForEvent:gate value:1];
                MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
                rp.colorAttachments[0].texture=tex;
                rp.colorAttachments[0].loadAction=MTLLoadActionClear;
                rp.colorAttachments[0].storeAction=MTLStoreActionStore;
                rp.colorAttachments[0].clearColor=MTLClearColorMake(1,0,0,1);
                id<MTLRenderCommandEncoder> enc=[inner renderCommandEncoderWithDescriptor:rp];
                CHECK(enc);[enc endEncoding];
            }
            [inner addScheduledHandler:^(id<MTLCommandBuffer> c){CHECK(step==1);step=2;}];
            [inner addCompletedHandler:^(id<MTLCommandBuffer> c){CHECK(step==2 && !c.error);step=3;}];
            if(capture){
                // Delay the producer. Removing the GPU wait altogether must
                // fail even if all callbacks are delivered in order later.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_MSEC), dispatch_get_global_queue(0,0),^{gate.signaledValue=1;});
                [inner commit];
                CHECK(gate.signaledValue==1 && inner.status==MTLCommandBufferStatusCompleted);
                CHECK(!IOSurfaceLock(sf,kIOSurfaceLockReadOnly,NULL));
                uint32_t *pixels=IOSurfaceGetBaseAddress(sf);
                CHECK(pixels);
                for (int i=0;i<4096;++i) CHECK(pixels[i]==0xffff0000);
                CHECK(!IOSurfaceUnlock(sf,kIOSurfaceLockReadOnly,NULL));
                CFRelease(sf);
            }else{
                CHECK([(id<SubmitWait>)inner commitAndWaitUntilSubmitted]);
                CHECK(inner.status>=MTLCommandBufferStatusScheduled);
            }
            CHECK(step==0);step=1;
            dispatch_semaphore_signal(done);
        }
    };
    if(target!=DirectTarget) {
        if(fromScheduled) [outer addScheduledHandler:submit];
        else [outer addCompletedHandler:submit];
    }
    [outer commit];
    if(target==DirectTarget) {
        [outer waitUntilCompleted];
        // The private wait must still block until scheduled. Hold the first
        // queue reservation so an implementation that just returns fails.
        id<MTLCommandBuffer> first=[q commandBuffer];
        CHECK(first);
        [first enqueue];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,150*NSEC_PER_MSEC),
                       dispatch_get_global_queue(0,0), ^{ [first commit]; });
        dispatch_async(serial, ^{ submit(outer); });
    }
    if(dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC))){
        fprintf(stderr,"STALL capture=%d scheduled=%d target=%d outer=%lu\n",
                capture,fromScheduled,target,(unsigned long)outer.status);
        _exit(2);
    }
    [outer waitUntilCompleted];
    [inner waitUntilCompleted];
    CHECK(step==3 && !inner.error && inner.status==MTLCommandBufferStatusCompleted);
}
int main(int argc,char **argv) {
    @autoreleasepool {
        alarm(15); CHECK(argc==3);
        BOOL app=!strcmp(argv[2],"app");
        BOOL shared=!strcmp(argv[2],"shared");
        BOOL direct=!strcmp(argv[2],"direct");
        CHECK(app || shared || direct || !strcmp(argv[2],"schedule") || !strcmp(argv[2],"fallback") || !strcmp(argv[2],"capture"));
        CHECK(dlopen(argv[1],RTLD_NOW|RTLD_LOCAL));
        id<MTLDevice> d=rx_private_device(argv[1]);
        CHECK(d && !strcmp(class_getImageName([d class]),argv[1]));
        CHECK(!strcmp(class_getImageName(NSClassFromString(@"NVMTLCommandBuffer")),argv[1]));
        Target target=shared ? SharedTarget : direct ? DirectTarget : DefaultTarget;
        run(d,!strcmp(argv[2],"capture"),NO,target);
        if(shared) run(d,NO,YES,SharedTarget);
        if(app) {
            run(d,NO,YES,DefaultTarget);
            run(d,NO,NO,CustomTarget);
            run(d,NO,YES,CustomTarget);
        }
        puts("PASS nested callback and ordered completion");
    }
}
