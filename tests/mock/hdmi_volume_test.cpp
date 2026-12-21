// SPDX-License-Identifier: MIT
// Build with -DUSE_HDA_BLITTER and the driver's PCMBlitterLibX86.cpp.o
// to exercise the same conversion used by VoodooHDA on x86_64.
#include "../../patches/voodoohda/LenovoVolume.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

#ifdef USE_HDA_BLITTER
extern "C" void Float32ToNativeInt16_X86(const float *, short *, unsigned);
#else
static void Float32ToNativeInt16_X86(const float *in, short *out, unsigned n) {
    for (unsigned i=0;i<n;++i)
        out[i]=static_cast<short>(std::clamp(std::floor(in[i]*32768.f+.5f),-32768.f,32767.f));
}
#endif

int main() {
    unsigned char edid[256]={};
    edid[8]=0x30; edid[9]=0xae; edid[10]=0xbf; edid[11]=0x67;
    assert(lenovo::matches(0xab301002,9,edid,256));
    assert(!lenovo::matches(0xab301002,3,edid,256));
    assert(!lenovo::matches(0xab001002,9,edid,256));
    assert(!lenovo::matches(0xab301002,9,nullptr,256));
    assert(!lenovo::matches(0xab301002,9,edid,128));
    ++edid[11];
    assert(!lenovo::matches(0xab301002,9,edid,256));
    assert(!strcmp(lenovo::label,"Lenovo L27q-4A (HDMI)"));
    lenovo::Volume vol;
    assert(vol.gain()==.25f);
    assert(!vol.setLevel(-1) && !vol.setLevel(lenovo::full+1) && vol.gain()==.25f);
    float previous=-1;
    for (int level=0;level<=lenovo::full;++level) {
        assert(vol.setLevel(level));
        const float g=vol.gain();
        assert(g>previous && g<=1 && (level!=0 || g==0));
        previous=g;
        vol.setMute(true);
        assert(vol.gain()==0);
        vol.setMute(false);
        assert(vol.gain()==g);
        for (unsigned count : {0u,2u,6u,8u,16u,62u,64u,66u,128u,258u,1024u}) {
            std::vector<float> in(count+4);
            for (unsigned i=0;i<in.size();++i) in[i]=float(int(i%23)-11)/10.f;
            const auto original=in;
            std::vector<short> output(count+4,1234);
            vol.render(in.data()+2,output.data()+2,count,Float32ToNativeInt16_X86);
            assert(in==original && output[0]==1234 && output[1]==1234);
            assert(output[count+2]==1234 && output[count+3]==1234);
            for (unsigned i=2;i<count+2;++i) {
                const float want=std::clamp(in[i]*g*32768.f,-32768.f,32767.f);
                assert(std::abs(output[i]-want)<=1.f);
            }
            if (level==lenovo::full) {
                std::vector<short> ref(count+4,1234);
                Float32ToNativeInt16_X86(in.data()+2,ref.data()+2,count);
                assert(ref==output);
            }
            vol.setMute(true);
            vol.render(in.data()+2,output.data()+2,count,Float32ToNativeInt16_X86);
            assert(std::all_of(output.begin()+2,output.end()-2,[](short x){return x==0;}));
            vol.setMute(false);
        }
    }
    vol.setMute(true);
    assert(vol.setLevel(48) && vol.gain()==0);
    vol.setMute(false);
    assert(vol.gain()==.0625f);
    puts("PASS Lenovo pin, 97 levels, mute, unmute, buffer bounds and unity gain");
}
