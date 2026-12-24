// SPDX-License-Identifier: MIT
// Pure policy for this PC. Also built into the user-space test suite.
#pragma once
#include <stdint.h>
#include <stdbool.h>

enum { RP_COUNT = 16, RP_P = 0x40, RP_E = 0x20, RP_SIGNATURE = 0xB06F2,
       RP_REFERENCE = 46, RP_MAX = 58, RP_FULL = 0xffff };

typedef struct {
    uint32_t apic, kind;
    bool valid;
    uint64_t cap, request, therm, package, aperf, mperf;
} RpCpu;

typedef struct {
    RpCpu cpu[RP_COUNT];
    uint32_t seen, bad;
} RpFrame;

typedef enum {
    RP_OK, RP_INCOMPLETE, RP_TOPOLOGY, RP_UNAVAILABLE, RP_LIMIT,
    RP_PACKAGE, RP_OTHER_MAX, RP_CAP, RP_RANGE
} RpResult;

// Exact raw APIC mapping observed on this machine. No inference from the
// spoofed Apple core count or from the order assigned by the scheduler.
static inline int rpSlot(uint32_t apic, uint32_t kind) {
    if (kind == RP_P && apic <= 41 && apic % 8 <= 1)
        return (int)((apic / 8) * 2 + apic % 8);
    if (kind == RP_E && apic >= 56 && apic <= 62 && !(apic & 1))
        return (int)(12 + (apic - 56) / 2);
    return -1;
}

static inline RpResult rpCheck(const RpCpu *c) {
    if (!c->valid) return RP_UNAVAILABLE;
    // Require valid digital readings, at least 20 C margin to the targets,
    // and no current thermal, PROCHOT, power, current or cross-domain flags.
    const uint64_t flags = 0x1555;
    if (!(c->therm & (1ULL<<31)) ||
        ((c->therm >> 16) & 127) < 20 || ((c->package >> 16) & 127) < 20 ||
        ((c->therm | c->package) & flags)) return RP_LIMIT;
    if (c->kind == RP_E) return RP_OK;
    if (c->kind != RP_P) return RP_TOPOLOGY;
    if (c->request >> 42) return RP_PACKAGE; // package/override/unknown bits
    const unsigned max = (c->request >> 8) & 255, min = c->request & 255;
    const unsigned desired = (c->request >> 16) & 255;
    const unsigned highest = c->cap & 255, base = (c->cap >> 8) & 255;
    const unsigned efficient = (c->cap >> 16) & 255, lowest = (c->cap >> 24) & 255;
    // 2500 MHz / 78.741 rounded is 32. 4600 / 78.741 rounds to 58.
    if (base != 32 || (highest != 58 && highest != 59) ||
        !lowest || lowest > efficient || efficient > base) return RP_CAP;
    if (max != RP_REFERENCE) return RP_OTHER_MAX;
    if (min > base || desired > max || (desired && desired < min)) return RP_RANGE;
    return RP_OK;
}

static inline RpResult rpPlan(const RpFrame *f, uint64_t wanted[RP_COUNT]) {
    if (f->bad || f->seen != RP_FULL) return RP_INCOMPLETE;
    for (unsigned i=0; i<RP_COUNT; i++) {
        const RpCpu *c=&f->cpu[i];
        if (rpSlot(c->apic,c->kind)!=(int)i) return RP_TOPOLOGY;
        RpResult result=rpCheck(c);
        if (result!=RP_OK) return result;
    }
    for (unsigned i=0; i<RP_COUNT; i++) {
        const RpCpu *c=&f->cpu[i];
        // Preserve min, EPP, and window. Keep frequency selection autonomous.
        wanted[i]=c->kind==RP_P ? (c->request & ~0xffff00ULL) | ((uint64_t)RP_MAX << 8)
                                 : c->request;
    }
    return RP_OK;
}

// Never restore an old request over a newer operating-system decision.
static inline bool rpOwns(const RpCpu *before, uint64_t proposed, uint64_t current) {
    return before->kind==RP_P && proposed!=before->request && current==proposed;
}
