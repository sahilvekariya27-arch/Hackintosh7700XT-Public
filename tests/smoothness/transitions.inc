// Every pair draws the full target once and a degenerate triangle once.
// A stale handle, offset or type therefore changes the final color.
static void transitions(id<MTLDevice>d,id<MTLCommandQueue>q){
    id<MTLRenderPipelineState> fixed=state(d,NO),fetch=state(d,YES);
    float pos[]={-1,-1,3,-1,-1,3,0,0,0,0,0,0};
    float zero[12]={0};
    uint16_t indices[]={0,1,2,0,0,0,0,0,1,2,0,0};
    uint16_t none[12]={0};
    uint32_t wide[]={0,1,2};
    id<MTLBuffer> v=[d newBufferWithBytes:pos length:sizeof pos options:0];
    id<MTLBuffer> z=[d newBufferWithBytes:zero length:sizeof zero options:0];
    id<MTLBuffer> a=[d newBufferWithBytes:indices length:sizeof indices options:0];
    id<MTLBuffer> b=[d newBufferWithBytes:none length:sizeof none options:0];
    id<MTLBuffer> w=[d newBufferWithBytes:wide length:sizeof wide options:0];
    REQUIRE(v&&z&&a&&b&&w);
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:128 height:64 mipmapped:NO];
    td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    id<MTLTexture> textures[8];
    id<MTLCommandBuffer> cb=[q commandBuffer];
    for(unsigned i=0;i<8;i++){
        textures[i]=[d newTextureWithDescriptor:td];REQUIRE(textures[i]);
        MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture=textures[i];
        rp.colorAttachments[0].loadAction=MTLLoadActionClear;
        rp.colorAttachments[0].storeAction=MTLStoreActionStore;
        rp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,1,1);
        id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:rp]; REQUIRE(e);
        [e setRenderPipelineState:i<5?fixed:fetch];
        for(unsigned j=0;j<2;j++){
            [e setVertexBuffer:(i==0&&j)?z:v offset:(i==1&&j)?24:0 atIndex:0];
            id<MTLBuffer> ib=i==4?w:(i==2&&j)?b:a;
            // The same 32-bit sequence begins with uint16 values 0,0,1.
            [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3
               indexType:(i==4&&j)?MTLIndexTypeUInt32:MTLIndexTypeUInt16
               indexBuffer:ib indexBufferOffset:(i==3&&j)?8:0];
        }
        [e endEncoding];
    }
    [cb commit];[cb waitUntilCompleted];REQUIRE(!cb.error && cb.status==MTLCommandBufferStatusCompleted);
    for(unsigned i=0;i<8;i++) verify(textures[i],i<5?1:2);
    fprintf(stderr,"PASS changed vertex and index handles, offsets, index type, eight targets and fetch pass resets\n");
}

// Stride 8 covers all pixels, stride 16 repeats the third vertex.
// A stale index or primitive topology also changes at least one pixel.
static void mixedBindings(id<MTLDevice>d,id<MTLCommandQueue>q){
    id<MTLRenderPipelineState> fixed=state(d,NO);
    id<MTLRenderPipelineState> dyn=stateWithStride(d,NO,MTLBufferLayoutStrideDynamic);
    const float pos[]={-1,-1,3,-1,-1,3,0,0,-1,3};
    const float quad[]={-1,-1,1,-1,-1,1,1,1};
    const uint16_t indices[]={0,1,2,3,0,0,0,0};
    const MTLDrawIndexedPrimitivesIndirectArguments args={3,1,0,0,0};
    id<MTLBuffer> v=[d newBufferWithBytes:pos length:sizeof pos options:0];
    id<MTLBuffer> u=[d newBufferWithBytes:quad length:sizeof quad options:0];
    id<MTLBuffer> a=[d newBufferWithBytes:indices length:sizeof indices options:0];
    id<MTLBuffer> ind=[d newBufferWithBytes:&args length:sizeof args options:0];
    REQUIRE(v&&u&&a&&ind);
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:128 height:64 mipmapped:NO];
    td.storageMode=MTLStorageModeShared;
    td.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    id<MTLTexture> t[4];
    id<MTLCommandBuffer> cb=[q commandBuffer];
    for(unsigned i=0;i<4;i++){
        t[i]=[d newTextureWithDescriptor:td];REQUIRE(t[i]);
        MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture=t[i];
        rp.colorAttachments[0].loadAction=MTLLoadActionClear;
        rp.colorAttachments[0].storeAction=MTLStoreActionStore;
        rp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,1,1);
        id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:rp]; REQUIRE(e);
        [e setRenderPipelineState:i<2?dyn:fixed];
        if(i<2){
            for(unsigned j=0;j<3;j++){
                if(i==1 && j==1)[e setRenderPipelineState:fixed];
                if(i==1 && j==2)[e setRenderPipelineState:dyn];
                if(i==1 && j==1)[e setVertexBuffer:v offset:0 atIndex:0];
                else [e setVertexBuffer:v offset:0 attributeStride:(i==0 && j!=1)?8:16 atIndex:0];
                [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16 indexBuffer:a indexBufferOffset:0];
            }
        }else if(i==2){
            [e setVertexBuffer:v offset:0 atIndex:0];
            for(unsigned j=0;j<4;j++){
                if(j>0 && j<3)
                    [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt16 indexBuffer:a indexBufferOffset:8 indirectBuffer:ind indirectBufferOffset:0];
                else
                    [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16 indexBuffer:a indexBufferOffset:0];
            }
        }else{
            [e setVertexBuffer:u offset:0 atIndex:0];
            [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16 indexBuffer:a indexBufferOffset:8];
            [e drawIndexedPrimitives:MTLPrimitiveTypeTriangleStrip indexCount:4 indexType:MTLIndexTypeUInt16 indexBuffer:a indexBufferOffset:0];
        }
        [e endEncoding];
    }
    [cb commit];[cb waitUntilCompleted];REQUIRE(!cb.error && cb.status==MTLCommandBufferStatusCompleted);
    for(unsigned i=0;i<4;i++) verify(t[i],i==0||i==2?2:1);
    fprintf(stderr,"PASS dynamic stride, pipeline switch, direct to indirect to direct and triangle to strip\n");
}
