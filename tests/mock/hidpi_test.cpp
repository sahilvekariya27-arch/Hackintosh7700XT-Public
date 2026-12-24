// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#include "../../src/vermilion-accel/accel/phxhidpi_row.h"
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <vector>
#include <sys/mman.h>
#include <unistd.h>
using namespace phxhidpi;
struct Guard {
    size_t len;
    uint8_t *data;
    explicit Guard(size_t bytes) : len(bytes) {
        assert(!(len % getpagesize()));
        data = (uint8_t *)mmap(nullptr,len+getpagesize(),PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);
        assert(data!=MAP_FAILED && !mprotect(data+len,getpagesize(),PROT_NONE));
    }
    ~Guard() { munmap(data,len+getpagesize()); }
};
// Independent integer bilinear reference. The two rounding steps match PMULHRSW
// followed by a rounded shift by 6. No SIMD weights or table used.
static unsigned sample(unsigned pos, unsigned n, unsigned size) {
    return (uint32_t)(((pos+0.5)*n/size - 0.5)*64);
}
static uint32_t reference(const uint32_t *s, unsigned stride, unsigned u, unsigned v, bool ten) {
    const uint32_t *t=s+stride*(v>>6)+(u>>6);
    unsigned a=u&63,b=v&63,result=ten?0xff000000:0;
    for (unsigned c=0; c<(ten?3u:4u); ++c) {
        auto p=[&](unsigned i) { return (t[i] >> (ten?10*c+2:8*c)) & 255; };
        unsigned upper=(64-a)*p(0)+a*p(1), lower=(64-a)*p(stride)+a*p(stride+1);
        result |= (((upper*(64-b)+lower*b+32)/64 + 32)/64) << (8*c);
    }
    return result;
}
int main(int argc,char **) {
    const unsigned want[][2]={{1280,720},{1707,960},{1920,1080},{2048,1152},{2304,1296}};
    assert(capacity==47775744u);
    assert(count==5 && !lookup(0) && !lookup(2) && !lookup(0x80001001));
    assert(!fits(1,1,0,8) && !fits(~0u,~0u,~0u,~0ull));
    for (unsigned i=0; i<count; ++i) {
        const Mode &m=modes[i];
        assert(lookup(m.id)==&m && m.w==2*want[i][0] && m.h==2*want[i][1]);
        assert(m.bytes()<=capacity && m.pitch()>=4*m.w && !(m.pitch()%256));
        const unsigned f=tag|m.id;
        assert(!source(f,1,m.w,m.h,width,height) && !source(0,0,m.w,m.h,width,height));
        assert(!source(f,0,m.w-1,m.h,width,height) && !source(f,0,m.w,m.h,width-1,height));
        assert(!source(0x52540001,0,m.w,m.h,width,height));
        if (!i) { assert(!source(f,0,m.w,m.h,width,height)); continue; }
        assert(source(f,0,m.w,m.h,width,height)==&m);
        Plan plan;
        plan.init(m);
        for (unsigned j=0; j<width/2; ++j) {
            const Pair &p=plan.pairs[j];
            assert(p.offset+16<=m.w*4 && !(p.offset&3));
            for (auto a:p.shuffle) assert(a<16);
        }
        assert(useNineFifths(m.w,plan.pairs,width*4) == (m.w==4608));
        if (m.w==4608) {
            for (unsigned j=0;j<width/2;++j) {
                const Pair &p=plan.pairs[j];
                assert(p.offset == 4*((18*j+2)/5));
                assert(!memcmp(p.weights,plan.pairs[j%5].weights,sizeof p.weights));
                assert(!memcmp(p.shuffle,plan.pairs[j%5==1 ? 1 : 0].shuffle,sizeof p.shuffle));
            }
        }
        for (auto t:plan.rows) assert(t.i+1<m.h && t.fraction<64);
        const unsigned stride=m.pitch(), out=width*4;
        Guard in(m.bytes()), dest((uint64_t)height*out);
        const uint64_t bytes=(uint64_t)stride*m.h;
        uint8_t *s=in.data+in.len-bytes;
        uint32_t seed=17;
        for (unsigned j=0; j<bytes/4; ++j) ((uint32_t *)s)[j]=(seed=1664525u*seed+1013904223u);
        const auto &wrong = modes[i == 1 ? 2 : 1];
        assert(!copy(plan,wrong,s,stride,bytes,dest.data,out,dest.len,false));
        assert(!copy(plan,m,nullptr,stride,bytes,dest.data,out,dest.len,false));
        assert(!copy(plan,m,s,stride,bytes,dest.data,out-8,dest.len,false));
        assert(!copy(plan,m,s,stride,bytes-1,dest.data,out,dest.len,false));
        assert(!copy(plan,m,s,stride,bytes,dest.data,out,dest.len-1,false));
        assert(!copy(plan,m,s,stride,bytes,dest.data+4,out,dest.len,false));
        assert(!copy(plan,m,s,m.w*4-4,bytes,dest.data,out,dest.len,false));
        for (bool ten:{false,true}) {
            std::vector<double> ms;
            for (int it=0; it<(argc>1?16:1); ++it) {
                const auto t=std::chrono::steady_clock::now();
                assert(copy(plan,m,s,stride,bytes,dest.data,out,dest.len,ten));
                ms.push_back(std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-t).count());
            }
            std::sort(ms.begin(),ms.end());
            for (unsigned y=0;y<height;++y) for (unsigned x=0;x<width;++x) {
                auto val=reference((const uint32_t *)s,stride/4,sample(x,m.w,width),sample(y,m.h,height),ten);
                auto got=((uint32_t *)dest.data)[y*width+x];
                if (got!=val) { printf("FAIL (%u,%u) %08x vs %08x\n",x,y,got,val);return 1; }
            }
            if (m.w==4608) {
                // A pitch or a base that is only eight-byte aligned must use
                // the generic row. Check both and the padded fast path.
                for (unsigned padding:{0u,8u,16u}) {
                    constexpr uint8_t sentinel=0xdb;
                    const unsigned offset=padding ? 0 : 8, dp=out+padding;
                    std::vector<uint8_t> padded((size_t)dp*height+32,sentinel);
                    uint8_t *start=padded.data()+offset;
                    assert(useNineFifths(m.w,start,dp)==(padding==16));
                    assert(copy(plan,m,s,stride,bytes,start,dp,(size_t)dp*height,ten));
                    for (unsigned y=0;y<height;++y) {
                        const uint8_t *r=start+y*dp;
                        assert(!memcmp(r,dest.data+y*out,out));
                        for (unsigned x=out;x<dp;++x) assert(r[x]==sentinel);
                    }
                    for (unsigned x=0;x<offset;++x) assert(padded[x]==sentinel);
                    for (size_t x=offset+(size_t)dp*height;x<padded.size();++x)
                        assert(padded[x]==sentinel);
                }
            }
            printf("PASS %ux%u %s median %.3f ms\n",m.w,m.h,ten?"L10R":"BGRA",ms[ms.size()/2]);
        }
    }
}
