// SPDX-License-Identifier: MIT
// Host-only model. A trace is optional and can supply expected values only.
#include "PhxHdmiAudio.h"
#include <cassert>
#include <cstdio>
#include <cstring>
#include <map>
#include <set>
using namespace phxhdmi;
using Regs = std::map<unsigned,unsigned>;

struct Model {
    Regs d{{0x16b,0x30},{0x16c,0},{0x16d,1},{0x5856,0x10},{0x5857,0x10000},
           {0x5842,0x800},{0x5847,0x130},{kIndex,0x12}};
    Regs h{{0x56,0x185600f0}};
    unsigned attempts=0, failAt=0;
    bool noClock=false,noPower=false;
    static Model &get(void *ctx) { return *static_cast<Model *>(ctx); }
    static unsigned read(void *ctx, unsigned reg) {
        auto &m=get(ctx);
        return reg==kData?m.h[m.d.at(kIndex)]:m.d[reg];
    }
    static void write(void *ctx, unsigned reg, unsigned v) {
        auto &m=get(ctx);
        static const std::set<unsigned> allowed{
            0x16b,0x16c,0x16d,0x5870,0x5847,0x5838,0x5839,0x583f,0x5845,0x5835,
            0x5856,0x5868,0x5869,0x586a,0x586b,0x586c,0x586d,0x5857,0x585a,0x5859,
            0x5843,0x5842,0x3858,0x3859};
        assert(allowed.count(reg));
        if (++m.attempts==m.failAt) return;
        if (reg==kData) {
            unsigned index=m.d.at(kIndex);
            assert(index==0x54||index==0x25||index==0x28||index==0x3a||
                   index==0x3b||index==0x3e||index==0x3f);
            if (index==kPlug && (v&kEnabled)) {
                assert((m.d[0x5842]&1) && m.d[0x5845]==3 && m.d[0x5859]==0x10);
                assert(m.h[0x28]==0x07070701 && m.h[0x3a]==0x67bfae30);
            }
            m.h[index]=v;
            return;
        }
        if (reg==0x5870) v=(v&~0x100u)|((!m.noClock && (v&1))?0x100:0);
        if (reg==0x5847) v=(v&~0x300u)|((m.noPower || (v&0x30))?0x100:0);
        if (reg==0x5842) { assert(!(v&0x40800000)); v&=~0x04000000u; }
        if (reg==0x5843) v&=~0x80u;
        m.d[reg]=v;
    }
    phxdmub::Io io{this,read,write,nullptr,nullptr,[](void*,unsigned){}};
    void restored() {
        Model baseline;
        for(const auto &v:d)assert(baseline.d[v.first]==v.second);
        for(const auto &v:h)assert(baseline.h[v.first]==v.second);
    }
};

int main(int argc, char **argv) {
    using namespace phxqhd;
    assert(request("qhd-rgb-audio",13)==Rgb100Audio);
    assert(request("qhd-rgb-audio",12)==Off && request("qhd-rgb-audioX",14)==Off);
    assert(request("qhd-rgb",7)==Rgb100 && request("1",1)==Off);
    Model m;
    Audio a{m.io};
    assert(!a.start());
    assert(m.h[0x54]==kEnabled && m.h[0x25]==0x10001 && m.d[kIndex]==0x12);
    assert(m.d[0x16c]==240000 && m.d[0x16d]==4105000 && m.d[0x16b]==0);
    assert(m.d[0x586c]==0x64384000 && m.d[0x586d]==6144 && m.d[0x5842]==0x801);
    assert(m.d[0x5835]==0x300 && m.d[0x5857]==0x11000 && m.d[0x585a]==0x200);
    if(argc==3) {
        unsigned char edid[256];
        FILE *in=fopen(argv[1],"rb"); assert(in && fread(edid,1,256,in)==256); fclose(in);
        assert(stereo(edid,256));
        for(unsigned len=0;len<256;++len) assert(!stereo(edid,len));
        for(unsigned i=132;i<128u+edid[130];i+=1+(edid[i]&31)) {
            if(edid[i]!=0x23 && edid[i]!=0x83) continue;
            for(unsigned j=1;j<=3;++j) {
                unsigned char old=edid[i+j],sum=edid[255];
                ++edid[i+j];--edid[255];
                assert(!stereo(edid,256));
                edid[i+j]=old;edid[255]=sum;
            }
        }
        in=fopen(argv[2],"r"); assert(in);
        unsigned addr,val,n=0;
        while(fscanf(in,"%x %x",&addr,&val)==2) {
            if(m.d[addr]!=val) fprintf(stderr,"Mismatch %x actual %x expected %x\n",addr,m.d[addr],val);
            assert(m.d[addr]==val); ++n;
        }
        fclose(in); assert(n==21);
    }
    const unsigned count=m.attempts;
    assert(a.restore());m.restored();
    // Build 133 on the Lenovo. With samples and clock enable off, three
    // consecutive reads of DIG3_AFMT_CNTL returned 0x100, 0x100, 0.
    for (unsigned status : {0x100u, 0u}) {
        Model idle;
        idle.d[0x5870]=status;
        idle.d[0x5842]=0x04000800;
        idle.d[kIndex]=0x38;
        Audio op{idle.io};
        assert(!op.start());
        assert(idle.d[0x5870]==0x101 && idle.d[0x5842]==0x801);
        assert(idle.h[kPlug]==kEnabled && idle.d[kIndex]==0x38);
        assert(op.restore() && !(idle.d[0x5870]&1) && !(idle.d[0x5842]&1));
        assert(!idle.h[kPlug] && idle.d[kIndex]==0x38);
    }
    for (auto field : Regs{{0x16b,1},{0x16c,1},{0x16d,2},{0x5870,1},
                           {0x5842,1},{0x5859,0x10},{0x5857,0x1000},{0x5835,0x300}}) {
        Model active;
        active.d[0x5870]=0x100;
        active.d[field.first] |= field.second;
        Audio op{active.io};
        assert(op.start() && !active.attempts);
        assert(op.mismatch.reg==field.first && op.observed==active.d[field.first]);
    }
    Model requested;
    requested.d[0x5870]=1; // requested, waiting for the clock
    Audio waiting{requested.io};
    assert(waiting.start() && !requested.attempts && waiting.mismatch.reg==0x5870);
    for(unsigned i=1;i<=count;i++) {
        Model f;f.failAt=i;
        Audio op{f.io};
        const char *err=op.start();
        // Strobes can self-clear immediately, so a lost strobe is not detectable.
        if (!err) assert(f.h[0x54]==kEnabled && f.d[0x5842]==0x801);
        assert(op.restore()); f.restored();
    }
    for(unsigned reg:{0x16b,0x16c,0x16d,0x5870,0x5842,0x5857,0x5859,0x5835,0x3858}) {
        Model busy;busy.d[reg]=~0u; Audio op{busy.io};
        assert(op.start() && !busy.attempts);
    }
    for(int i=0;i<4;i++) {
        Model f; f.noClock=i==0; f.noPower=i==1;
        if(i==2) f.h[kPlug]=kEnabled;
        if(i==3) f.h[0x56]=0x585600f0;
        Regs prev=f.h;
        Audio op{f.io};
        assert(op.start() && op.restore());
        if(i==0) assert(op.mismatch.reg==0x5870 && op.observed==1 && op.mismatch.mask==0x101);
        if(i==1) assert(op.mismatch.reg==0x5847 && op.observed==0x100);
        if(i==2) assert(op.mismatch.reg==kData && op.observed==kEnabled);
        if(i==3) assert(op.mismatch.reg==kData && op.observed==0x585600f0);
        for(const auto &p:prev)assert(f.h[p.first]==p.second);
        f.h=Model().h; f.restored();
    }
    printf("PASS HDMI stereo, isolated requests, %u write fault positions, rollback%s\n",
           count,argc==3?", private EDID and active route":"");
}
