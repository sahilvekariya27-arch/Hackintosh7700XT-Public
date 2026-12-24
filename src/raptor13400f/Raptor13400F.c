// SPDX-License-Identifier: MIT
// On-demand only. No kernel patches, startup work, or user-supplied register IDs.
#include <mach/mach_types.h>
#include <libkern/OSKextLib.h>
#include <libkern/libkern.h>
#include <kern/clock.h>
#include <sys/sysctl.h>
#include <sys/kauth.h>
#include <sys/errno.h>
#include "Hardware.h"

extern void mp_rendezvous_no_intrs(void (*)(void *),void *);
extern int rdmsr_carefully(uint32_t,uint32_t *,uint32_t *);

enum { ENABLE=0x770, CAP=0x771, REQUEST=0x774, TEMP=0x19c,
       PKGTEMP=0x1b1, APERF=0xe8, MPERF=0xe7 };
static RpFrame snapshot;
static uint64_t plan[RP_COUNT];
static char report[4096];
static uint32_t busy;
static uint64_t lastSample;
static bool readCPU(uint32_t reg,uint64_t *out) {
    uint32_t lo=0,hi=0;
    if (rdmsr_carefully(reg,&lo,&hi)!=0) return false;
    *out=((uint64_t)hi<<32)|lo;
    return true;
}
static uint64_t uptime(void) {
    uint64_t t,ns;
    clock_get_uptime(&t);
    absolutetime_to_nanoseconds(t,&ns);
    return ns;
}
static bool lockRequest(void) {
    return !__atomic_exchange_n(&busy,1,__ATOMIC_ACQUIRE);
}
static void unlockRequest(void) {
    __atomic_store_n(&busy,0,__ATOMIC_RELEASE);
}
static bool sampleCpu(RpCpu *c) {
    uint64_t enable;
    return readCPU(ENABLE,&enable) && (enable&1) &&
        readCPU(CAP,&c->cap) && readCPU(REQUEST,&c->request) &&
        readCPU(TEMP,&c->therm) && readCPU(PKGTEMP,&c->package) &&
        readCPU(APERF,&c->aperf) && readCPU(MPERF,&c->mperf);
}
// No log, memory allocation or locks inside a cross-CPU callback.
static void collect(void *arg) {
    RpFrame *f=arg;
    uint32_t id=0,type=0;
    int slot=rpHardware(&id,&type) ? rpSlot(id,type) : -1;
    if (slot<0 || (__atomic_fetch_or(&f->seen,1U<<slot,__ATOMIC_RELAXED)&(1U<<slot))) {
        __atomic_store_n(&f->bad,1,__ATOMIC_RELAXED);
        return;
    }
    RpCpu *c=&f->cpu[slot];
    c->apic=id;
    c->kind=type;
    c->valid=sampleCpu(c);
}
static RpResult measure(void) {
    bzero(&snapshot,sizeof(snapshot));
    bzero(plan,sizeof(plan));
    mp_rendezvous_no_intrs(collect,&snapshot);
    return rpPlan(&snapshot,plan);
}
static const char *status(RpResult r) {
    switch(r) {
        case RP_OK: return "eligible";
        case RP_INCOMPLETE: return "incomplete";
        case RP_TOPOLOGY: return "topology";
        case RP_UNAVAILABLE: return "read-failed";
        case RP_LIMIT: return "thermal-or-power-limit";
        case RP_PACKAGE: return "package-or-override";
        case RP_OTHER_MAX: return "other-max";
        case RP_CAP: return "capabilities";
        case RP_RANGE: return "invalid-range";
    }
    return "unknown";
}
static int describe(struct sysctl_req *req,uint64_t t) {
    const RpResult r=measure();
    size_t pos=0;
#define LINE(...) do { int n=snprintf(report+pos,sizeof(report)-pos,__VA_ARGS__); \
    if(n<0 || (size_t)n>=sizeof(report)-pos) return EOVERFLOW; pos+=(size_t)n; } while(0)
    LINE("13400F v1 ns=%llu policy=%s seen=0x%04x\n",t,status(r),snapshot.seen);
    LINE("APIC type read caps request proposed coreTherm pkgTherm aperf mperf\n");
    for (unsigned i=0;i<RP_COUNT;i++) {
        if (!(snapshot.seen & (1U<<i))) continue;
        const RpCpu *c=&snapshot.cpu[i];
        LINE("%u %c %u %016llx %016llx %016llx %016llx %016llx %016llx %016llx\n",
             c->apic,c->kind==RP_P?'P':'E',(unsigned)c->valid,c->cap,c->request,
             r==RP_OK?plan[i]:c->request,c->therm,c->package,c->aperf,c->mperf);
    }
#undef LINE
    return SYSCTL_OUT(req,report,pos+1);
}
static int reportHandler SYSCTL_HANDLER_ARGS {
    if (!kauth_cred_issuser(kauth_cred_get())) return EPERM;
    if (req->newptr) return EPERM;
    if (!req->oldptr) return SYSCTL_OUT(req,report,sizeof(report));
    if (!lockRequest()) return EBUSY;
    int err=EAGAIN;
    uint64_t t=uptime();
    if (t>=60000000000ULL && t-lastSample>=200000000ULL) {
        lastSample=t;
        err=describe(req,t);
    }
    unlockRequest();
    return err;
}
SYSCTL_PROC(_debug,OID_AUTO,raptor13400f,CTLTYPE_STRING|CTLFLAG_RD|CTLFLAG_LOCKED,
            NULL,0,reportHandler,"A","i5-13400F read-only performance request sample");
#if RP_TRIAL
#include "Trial.h"
#endif
static kern_return_t begin(kmod_info_t *mod,void *data) {
    (void)mod;(void)data;
    if (!rpModel()) return KERN_FAILURE;
    sysctl_register_oid(&sysctl__debug_raptor13400f);
#if RP_TRIAL
    sysctl_register_oid(&sysctl__debug_raptor13400f_trial);
#endif
    return KERN_SUCCESS;
}
static kern_return_t finish(kmod_info_t *mod,void *data) {
    (void)mod;(void)data;
#if RP_TRIAL
    sysctl_unregister_oid(&sysctl__debug_raptor13400f_trial);
#endif
    sysctl_unregister_oid(&sysctl__debug_raptor13400f);
    return KERN_SUCCESS;
}
extern kern_return_t _start(kmod_info_t *,void *);
extern kern_return_t _stop(kmod_info_t *,void *);
KMOD_EXPLICIT_DECL(org.vermilion.raptor13400f,"0.1.0",_start,_stop)
__private_extern__ kmod_start_func_t *_realmain=begin;
__private_extern__ kmod_stop_func_t *_antimain=finish;
__private_extern__ int _kext_apple_cc=__APPLE_CC__;
