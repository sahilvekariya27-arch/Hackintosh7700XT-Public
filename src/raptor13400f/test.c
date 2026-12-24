// SPDX-License-Identifier: MIT
// Full policy and transaction tests. Nothing in this file can access an MSR.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "Transaction.h"
#ifdef LOCAL_CPUID
#include "Hardware.h"
#endif
static int checked;
#define CHECK(e) do { ++checked; if(!(e)) {fprintf(stderr,"%d: %s\n",__LINE__,#e);exit(1);} } while(0)
static RpFrame good,hw;
static unsigned local,failWrite=RP_COUNT,failRead=RP_COUNT,badReadback=RP_COUNT,writes;
static uint64_t plan[RP_COUNT];
static RpTransaction tx;
static bool rpReadHere(RpCpu *cpu) {
    *cpu=hw.cpu[local];
    return cpu->valid;
}
static bool rpSetHere(uint64_t v) {
    CHECK(local<12);
    if (local==failWrite) return false;
    hw.cpu[local].request=v;
    ++writes;
    return true;
}
static bool rpRequestHere(uint64_t *out) {
    if (local==failRead) return false;
    *out=hw.cpu[local].request ^ (local==badReadback);
    return true;
}
static void reset(void) {
    hw=good;
    failRead=failWrite=badReadback=RP_COUNT;
    writes=0;
    CHECK(rpPlan(&good,plan)==RP_OK);
    tx=(RpTransaction){.before=&good,.proposal=plan};
}
static void apply(void) {
    for(local=0;local<RP_COUNT;local++) rpTry(&tx,local);
}
static void undo(void) {
    for(local=0;local<RP_COUNT;local++) rpUndo(&tx,local);
}
static void reject(RpFrame f,RpResult reason) {
    uint64_t out[RP_COUNT]={0};
    CHECK(rpPlan(&f,out)==reason);
    for(unsigned j=0;j<RP_COUNT;j++) CHECK(!out[j]);
}
int main(void) {
#ifdef LOCAL_CPUID
    CHECK(rpModel());
    puts("Live CPUID matched the targeted CPU");
#endif
    good.seen=RP_FULL;
    for(unsigned i=0;i<RP_COUNT;i++) {
        RpCpu *c=&good.cpu[i];
        c->apic=i<12?(i/2)*8+i%2:56+(i-12)*2;
        c->kind=i<12?RP_P:RP_E;
        c->cap=i<12?0x0410203a:0x040c1221;
        c->request=i<12?0x501172e04ULL:0x0c192104;
        c->therm=0x80300000;
        c->package=0x00300000;
        c->valid=true;
        CHECK(rpSlot(c->apic,c->kind)==(int)i);
        CHECK(rpSlot(c->apic,0xff)<0);
    }
    for(unsigned i=0;i<RP_COUNT;i++) {
        RpFrame f=good;
        f.seen^=1U<<i; reject(f,RP_INCOMPLETE);
        f=good;f.cpu[i].valid=false;reject(f,RP_UNAVAILABLE);
        f=good;f.cpu[i].apic=good.cpu[(i+1)%16].apic;reject(f,RP_TOPOLOGY);
        f=good;f.cpu[i].therm=0x80130000;reject(f,RP_LIMIT);
        f=good;f.cpu[i].package=0x130000;reject(f,RP_LIMIT);
        f=good;f.cpu[i].therm&=~(1ULL<<31);reject(f,RP_LIMIT);
        for(unsigned bit=0;bit<=12;bit+=2){
            f=good;f.cpu[i].therm|=1U<<bit;reject(f,RP_LIMIT);
            f=good;f.cpu[i].package|=1U<<bit;reject(f,RP_LIMIT);
        }
    }
    RpFrame f=good;
    f.bad=1;reject(f,RP_INCOMPLETE);
    for(unsigned bit=42;bit<64;bit++){
        f=good;f.cpu[4].request|=1ULL<<bit;reject(f,RP_PACKAGE);
    }
    for(unsigned hi=0;hi<256;hi++){
        f=good;f.cpu[2].cap=(f.cpu[2].cap&~255ULL)|hi;
        CHECK(rpPlan(&f,plan)==((hi==58||hi==59)?RP_OK:RP_CAP));
    }
    for(unsigned m=0;m<256;m++) {
        f=good;f.cpu[0].request=(f.cpu[0].request&~0xff00ULL)|(m<<8);
        CHECK(rpPlan(&f,plan)==(m==46?RP_OK:RP_OTHER_MAX));
    }
    f=good;f.cpu[0].request|=0xFF0000ULL;reject(f,RP_RANGE);
    f=good;f.cpu[0].request|=0xFFULL;reject(f,RP_RANGE);
    f=good;f.cpu[8].cap=0;reject(f,RP_CAP);
    for(unsigned epp=0;epp<=255;epp++) for(unsigned des=0;des<=46;des++) {
        f=good;
        f.cpu[9].request=(0x3ffULL<<32)|((uint64_t)epp<<24)|(des<<16)|0x2e04;
        if(des>0 && des<4) {reject(f,RP_RANGE);continue;}
        CHECK(rpPlan(&f,plan)==RP_OK);
        CHECK((plan[9]&0xffff00ULL)==0x3a00);
        CHECK(!((plan[9]^f.cpu[9].request)&~0xffff00ULL));
        for(unsigned i=12;i<16;i++)CHECK(plan[i]==f.cpu[i].request);
    }
    reset();apply();CHECK(rpApplied(&tx));CHECK(writes==12);
    undo();CHECK(rpRestored(&tx));CHECK(writes==24);undo();CHECK(writes==24);
    CHECK(!memcmp(&hw,&good,sizeof(hw)));
    for(unsigned i=0;i<12;i++) {
        reset();failWrite=i;apply();CHECK(!rpApplied(&tx));undo();
        CHECK(rpRestored(&tx));CHECK(!memcmp(&hw,&good,sizeof(hw)));
        reset();badReadback=i;apply();CHECK(!rpApplied(&tx));badReadback=16;undo();
        CHECK(rpRestored(&tx));CHECK(!memcmp(&hw,&good,sizeof(hw)));
        reset();hw.cpu[i].therm=0;apply();CHECK(!rpApplied(&tx));undo();
        CHECK(rpRestored(&tx));CHECK(writes==22);
        reset();plan[i]^=1;apply();CHECK(!rpApplied(&tx));undo();
        CHECK(rpRestored(&tx));CHECK(!memcmp(&hw,&good,sizeof(hw)));
        reset();apply();failRead=i;undo();CHECK(!rpRestored(&tx));
        failRead=16;undo();CHECK(rpRestored(&tx));CHECK(!memcmp(&hw,&good,sizeof(hw)));
        reset();apply();failWrite=i;undo();CHECK(!rpRestored(&tx));
        failWrite=16;undo();CHECK(rpRestored(&tx));CHECK(!memcmp(&hw,&good,sizeof(hw)));
        reset();apply();hw.cpu[i].request=0x2010;undo();
        CHECK(tx.conflict[i]);CHECK(hw.cpu[i].request==0x2010);CHECK(writes==23);
        reset();hw.cpu[i].request=0x2010;apply();CHECK(!rpApplied(&tx));
        undo();CHECK(hw.cpu[i].request==0x2010);CHECK(writes==22);
    }
    printf("Passed %d checks on simulated inputs\n",checked);
    return 0;
}
