// SPDX-License-Identifier: MIT
// Optional link-test target. Excluded from the read-only distribution.
// A missing guarded-write export must stop the build, never use a raw fallback.
#include <IOKit/IOLib.h>
#include "Transaction.h"
extern int wrmsr_carefully(uint32_t,uint64_t);
static bool rpReadHere(RpCpu *c) {
    if (!rpHardware(&c->apic,&c->kind)) return false;
    c->valid=sampleCpu(c);
    return c->valid;
}
static bool rpSetHere(uint64_t value) {
    return wrmsr_carefully(REQUEST,value)==0;
}
static bool rpRequestHere(uint64_t *out) {
    uint64_t enabled;
    return readCPU(ENABLE,&enabled) && (enabled&1) && readCPU(REQUEST,out);
}
static void tryHere(void *arg) {
    uint32_t id,k;
    if (rpHardware(&id,&k) && k==RP_P) rpTry(arg,(unsigned)rpSlot(id,k));
}
static void undoHere(void *arg) {
    uint32_t id,k;
    if (rpHardware(&id,&k) && k==RP_P) rpUndo(arg,(unsigned)rpSlot(id,k));
}
// A single transaction per load. The module never retries an OS overwrite.
// Status 0 unused, 1 restored, 2 precondition failed, 3 partial application,
// 4 unrecovered, 5 OS changed some requests.
static int trialStatus;
static int trialHandler SYSCTL_HANDLER_ARGS {
    if (!kauth_cred_issuser(kauth_cred_get())) return EPERM;
    int command=0;
    if (req->newptr) {
        if (req->newlen!=sizeof(command)) return EINVAL;
        int rc=SYSCTL_IN(req,&command,sizeof(command));
        if (rc) return rc;
        if (command!=1) return EINVAL;
    }
    if (!lockRequest()) return EBUSY;
    int err=SYSCTL_OUT(req,&trialStatus,sizeof(trialStatus));
    if (!err && command) {
        if (trialStatus) err=EALREADY;
        else if (uptime()<120000000000ULL) err=EAGAIN;
        else if (measure()!=RP_OK) { trialStatus=2; err=EINVAL; }
        else {
            RpTransaction x={.before=&snapshot,.proposal=plan};
            mp_rendezvous_no_intrs(tryHere,&x);
            bool ok=rpApplied(&x);
            if (ok) IOSleep(250);
            for (unsigned pass=0;pass<3 && !rpRestored(&x);pass++)
                mp_rendezvous_no_intrs(undoHere,&x);
            trialStatus=ok?1:3;
            for(unsigned i=0;i<12;i++) if(x.conflict[i]) trialStatus=5;
            if (!rpRestored(&x)) trialStatus=4;
            if (!ok || trialStatus==4) err=EIO;
        }
    }
    unlockRequest();
    return err;
}
SYSCTL_PROC(_debug,OID_AUTO,raptor13400f_trial,CTLTYPE_INT|CTLFLAG_RW|CTLFLAG_LOCKED,
            NULL,0,trialHandler,"I","One guarded P-core experiment per load");
