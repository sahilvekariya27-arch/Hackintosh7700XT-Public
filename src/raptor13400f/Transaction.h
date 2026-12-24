// SPDX-License-Identifier: MIT
// Internal state for a single bounded trial. No externally selectable MSRs.
#pragma once
#include "Policy.h"

typedef struct {
    const RpFrame *before;
    const uint64_t *proposal;
    bool changed[RP_COUNT];
    bool conflict[RP_COUNT];
    bool failed[RP_COUNT];
    bool undone[RP_COUNT];
} RpTransaction;

// Implemented by the kernel adapter or by the fake device in tests.
static bool rpReadHere(RpCpu *cpu);
static bool rpSetHere(uint64_t value);
static bool rpRequestHere(uint64_t *out);

static inline void rpTry(RpTransaction *x, unsigned i) {
    if (i>=12) return;
    RpCpu now={0};
    const RpCpu *old=&x->before->cpu[i];
    uint64_t expected=(old->request & ~0xffff00ULL) | ((uint64_t)RP_MAX << 8);
    if (!rpReadHere(&now) || now.kind!=RP_P || now.apic!=old->apic ||
        rpSlot(now.apic,now.kind)!=(int)i || old->kind!=RP_P || rpCheck(old)!=RP_OK ||
        now.cap!=old->cap || now.request!=old->request || rpCheck(&now)!=RP_OK ||
        x->proposal[i]!=expected) {
        x->failed[i]=true;
        return;
    }
    uint64_t after=0;
    x->changed[i]=rpSetHere(expected);
    x->failed[i]=!x->changed[i] || !rpRequestHere(&after) || after!=expected;
}
static inline void rpUndo(RpTransaction *x, unsigned i) {
    if (i>=12 || !x->changed[i] || x->undone[i] || x->conflict[i]) return;
    const RpCpu *old=&x->before->cpu[i];
    uint64_t value;
    if (!rpRequestHere(&value)) return;
    if (value==old->request) {
        x->undone[i]=true;
        return;
    }
    if (!rpOwns(old,x->proposal[i],value)) {
        x->conflict[i]=true;
        return;
    }
    x->undone[i]=rpSetHere(old->request) && rpRequestHere(&value) && value==old->request;
}
static inline bool rpApplied(const RpTransaction *x) {
    for (unsigned i=0;i<12;i++)
        if (!x->changed[i] || x->failed[i]) return false;
    return true;
}
static inline bool rpRestored(const RpTransaction *x) {
    for (unsigned i=0;i<12;i++)
        if (x->changed[i] && !x->undone[i] && !x->conflict[i]) return false;
    return true;
}
