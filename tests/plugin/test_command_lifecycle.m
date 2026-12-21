// Run in the desktop session on macOS with the plugin under test.
// xcrun clang -O2 -fobjc-arc -framework Foundation -framework Metal \
//   tests/plugin/test_command_lifecycle.m -o /tmp/test_command_lifecycle
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #expr); exit(1); } } while (0)

static void checkFunctions(id<MTLDevice> device) {
    NSError *error = nil;
    NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "constant uint scale [[function_constant(0)]];\n"
        "kernel void apply(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]])"
        "{ out[i] = scale + i; }";
    id<MTLLibrary> lib = [device newLibraryWithSource:src options:nil error:&error];
    CHECK(lib && !error);
    dispatch_group_t pending = dispatch_group_create();
    for (unsigned i = 1; i <= 12; ++i) @autoreleasepool {
        unsigned expected = 5 + i % 3;
        MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
        [values setConstantValue:&expected type:MTLDataTypeUInt withName:@"scale"];
        MTLFunctionDescriptor *desc = [MTLFunctionDescriptor functionDescriptor];
        desc.name = @"apply";
        desc.constantValues = values;
        dispatch_group_enter(pending);
        void (^done)(id<MTLFunction>, NSError *) = ^(id<MTLFunction> f, NSError *issue) {
            @autoreleasepool {
                CHECK(!NSThread.isMainThread && f && !issue);
                NSError *err = nil;
                id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:f error:&err];
                CHECK(pipeline && !err);
                id<MTLCommandQueue> queue = [device newCommandQueue];
                id<MTLCommandBuffer> cb = [queue commandBuffer];
                id<MTLBuffer> out = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                CHECK(cb && out && enc);
                [enc setComputePipelineState:pipeline];
                [enc setBuffer:out offset:0 atIndex:0];
                [enc dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];
                CHECK(!cb.error);
                for (int j = 0; j < 64; ++j) CHECK(((uint32_t *)out.contents)[j] == expected + j);
            }
            dispatch_group_leave(pending);
        };
        if (i % 2) [lib newFunctionWithDescriptor:desc completionHandler:done];
        else [lib newFunctionWithName:@"apply" constantValues:values completionHandler:done];
        // The API takes a snapshot even when the caller reuses the objects immediately.
        [values reset];
        desc.name = @"unknown";
    }
    dispatch_group_enter(pending);
    [lib newFunctionWithName:@"missing" constantValues:[MTLFunctionConstantValues new]
           completionHandler:^(id<MTLFunction> f, NSError *err) {
        CHECK(!NSThread.isMainThread && !f && err);
        dispatch_group_leave(pending);
    }];
    CHECK(dispatch_group_wait(pending, dispatch_time(DISPATCH_TIME_NOW, 15*NSEC_PER_SEC)) == 0);
}

static void checkCommands(id<MTLDevice> device) {
    id<MTLCommandQueue> q = [device newCommandQueueWithMaxCommandBufferCount:3];
    CHECK(q);
    id<MTLCommandBuffer> following;
    @autoreleasepool {
        id<MTLCommandBuffer> __attribute__((objc_precise_lifetime)) unused = [q commandBuffer];
        CHECK(unused);
        [unused enqueue];
        following = [q commandBuffer];
        CHECK(following);
        [following commit];
    }
    [following waitUntilCompleted];
    CHECK(following.status == MTLCommandBufferStatusCompleted);
    for (int i = 0; i < 256; ++i) @autoreleasepool {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        CHECK(cb);
        __block int scheduled = 0, completed = 0;
        int ns = i % 4, nc = (i / 4) % 4;
        for (int j = 0; j < ns; j++) {
            [cb addScheduledHandler:^(id<MTLCommandBuffer> b) {
                CHECK(scheduled == j && completed == 0);
                scheduled++;
            }];
        }
        for (int j = 0; j < nc; j++) {
            [cb addCompletedHandler:^(id<MTLCommandBuffer> b) {
                CHECK(scheduled == ns && completed == j && !b.error);
                completed++;
            }];
        }
        [cb commit];
        [cb waitUntilScheduled];
        CHECK(scheduled == ns);
        [cb waitUntilCompleted];
        CHECK(completed == nc && cb.status == MTLCommandBufferStatusCompleted);
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        alarm(30);
        // Optionally test a staged bundle in this process without installing it.
        if (argc == 2) CHECK(dlopen(argv[1], RTLD_NOW | RTLD_LOCAL));
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        CHECK(device && [NSStringFromClass([device class]) hasPrefix:@"NVMTL"]);
        if (argc == 2) CHECK(!strcmp(class_getImageName([device class]), argv[1]));
        dispatch_apply(16, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
            @autoreleasepool {
                MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                           width:64+i height:64 mipmapped:NO];
                CHECK([device newTextureWithDescriptor:td]);
            }
        });
        checkCommands(device);
        checkFunctions(device);
        puts("PASS parallel textures, abandoned enqueue, 256 handler batches and async function snapshots");
    }
    return 0;
}
