// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Standalone. No display service, global preference or scanout access.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <IOKit/IOKitLib.h>
#import <mach-o/dyld.h>
@protocol RXDevice
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end
#include <dlfcn.h>
#include <time.h>
#include <unistd.h>
#include <sys/sysctl.h>
#define REQUIRE(x) do {if (!(x)) {fprintf(stderr,"CHECK failed line %d %s\n",__LINE__,#x); exit(2);}} while(0)
static uint64_t now(void){return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);}
static void guard(void){
    const char *keys[]={"debug.nvaccel_surface_gpu_timeouts","debug.phxfb_flip_timeouts","debug.nvaccel_iop_fail","debug.nvaccel_iop_async_drop","debug.phxfb_refresh"};
    for(int i=0;i<5;i++){
        uint64_t n=0;size_t sz=sizeof n;
        REQUIRE(!sysctlbyname(keys[i],&n,&sz,NULL,0) && n==(i==4?100000:0));
    }
}
static id<MTLRenderPipelineState> stateWithStride(id<MTLDevice>d,BOOL fetch,NSUInteger stride) {
    NSString *source=@"#include <metal_stdlib>\nusing namespace metal;\n"
      "struct V{float2 p [[attribute(0)]];};\n"
      "vertex float4 smoothV(V v [[stage_in]]){return float4(v.p,0,1);}\n";
    source=[source stringByAppendingString:fetch ?
      @"fragment float4 smoothF(float4 last [[color(0)]]){return float4(0.5+last.r*0.5,0,last.b*0.5,1);}" :
      @"fragment float4 smoothF(){return float4(1,0,0,0.5);}"];
    NSError *err=nil;
    id<MTLLibrary> lib=[d newLibraryWithSource:source options:nil error:&err];
    if(!lib) NSLog(@"%@",err); REQUIRE(lib);
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:@"smoothV"];
    p.fragmentFunction=[lib newFunctionWithName:@"smoothF"];
    MTLVertexDescriptor *vd=[MTLVertexDescriptor vertexDescriptor];
    vd.attributes[0].format=MTLVertexFormatFloat2;
    vd.attributes[0].bufferIndex=0;
    vd.layouts[0].stride=stride;
    p.vertexDescriptor=vd;
    MTLRenderPipelineColorAttachmentDescriptor *a=p.colorAttachments[0];
    a.pixelFormat=MTLPixelFormatBGRA8Unorm;
    a.blendingEnabled=!fetch;
    a.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
    a.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    a.sourceAlphaBlendFactor=MTLBlendFactorOne;
    a.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    id<MTLRenderPipelineState> ps=[d newRenderPipelineStateWithDescriptor:p error:&err];
    if(!ps) NSLog(@"%@",err); REQUIRE(ps);return ps;
}
static id<MTLRenderPipelineState> state(id<MTLDevice>d,BOOL fetch) {
    return stateWithStride(d,fetch,8);
}
static void verify(id<MTLTexture> t,unsigned layers) {
    size_t w=t.width,h=t.height;
    unsigned char *p=malloc(w*h*4);REQUIRE(p);
    [t getBytes:p bytesPerRow:w*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
    for(size_t i=0;i<w*h;i++) {
        unsigned char *v=p+4*i;
        int b=256>>layers;
        if(abs(v[0]-b)>1 || v[1] || abs(v[2]-(256-b))>1 || v[3]!=255){
            fprintf(stderr,"Bad pixel %zu,%zu BGRA %d %d %d %d\n",i%w,i/w,v[0],v[1],v[2],v[3]);exit(3);
        }
    }
    free(p);
}
static void compute(id<MTLDevice>d,id<MTLCommandQueue>q){
    NSError *err=nil;
    id<MTLLibrary> lib=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; kernel void add(device uint* a [[buffer(0)]],uint i [[thread_position_in_grid]]){a[i]=a[i]*7u+13u;}" options:nil error:&err];
    REQUIRE(lib);
    id<MTLComputePipelineState> ps=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"add"] error:&err];REQUIRE(ps);
    id<MTLBuffer> b=[d newBufferWithLength:4096*4 options:MTLResourceStorageModeShared];REQUIRE(b);
    unsigned *data=b.contents;for(unsigned i=0;i<4096;i++)data[i]=i;
    id<MTLCommandBuffer> cb=[q commandBuffer];
    id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder];[e setComputePipelineState:ps];[e setBuffer:b offset:0 atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(64,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [e endEncoding];[cb commit];[cb waitUntilCompleted];REQUIRE(!cb.error && cb.status==MTLCommandBufferStatusCompleted);
    for(unsigned i=0;i<4096;i++) REQUIRE(data[i]==i*7+13);
    fprintf(stderr,"compute 4096/4096\n");
}
#include "transitions.inc"
static void verifyOrigin(id<MTLCommandQueue>q,const char *pathExpected){
    REQUIRE(!strcmp(class_getImageName([q class]),pathExpected));
    REQUIRE(!strcmp(class_getImageName(NSClassFromString(@"NVMTLCommandBuffer")),pathExpected));
    unsigned copies=0;
    for(uint32_t i=0;i<_dyld_image_count();i++) {
        const char *path=_dyld_get_image_name(i);
        if(path && strstr(path,"/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"))copies++;
    }
    REQUIRE(copies==1);
}
int main(int argc,char **argv){ @autoreleasepool {
    alarm(75); REQUIRE(argc==5);guard();
    void *image=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);
    if(!image) fprintf(stderr,"%s\n",dlerror()); REQUIRE(image);
    unsigned (*measure)(uint64_t *)=dlsym(image,"nvmtl_rx_measure");
    // Avoid the system device enumerator loading a second copy of the classes.
    io_service_t port=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("NMXAccel"));
    REQUIRE(port);
    id<RXDevice> instance=[NSClassFromString(@"NVMTLDevice") alloc];
    id<MTLDevice>d=(id)[instance initWithAcceleratorPort:port];
    IOObjectRelease(port);
    REQUIRE(d && [d.name containsString:@"7700"] && !strcmp(class_getImageName([d class]),argv[1]));
    id<MTLCommandQueue>q=[d newCommandQueue];REQUIRE(q);
    int frames=atoi(argv[2]),mode=atoi(argv[3]),kind=atoi(argv[4]);
    REQUIRE(frames>=1 && frames<=500 && kind>=0 && kind<=4);
    REQUIRE((mode>=0)==(measure!=NULL));
    if(kind==4){transitions(d,q);mixedBindings(d,q);verifyOrigin(q,argv[1]);guard();return 0;}
    if(kind==0)compute(d,q);
    unsigned w=kind==3?4608:2560,h=kind==3?2592:1440;
    unsigned nx=kind==0?32:kind==1?8:1,ny=kind==0?16:kind==1?4:1;
    unsigned layers=kind<2?2:4;
    id<MTLRenderPipelineState> ps=state(d,kind==1);
    float verts[]={-1,-1,3,-1,-1,3, -1,-1,3,-1,-1,3};
    uint16_t indices[]={0,1,2,0,0,1,2,0};
    id<MTLBuffer> vb=[d newBufferWithBytes:verts length:sizeof verts options:0];
    id<MTLBuffer> ib=[d newBufferWithBytes:indices length:sizeof indices options:0]; REQUIRE(vb&&ib);
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    id<MTLTexture> t=[d newTextureWithDescriptor:td];REQUIRE(t);
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture=t;rp.colorAttachments[0].loadAction=MTLLoadActionClear;
    rp.colorAttachments[0].storeAction=MTLStoreActionStore;
    rp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,1,1);
    uint64_t counts[8]={0};
    if(measure){unsigned active=measure(counts);fprintf(stderr,"requested %d active %u\n",mode,active);REQUIRE(active==mode);}
    puts("frame,encode_us,completed_us");
    for(int f=-6;f<frames;f++) @autoreleasepool {
        if(f%12==0)guard();
        uint64_t start=now();
        id<MTLCommandBuffer> cb=[q commandBuffer];
        id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:rp]; REQUIRE(e);
        [e setRenderPipelineState:ps];[e setVertexBuffer:vb offset:0 atIndex:0];
        for(unsigned y=0;y<ny;y++) {
            if(y) [e setVertexBuffer:vb offset:(y&1)*24 atIndex:0];
            for(unsigned x=0;x<nx;x++) {
                [e setScissorRect:(MTLScissorRect){x*(w/nx),y*(h/ny),w/nx,h/ny}];
                for(unsigned a=0;a<layers;a++) [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16 indexBuffer:ib indexBufferOffset:(y&1)*8];
            }
        }
        [e endEncoding];uint64_t enc=now();[cb commit];[cb waitUntilCompleted];uint64_t done=now();
        if(cb.error)NSLog(@"%@",cb.error);REQUIRE(!cb.error&&cb.status==MTLCommandBufferStatusCompleted);
        if(f>=0)printf("%d,%.3f,%.3f\n",f,(enc-start)/1000.,(done-start)/1000.);
        if(f==-1||f==frames-1)verify(t,layers);
        REQUIRE(done-start<2000000000ULL);
    }
    if(measure) {
        REQUIRE(measure(counts)==mode);
        fprintf(stderr,"counts");for(unsigned i=0;i<8;i++)fprintf(stderr," %llu",(unsigned long long)counts[i]);fprintf(stderr,"\n");
        uint64_t draws=(frames+6)*nx*ny*layers;
        REQUIRE(counts[2]+counts[3]==draws && counts[7]>=draws);
        REQUIRE(counts[0]==((mode&1)?draws-(frames+6):0));
        REQUIRE(counts[1]==((mode&1)?draws-(frames+6)*ny:0) && counts[1]==counts[2]);
        REQUIRE(counts[6]==(kind==1?draws:0) && counts[4]+counts[5]==counts[6]);
        REQUIRE(counts[4]==((kind==1 && (mode&2))?draws-(frames+6):0));
    }
    verifyOrigin(q,argv[1]);
    guard();fprintf(stderr,"PASS %d frames %ux%u kind %d\n",frames,w,h,kind);return 0;
}}
