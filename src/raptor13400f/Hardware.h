// SPDX-License-Identifier: MIT
#pragma once
#include "Policy.h"
#include <cpuid.h>

static inline bool rpHardware(uint32_t *id, uint32_t *kind) {
    unsigned a,b,c,d;
    __cpuid_count(0,0,a,b,c,d);
    if (a<0x1a || b!=0x756e6547 || d!=0x49656e69 || c!=0x6c65746e) return false;
    __cpuid_count(1,0,a,b,c,d);
    if (a!=RP_SIGNATURE || (c>>31) || !(d&(1U<<5))) return false;
    *id=b>>24;
    __cpuid_count(7,0,a,b,c,d);
    if (!(d&(1U<<15))) return false;
    __cpuid_count(6,0,a,b,c,d);
    const unsigned bits=(1U<<0)|(1U<<1)|(1U<<6)|(1U<<7)|(1U<<10);
    if ((a & bits)!=bits || !(c&1)) return false;
    __cpuid_count(0x1a,0,a,b,c,d);
    *kind=a>>24;
    return rpSlot(*id,*kind)>=0;
}

static inline bool rpModel(void) {
    unsigned a,b,c,d;
    uint32_t id, kind;
    if (!rpHardware(&id,&kind)) return false;
    __cpuid_count(0x80000000,0,a,b,c,d);
    if (a<0x80000004) return false;
    unsigned words[12];
    for (unsigned i=0;i<3;i++) {
        unsigned *w=words+4*i;
        __cpuid_count(0x80000002+i,0,w[0],w[1],w[2],w[3]);
    }
    static const char brand[]="13th Gen Intel(R) Core(TM) i5-13400F";
    const unsigned char *bytes=(const unsigned char*)words;
    for (unsigned i=0;i<sizeof(brand);i++)
        if (bytes[i]!=(unsigned char)brand[i]) return false;
    return true;
}
