// SPDX-License-Identifier: MIT
// Exercise the real framebuffer callback against a small IORegistry model.
#include <cassert>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>
#include <cstdint>

struct OSObject { virtual ~OSObject() = default; };
struct OSNumber : OSObject {
    unsigned n;
    explicit OSNumber(unsigned value) : n(value) {}
    unsigned unsigned32BitValue() const { return n; }
};
struct OSData : OSObject {
    std::vector<uint8_t> bytes;
    unsigned getLength() const { return bytes.size(); }
    const void *getBytesNoCopy() const { return bytes.data(); }
    bool isEqualTo(const void *v, unsigned n) const {
        return n==bytes.size() && !memcmp(v,bytes.data(),n);
    }
    bool isEqualTo(OSObject *o) const {
        auto *other=dynamic_cast<OSData *>(o);
        return other && bytes==other->bytes;
    }
};
struct IONotifier {};
static OSObject yes;
static OSObject *const kOSBooleanTrue=&yes;
struct IOService {
    IOService *provider=nullptr;
    std::map<std::string,OSObject *> props;
    OSData pin;
    std::string fail, status;
    unsigned writes=0;
    IOService *getProvider(){ return provider; }
    OSObject *getProperty(const char *k){ return props.count(k) ? props.at(k) : nullptr; }
    OSObject *copyProperty(const char *k){ return getProperty(k); }
    void removeProperty(const char *k){ props.erase(k); }
    bool setProperty(const char *k,OSObject *v) {
        ++writes;
        if (fail==k) return false;
        props[k]=v;
        return true;
    }
    bool setProperty(const char *k,uint8_t *v,unsigned len) {
        pin.bytes.assign(v,v+len);
        return setProperty(k,&pin);
    }
    void setProperty(const char *k,const char *v) {
        assert(!strcmp(k,"phx-hdmi-framebuffer"));
        status=v;
    }
};
#define OSDynamicCast(T,o) dynamic_cast<T *>(o)
#define OSSafeReleaseNULL(o) ((o)=nullptr)
#include "PhxHdmiRoute.h"

int main(int argc,char **argv) {
    OSData edid, other;
    edid.bytes.resize(256);
    if (argc==2) {
        FILE *f=fopen(argv[1],"rb");
        assert(f && fread(edid.bytes.data(),1,256,f)==256);
        fclose(f);
    } else {
        auto *p=edid.bytes.data();
        const uint8_t id[]={0,255,255,255,255,255,255,0,0x30,0xae,0xbf,0x67};
        const uint8_t timing[]={0x56,0x5e,0,0xa0,0xa0,0xa0,0x29,0x50,48,32,0x35,0,0,0,0,0,0,0x1a};
        const uint8_t cta[]={2,3,23,0x40,0x67,0xd8,0x5d,0xc4,1,84,128,0,0xe2,0,0x40,
                             0x23,9,7,7,0x83,1,0,0};
        memcpy(p,id,sizeof id); memcpy(p+54,timing,sizeof timing); p[126]=1;
        memcpy(p+128,cta,sizeof cta); memcpy(p+151,timing,sizeof timing);
        p[151]=0x5a; p[152]=0xa0; p[157]=70;
        for(unsigned j=0;j<2;++j)
            for(unsigned i=0;i<127;++i) p[128*j+127]-=p[128*j+i];
    }
    assert(phxhdmi::stereo(edid.bytes.data(),256));
    other.bytes={0,1,3,0};
    for(unsigned scenario=0;scenario<11;++scenario) {
        IOService gpu,owner,nub,fb;
        owner.provider=&gpu; nub.provider=&gpu; fb.provider=&nub;
        OSNumber head(0),src(16);
        fb.props={{"phx-edid",&edid},{"phx-edid-src",&src},{"phx-edid-live",kOSBooleanTrue},
                  {"IOFBDependentIndex",&head}};
        switch(scenario) {
            case 1: head.n=1; break;
            case 2: nub.provider=&owner; break;
            case 3: fb.props.erase("phx-edid-live"); break;
            case 4: src.n=17; break;
            case 5: fb.props["phx-edid"]=&other; break;
            case 6: fb.props["audio-codec-info"]=&other; break;
            case 7: fb.props["IODisplayEDID"]=&other; break;
            case 8: fb.fail="audio-codec-info"; break;
            case 9: fb.fail="IODisplayEDID"; break;
            case 10: fb.props.erase("phx-edid"); break;
        }
        const auto before=fb.props;
        assert(phxhdmi::framebufferPublished(&owner,nullptr,&fb,nullptr));
        if (!scenario) {
            assert(fb.getProperty("IODisplayEDID")==&edid);
            assert(fb.getProperty("audio-codec-info")==&fb.pin);
            assert(fb.pin.bytes==std::vector<uint8_t>({0,1,9,0}));
            assert(owner.status=="live EDID and pin 9 published");
            assert(phxhdmi::framebufferPublished(&owner,nullptr,&fb,nullptr) && fb.writes==2);
        } else {
            assert(fb.props==before);
            if (scenario!=8 && scenario!=9) assert(!fb.writes);
        }
    }
    puts("PASS primary HDMI pin 9, live EDID, other heads, conflicts and rollback");
}
