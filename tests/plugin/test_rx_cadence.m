// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Test the real snapshot builder offline, using only a Vulkan descriptor sink.
// Allocate no GPU objects. All mock handles are opaque integers.
#define NVMTL_RX_HOST_TEST 1
#define NVMTL_RX_CADENCE 1
#define NVMTL_RX7700_TUNED 1
#define NVMTL_RX_TIMELINE 1
#import "../../src/metal-plugin/NVMTLDevice.m"
#include <assert.h>
#ifdef NDEBUG
#error Enable assertions for this host test
#endif
@interface AlternateNVMTLFunction : NSObject @end
@implementation AlternateNVMTLFunction @end
@interface OtherWrapper : AlternateNVMTLFunction @end
@implementation OtherWrapper @end

static void stitching(void) {
    SEL selector = @selector(nvmtlAppleFunctionsFor:what:swapped:error:);
    typedef NSArray *(*Invoke)(id,SEL,NSArray *,const char *,NSUInteger *,NSError **);
    Invoke convert = (Invoke)class_getMethodImplementation(NVMTLDevice.class, selector);
    NSObject *ordinary = [NSObject new];
    NSError *error = nil;
    NSUInteger n = 1;
    NSArray *ok = convert(nil,selector,@[ordinary],"host",&n,&error);
    assert(ok.count == 1 && ok[0] == ordinary && !n && !error);
    for (id foreign in @[[AlternateNVMTLFunction new],[OtherWrapper new]]) {
        assert(!convert(nil,selector,@[ordinary,foreign],"host",&n,&error));
        assert([error.domain isEqual:MTLLibraryErrorDomain] &&
               error.code == MTLLibraryErrorCompileFailure && !n);
        error = nil;
    }
}
int nvmtl_test_ubo = 1;
enum { ALL_RX = RX_SPARSE | RX_TEXTURE_TABLE | RX_LOCAL_SETS | RX_FETCH_BIND, LIMIT = 240, BIND_COUNT = 641 };
static unsigned calls, writes, copies, draw;
static int measure;
static uintptr_t descs[LIMIT+1][BIND_COUNT];
static nvk_cmdbuf cmd;
static nvk_pipeline pipe1;
static nvmtl_address_page pg;
static uint64_t ids[NVMTL_TABLES_PER_PAGE][NVMTL_TABLE_BYTES/8];
static nvk_setref refs[LIMIT];
static nvmtl_bindtable table;
static void VKAPI_CALL capture(VkDevice device, uint32_t nw, const VkWriteDescriptorSet *w,
                              uint32_t nc, const VkCopyDescriptorSet *c) {
    ++calls; writes += nw; copies += nc;
    if (measure) return;
    for (; nw; --nw, ++w) {
        assert(w->dstBinding < BIND_COUNT && (uintptr_t)w->dstSet == draw && w->descriptorCount == 1);
        descs[draw][w->dstBinding] = w->pImageInfo ?
            ((uintptr_t)w->pImageInfo->imageView | (uintptr_t)w->pImageInfo->sampler) :
            w->pBufferInfo ? (uintptr_t)w->pBufferInfo->buffer + w->pBufferInfo->offset :
            (uintptr_t)*w->pTexelBufferView;
    }
    for (; nc; --nc, ++c) {
        assert(c->dstBinding == c->srcBinding && c->dstBinding < BIND_COUNT &&
               (uintptr_t)c->srcSet < draw && (uintptr_t)c->dstSet == draw && c->descriptorCount == 1);
        descs[draw][c->dstBinding] = descs[(uintptr_t)c->srcSet][c->srcBinding];
    }
}
static void setup(unsigned mode) {
    rx_cadence = mode;
    memset(&cmd, 0, sizeof cmd);
    memset(&table, 0, sizeof table);
    memset(&pipe1, 0, sizeof pipe1);
    memset(&pg, 0, sizeof pg);
    if (!measure) memset(descs, 0, sizeof descs);
    draw = calls = writes = copies = 0;
    pg.buffer.buf = (void *)0x1010; pg.buffer.map = ids; pg.self = 0x12340000;
    cmd.table = &table; cmd.in_rp = 1; cmd.address_pages = &pg; cmd.address_count = 1;
    cmd.capsets = LIMIT; cmd.sets = refs;
    pipe1.gmask_ok = 1;
    pvkUpdateDescriptorSets = capture;
}
static uintptr_t snap(unsigned st) {
    ++draw;
    assert(draw <= LIMIT && cmd.address_count < NVMTL_TABLES_PER_PAGE && cmd.nsets < cmd.capsets);
    cmd.ndcache = 1; cmd.dcache[0] = (void *)(uintptr_t)draw;
    uintptr_t set = (uintptr_t)nvmtl_snapshot_set_c(&cmd, st, &pipe1);
    assert(set && set <= draw && !cmd.skipped);
    return set;
}
static void sample(unsigned st, unsigned i, uintptr_t id) {
    assert(!nvmtl_bind_slot(&cmd, st, NVMTL_NBUF+i, NVMTL_SLOT_TEX, (void *)id, 0));
    table.s[st][NVMTL_NBUF+i].size = id ? id + 17 : 0;
}
static void enable(unsigned st, unsigned i) {
    pipe1.gmask[st][i/64] |= 1ull << (i%64);
}
static void storage(void) {
    setup(ALL_RX);
    for (unsigned st=0; st<2; ++st) {
        for (unsigned j=0; j<128; ++j)
            assert(!nvmtl_vk_bind_storage_view(&cmd, st, j, (void *)(uintptr_t)(j+1000+st*500)));
        if (!st) assert(!table.chg[1][0] && !table.chg[1][1]);
        assert(table.texgen[st] == 128);
        assert(nvmtl_vk_bind_storage_view(&cmd, st, 128, (void *)1) < 0);
        pipe1.stex_hi[st] = 128;
        enable(st,160);
        assert(!nvmtl_bind_slot(&cmd,st,160,NVMTL_SLOT_SAMP,(void *)0x120,0));
        snap(st);
        enable(st,161);
        uintptr_t k = snap(st);
        if (nvmtl_dirty_only_on()) assert(copies == 129);
        for (unsigned j=0; j<128; ++j) assert(descs[k][480+j] == j+1000+st*500);
        const unsigned indices[] = {0,62,63,64,126,127};
        for (unsigned z=0; z<6; ++z) {
            unsigned j = indices[z];
            assert(!nvmtl_vk_bind_storage_view(&cmd, st, j, (void *)(uintptr_t)(j+5000)));
            uintptr_t next = snap(st);
            assert(next != k && descs[next][480+j] == j+5000);
            k = next;
        }
        copies=0;
    }
}
static void address(void) {
    setup(ALL_RX);
    for (unsigned st=0; st<2; ++st) {
        for (unsigned i=0; i<128; ++i) sample(st, i, i+st*500+1);
        enable(st,192); snap(st);
    }
    uint64_t previous[2][192];
    memcpy(previous, ids[1], sizeof previous);
    for (unsigned z=0; z<220; ++z) {
        unsigned st=z%2, i=((z/2)*71)%128;
        if (z%3) sample(st,i,z%3 == 1 ? 0 : 8181+z);
        else assert(!nvmtl_bind_slot(&cmd,st,32+i,NVMTL_SLOT_TEXBUF,(void *)0x1313,0));
        assert(!nvmtl_bind_slot(&cmd, st, 3, NVMTL_SLOT_BUF, (void *)0x20, 16*z));
        table.s[st][3].address=0x8000;
        unsigned slot = cmd.address_count;
        snap(st);
        uint64_t *a=ids[slot];
        assert(cmd.address_count==slot+1 && a[3]==0x8000+16*z && a[32]==pg.self+slot*NVMTL_TABLE_BYTES);
        assert(cmd.dyn_out[st]==(nvmtl_test_ubo ? slot*NVMTL_TABLE_BYTES : 0));
        for (unsigned j=0;j<128;++j) {
            const nvmtl_slot *s=&table.s[st][32+j];
            assert(a[64+j]==(s->h && s->kind==NVMTL_SLOT_TEX ? s->size : 0));
        }
    }
    assert(!memcmp(previous, ids[1], sizeof previous));
}
static void masked_table(void) {
    // Never let an explicit opt-out, SSBO mode, legacy cache, or dynamic
    // offset path hit the new optimization. Check both stage indices.
    unsigned mode = ALL_RX | (getenv("NVMTL_FASTGATE") ? 0 : RX_MASKED_TABLE);
    for (unsigned st = 0; st < 2; ++st) {
        setup(mode);
        enable(st, 192);
        enable(st, 32);
        sample(st, 0, 100);
        uintptr_t first = snap(st);
        pipe1.gmask[st][0] = 0;
        sample(st, 0, 101);
        uintptr_t next = snap(st);
        if (nvmtl_test_ubo && !nvmtl_dynbuf() && !nvmtl_setcache_on() &&
            (nvmtl_fastgate_on() || (mode & RX_MASKED_TABLE))) {
            assert(first == next && calls == 1);
            assert(ids[1][64] == 117 && ids[2][64] == 118);
            assert(cmd.dyn_out[st] == 2 * NVMTL_TABLE_BYTES);
        } else if (!nvmtl_setcache_on()) assert(first != next);
        enable(st, 32);
        uintptr_t direct = snap(st);
        assert(direct != first && descs[direct][32] == 101);
        sample(st, 0, 102);
        direct = snap(st);
        assert(descs[direct][32] == 102);
        pipe1.gmask[st][0] = 0;
        pg.buffer.buf = (void *)0x2020;
        sample(st, 127, 103);
        assert(snap(st) != direct && ids[cmd.address_count-1][191] == 120);
    }
    if (nvmtl_fastgate_on() || nvmtl_setcache_on()) return;
    for (int exclude = 0; exclude < 7; ++exclude) {
        setup(mode);
        enable(0, 192);
        switch (exclude) {
            case 0: cmd.in_rp = 0; break;
            case 1: rx_cadence = ALL_RX; break;
            case 2: pipe1.tbany = 1; break;
            case 3: pipe1.stex_hi[0] = 1; break;
            case 4: pipe1.bmask_ok = 1; pipe1.bmask[3] = 1; break;
            case 5: enable(0, 0); break;
            case 6: pipe1.gmask[0][3] = 0; enable(0, 160); break;
        }
        sample(0, 2, 100);
        uintptr_t old = snap(0);
        sample(0, 2, 101);
        assert(snap(0) != old);
    }
}
static void reuse(void) {
    setup(ALL_RX);
    enable(0,32); enable(0,192);
    sample(0,0,0x100); uintptr_t a=snap(0);
    int key=nvmtl_rx_set_index(&table,0,pipe1.gmask[0]);
    sample(0,0,0x200); uintptr_t b=snap(0);
    sample(0,0,0x100); uintptr_t c=snap(0);
    int cached=nvmtl_test_ubo && !nvmtl_dynbuf() && !nvmtl_setcache_on();
    assert(a!=b && descs[c][32]==0x100 && descs[b][32]==0x200);
    if (cached) assert(a==c && calls==2 && cmd.dyn_out[0]==3*NVMTL_TABLE_BYTES);
    if (!nvmtl_test_ubo) assert(c!=a);
    sample(0,0,0x200); snap(0);
    pg.buffer.buf=(void *)0x2020;
    sample(0,0,0x100); uintptr_t d=snap(0);
    assert(d!=a && descs[d][640]==0x2020+(nvmtl_test_ubo?0:5*NVMTL_TABLE_BYTES));
    if (!cached) return;
    for (unsigned i=1; i<65536; ++i) {
        if (i==0x100) continue;
        sample(0,0,i);
        if (nvmtl_rx_set_index(&table,0,pipe1.gmask[0])!=key) continue;
        uintptr_t e=snap(0); assert(e!=d && descs[e][32]==i);
        sample(0,0,0x200); snap(0);
        refs[table.key[0][key].idx].set=NULL;
        sample(0,0,i); assert(snap(0)!=e);
        return;
    }
    assert(0);
}
static void sparse(void) {
    for (int variant=0;variant<4;++variant) {
        setup(ALL_RX); uint32_t rng=0x71632;
        for (unsigned st=0;st<2;++st) {
            for (unsigned j=0;j<128;++j) sample(st,j,1000+j);
            for (unsigned j=160;j<192;++j)
                assert(!nvmtl_bind_slot(&cmd,st,j,NVMTL_SLOT_SAMP,(void *)(uintptr_t)(1000+j-32),0));
        }
        for (unsigned z=0;z<200;++z) {
            unsigned st=z%2;
            memset(pipe1.gmask,0,sizeof pipe1.gmask);
            for (unsigned i=32;i<=192;++i) {
                rng = rng*1664525u+1013904223u;
                if (variant==0 ? z%161==i-32 : variant==1 || !(rng>>(variant==2?31:27))) enable(st,i);
            }
            sample(st, z%128, 6000+z);
            uintptr_t k=snap(st);
            for (unsigned i=32;i<192;++i) if (NVMTL_E78_HAS(pipe1.gmask[st],i))
                assert(descs[k][i]==(uintptr_t)table.s[st][i].h);
        }
    }
}
static void exclusions(void) {
    // Non-graphics, unknown resource kinds and unproven masks bypass direct reuse.
    if (nvmtl_setcache_on()) return;
    for (unsigned variant=0; variant<5; ++variant) {
        setup(ALL_RX);
        enable(0,32);
        if (variant==0) cmd.in_rp=0;
        if (variant==1) pipe1.tbany=1;
        if (variant==2) { pipe1.bmask_ok=1; pipe1.bmask[0]=1ull<<32; }
        if (variant==3) {
            for(unsigned i=1;i<9;++i) {enable(0,32+i); sample(0,i,0x900+i);}
        }
        if (variant==4) {
            pipe1.stex_hi[0]=1;
            assert(!nvmtl_vk_bind_storage_view(&cmd,0,0,(void *)0x2020));
        }
        for (unsigned z=0;z<3;++z) {
            sample(0,0,z%2 ? 0x101 : 0x202);
            snap(0);
        }
        assert(calls==3);
    }
    // A repeated handle with a new byte offset changes descriptor identity.
    if (nvmtl_dynbuf()) return;
    setup(ALL_RX);
    enable(0,1); enable(0,32);
    for (unsigned z=0;z<120;++z) {
        unsigned offset=(z%17)*16;
        assert(!nvmtl_bind_slot(&cmd,0,1,NVMTL_SLOT_BUF,(void *)0x1000,offset));
        table.s[0][1].size=4096;
        sample(0,0,100+z%2);
        uintptr_t k=snap(0);
        assert(descs[k][1]==0x1000+offset && descs[k][32]==100+z%2);
    }
}
static unsigned fetch_binds, fetch_barriers;
static void VKAPI_CALL count_bind(VkCommandBuffer cb,VkPipelineBindPoint bp,VkPipelineLayout layout,
                                  uint32_t first, uint32_t n,const VkDescriptorSet *sets,
                                  uint32_t no,const uint32_t *offsets) {
    assert(bp==VK_PIPELINE_BIND_POINT_GRAPHICS);
    if (first==NVMTL_FETCH_SET) {
        assert(n==1 && (void *)sets[0]==cmd.rx.fetch);
        ++fetch_binds;
    }
}
static void VKAPI_CALL count_barrier(VkCommandBuffer cb,VkPipelineStageFlags src,VkPipelineStageFlags dst,
                                     VkDependencyFlags dep,uint32_t n,const VkMemoryBarrier *mb,
                                     uint32_t nb,const VkBufferMemoryBarrier *b,
                                     uint32_t ni,const VkImageMemoryBarrier *im) {
    assert(n==1 && mb->srcAccessMask==VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT &&
           mb->dstAccessMask==VK_ACCESS_INPUT_ATTACHMENT_READ_BIT);
    ++fetch_barriers;
}
static void fetch_test(void) {
    for (unsigned pass=0;pass<2;++pass) {
        setup(pass ? ALL_RX : 0);
        measure=1; fetch_binds=fetch_barriers=0;
        rx_modes=RX_FETCH|RX_BIND;
        pvkCmdBindDescriptorSets=count_bind;
        pvkCmdPipelineBarrier=count_barrier;
        pipe1.fetch_mask=cmd.rx.fetch_mask=1;
        cmd.rx.fetch=(void *)0x103; pipe1.layout=(void *)0x91;
        cmd.ndcache=32;
        for (unsigned j=0;j<32;++j) cmd.dcache[j]=(void *)(uintptr_t)(j+1);
        for (unsigned j=0;j<80;++j) {
            if (j==20) pipe1.layout=(void *)0x92;
            if (j==40) pipe1.fetch_mask=0;
            if (j==41) pipe1.fetch_mask=1;
            nvmtl_vk_cmd_bind_set(&cmd,&pipe1);
            assert(!cmd.nobind && cmd.ndcache);
        }
        assert(fetch_binds==(pass ? 3 : 79) && fetch_barriers==79);
        measure=0;
    }
}
static void timeline(void) {
    setup(ALL_RX);
    uint64_t misses=0;
    nvmtl_rx_record rows[RX_TRACE_CAPACITY];
    assert(!nvmtl_rx_timeline_read(rows,1,&misses) && !misses);
    cmd.timing=(nvmtl_gpu_interval){.clock={.gpu_tick=10,.uptime_ns=2000,.uncertainty_ns=4,
        .valid_bits=64,.period_ns=1,.valid=1},.start_tick=12,.end_tick=45,.host_before_ns=1900,
        .host_after_ns=2100,.valid=1};
    cmd.rx_trace=(nvmtl_rx_record){.ticket=31,.surface=88,.begin=1800,.wake=2099};
    nvmtl_rx_finish_record(&cmd,RX_TRACE_SUCCESS);
    nvmtl_rx_finish_record(&cmd,RX_TRACE_FENCE_FAILED);
    cmd.timing.valid=0;
    nvmtl_rx_finish_record(&cmd,RX_TRACE_SUCCESS);
    assert(nvmtl_rx_timeline_read(rows,3,&misses)==3 && !misses);
    assert(rows[0].gpu_start==2002 && rows[0].gpu_end==2035 && rows[0].uncertainty==4);
    assert(rows[0].wake==2099 && rows[0].surface==88);
    assert(rows[1].status==RX_TRACE_FENCE_FAILED && !rows[1].gpu_end);
    assert(rows[2].status==RX_TRACE_SUCCESS && !rows[2].gpu_start);
    pthread_mutex_lock(&rx_trace_lock);
    nvmtl_rx_finish_record(&cmd,RX_TRACE_SUCCESS);
    assert(!nvmtl_rx_timeline_read(rows,1,&misses) && misses==1);
    pthread_mutex_unlock(&rx_trace_lock);
    for (unsigned i=0;i<RX_TRACE_CAPACITY+7;++i) {
        cmd.rx_trace.ticket=i;
        nvmtl_rx_finish_record(&cmd,RX_TRACE_SUCCESS);
    }
    assert(nvmtl_rx_timeline_read(rows,1,&misses)==1 && rows[0].ticket==7 && misses==8);
    assert(nvmtl_rx_timeline_read(rows,RX_TRACE_CAPACITY,&misses)==RX_TRACE_CAPACITY-1);
    for (unsigned i=0;i<RX_TRACE_CAPACITY-1;++i) assert(rows[i].ticket==8+i);
    assert(!nvmtl_rx_timeline_read(rows,1,&misses) && misses==8);
}
// Runs the same calls with the three optimizations disabled/enabled. Time
// CPU-side encoding only. The sink counts updates without doing driver work.
static void benchmark(void) {
    static const char *const names[] = {"alternating","streaming","dense","table","steady","mixed"};
    measure = 1;
    printf("pattern,round,mode,ns_per_draw,updates,writes,copies\n");
    for (unsigned round=0;round<34;++round) for (unsigned test=0;test<6;++test)
        for (unsigned pass=0;pass<2;++pass) {
            unsigned mode = (pass ^ (round%2)) ? ALL_RX : 0;
            uint64_t elapsed = 0;
            unsigned total=0, nwrite=0, ncopy=0;
            for (unsigned rep=0;rep<60;++rep) {
                setup(mode);
                for (unsigned i=0;i<128;++i) sample(0,i,4096+i);
                if (test != 3) {
                    enable(0,32); enable(0,159); enable(0,160);
                    assert(!nvmtl_bind_slot(&cmd,0,160,NVMTL_SLOT_SAMP,(void *)0x900,0));
                }
                if (test == 2) for (unsigned i=32;i<160;++i) enable(0,i);
                enable(0,192);
                uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                for (unsigned j=0;j<LIMIT;++j) {
                    if (test==3) {
                        assert(!nvmtl_bind_slot(&cmd,0,0,NVMTL_SLOT_BUF,(void *)0x90,16*j));
                        table.s[0][0].address=4096;
                    } else if (test!=4) {
                        unsigned id=test==0 ? j%2 : test==5 ? ((j%13) ? j%5 : j+20) : j;
                        sample(0,0,0x100+id*0x100);
                    }
                    snap(0);
                }
                elapsed += clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
                total+=calls; nwrite+=writes; ncopy+=copies;
            }
            if (round>=2) printf("%s,%u,%u,%.3f,%u,%u,%u\n",names[test],round-2,mode,
                                 (double)elapsed/(LIMIT*60),total,nwrite,ncopy);
        }
}
int main(int argc, char **argv) {
    @autoreleasepool {
        nvmtl_test_ubo = !getenv("RX_TEST_SSBO");
        if (argc==2 && !strcmp(argv[1],"--bench")) { benchmark(); return 0; }
        stitching(); storage(); address(); masked_table(); reuse(); sparse(); exclusions(); timeline(); fetch_test();
        printf("PASS storage, immutable address snapshots, exact reuse, sparse/dense masks, exclusions, timing ring, fetch barriers (ubo %d dyn %u fast %d legacy %d)\n",
               nvmtl_test_ubo,nvmtl_dynbuf(),nvmtl_fastgate_on(),nvmtl_setcache_on());
        return 0;
    }
}
