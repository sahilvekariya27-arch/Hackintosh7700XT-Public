// SPDX-License-Identifier: MIT
// No hardware access. Model the OTG, DMCUB acceptance, sink and failure
// cases independently of the plan. Optional local EDID and register replay.
#include <cassert>
#include <cstdio>
#include <cstring>
#include <map>
#include <vector>
#include "PhxQhd.h"
#include "phxrotate.h"
using namespace phxqhd;

static uint8_t edid[256];
static void checksum(uint8_t *p) {
    unsigned s = 0;
    for (unsigned i = 0; i < 127; ++i) s += p[i];
    p[127] = static_cast<uint8_t>(-s);
}
static void synthetic() {
    const uint8_t id[] = {0,255,255,255,255,255,255,0,0x30,0xae,0xbf,0x67};
    const uint8_t low[] = {0x56,0x5e,0,0xa0,0xa0,0xa0,0x29,0x50,48,32,0x35,0,0x55,0x50,0x21,0,0,0x1a};
    const uint8_t ext[] = {2,3,12,0,0x67,0xd8,0x5d,0xc4,1,84,128,0};
    memcpy(edid,id,sizeof id);
    memcpy(edid+54,low,sizeof low);
    edid[126]=1;
    memcpy(edid+128,ext,sizeof ext);
    memcpy(edid+140,low,sizeof low);
    edid[140]=0x5a; edid[141]=0xa0; edid[146]=70;
    checksum(edid); checksum(edid+128);
}
static void checkFramePacing(const phxhead::HeadMode &mode) {
    // The log truncates to microseconds. This interval reproduces the
    // observed 21 edges in 200590 us and 104690 mHz.
    const auto fast = phxhead::refreshMilliHz(21, 200590500);
    const auto slow = phxhead::refreshMilliHz(19, 200000000);
    assert(fast == 104690 && slow == 95000);
    // Lenovo HDMI boot: the link measured 99769 mHz, but a short
    // framebuffer sample captured 21 edges in 201019 us.
    const auto login = phxhead::refreshMilliHz(21, 201019000);
    assert(login == 104467);
    auto retry = [&](uint32_t measured, uint32_t actual, uint64_t phase,
                     unsigned skip = 0, unsigned stop = 0) {
        unsigned polls = 0;
        uint64_t now = 0;
        return phxhead::refineQhdRefresh(mode, measured,
            [&](bool wait, uint32_t &frame, uint64_t &ns) {
                assert(wait == (polls != 0) && polls < 201);
                ++polls;
                if (stop == polls) return false;
                if (wait) now += skip == polls ? 24000000 : 1000000;
                ns = now;
                // Start next to the 24-bit hardware counter wrap.
                frame = (0xfffffc + (now + phase) * actual / 1000000000000ull) & 0xffffff;
                return true;
            });
    };
    for (uint64_t phase = 0; phase < 10000000; phase += 50000) {
        assert(retry(fast, 99976, phase) == 100000);
        assert(retry(login, 99769, phase) == 100000);
        assert(retry(login, 104467, phase) == login);
        assert(retry(slow, mode.milliHz, phase) == 100000);
        assert(retry(fast, 104690, phase) == fast);
        assert(retry(slow, 95000, phase) == slow);
    }
    assert(retry(fast, 0, 0) == fast);
    assert(retry(fast, 100000, 0, 50) == fast);
    assert(retry(fast, 100000, 0, 0, 50) == fast);
    assert(retry(login, 99769, 0, 50) == login);
    assert(retry(login, 99769, 0, 0, 50) == login);
    auto noRead = [](bool, uint32_t &, uint64_t &) { assert(false); return false; };
    for (auto rate : {0u, 60000u, 100000u, 120000u})
        assert(phxhead::refineQhdRefresh(mode, rate, noRead) == rate);
    auto other = mode;
    other.pclk10kHz++;
    assert(phxhead::refineQhdRefresh(other, fast, noRead) == fast);
    puts("PASS QHD whole-frame timing, counter wrap, wrong rates and interrupted samples");
}
static void checkDesktopTiming(const phxhead::HeadMode &mode) {
    using namespace phxhead;
    assert(lenovoQhdTiming(mode, 100000, edid, sizeof edid));
    assert(!lenovoQhdTiming(mode, 60000, edid, sizeof edid));
    assert(!lenovoQhdTiming(mode, 104467, edid, sizeof edid));
    assert(!lenovoQhdTiming(mode, 100000, nullptr, 256));
    assert(!lenovoQhdTiming(mode, 100000, edid, 127));
    for (unsigned i = 8; i <= 11; ++i) {
        uint8_t other[256]; memcpy(other, edid, sizeof other); other[i] ^= 1;
        assert(!lenovoQhdTiming(mode, 100000, other, sizeof other));
    }
    for (auto field : {&HeadMode::w, &HeadMode::h, &HeadMode::hTotal,
                       &HeadMode::vTotal, &HeadMode::pclk10kHz}) {
        auto other = mode;
        ++(other.*field);
        assert(!lenovoQhdTiming(other, 100000, edid, sizeof edid));
    }
    const uint64_t exact = modeFrameNs(mode), us = exact / 1000;
    assert(exact == 10005359 && framePeriodNs(100000) == 10000000);
    // Simulate one minute. Integer period truncation stays under one ns per tick.
    const uint64_t ticks = 6000, clockNs = ticks * 2720ULL * 1510 * 100000 / 41050;
    assert(clockNs - exact * ticks < ticks);
    assert(clockNs - framePeriodNs(100000) * ticks > 3 * exact);
    for (unsigned v = 0; v < mode.vTotal; ++v) {
        const auto toEdge = usToVblank(v, 1440, mode.vTotal, us);
        const auto normal = toEdge > 300 ? toEdge - 150 : 0;
        assert(flipSleepUs(toEdge, us, false) == normal);
        // 150 lines take 994 us. Line 151 is already 1000.5 us past the edge.
        const auto past = (v + mode.vTotal - 1440) % mode.vTotal;
        const bool wrapped = past > 0 && past <= 150;
        assert(flipSleepUs(toEdge, us, true) == (wrapped ? 100 : normal));
    }
    // A status read just after the edge can still show a pending flip.
    // Completion depends on the next successful read, never on timer expiry.
    auto wait = [&](bool revised, unsigned readyAt) {
        uint64_t elapsed = 0;
        while (elapsed < readyAt) {
            if (elapsed > 3 * us) return UINT64_MAX;
            const uint64_t toEdge = (us + 8500 - elapsed % us) % us;
            auto delay = flipSleepUs(toEdge, us, revised);
            elapsed += delay ? delay + 185 : 20;
        }
        return elapsed;
    };
    for (unsigned latch = 8540; latch < 9200; ++latch) {
        assert(wait(false, latch) > 18000);
        assert(wait(true, latch) >= latch && wait(true, latch) < 10000);
    }
    assert(wait(true, 18000) >= 18000);
    assert(wait(true, 100000) == UINT64_MAX);
    assert(wait(false, 100000) == UINT64_MAX);
    puts("PASS Lenovo desktop period, scan wrap, latch rechecks and stuck latch timeout");
}
static void checkMonitor() {
    assert(monitor(edid,256));
    for (unsigned len = 0; len < 256; ++len) assert(!monitor(edid,len));
    phxhead::HeadMode m{};
    phxhead::DetailedTiming t{};
    assert(phxrot::singleMode(edid,256,2560,1440,2720,1481,&m,&t));
    assert(t.pixelHz == 241500000 && m.milliHz == 59950);
    assert(phxrot::singleMode(edid,256,2560,1440,2720,1510,&m,&t));
    assert(t.pixelHz == 410500000 && m.milliHz == 99946);
    checkFramePacing(m);
    checkDesktopTiming(m);
    assert(phxhead::refreshMilliHz(20,200000000) == 100000);
    assert(phxhead::framePeriodNs(100000) == 10000000);
}
using Regs = std::map<unsigned,unsigned>;
static Regs base = {
    {0x3656,0xfec00000},{0x3657,0x82},{0x3661,0x8000ffff},{0x3694,0x80000000},{0x3695,8192},
    {0x3696,0xa00},{0x3697,0xa00},{0x36a4,0x07008748},{0x36b6,0x001900c6},{0x3935,0x8000},
    {0x103,0x103},{0x124,0x40194040},{0x140,0},{0x163,0x301},{0x39bc,0x1002},{0x39ee,0x85c60000},
    {0x3ab3,0xf000a},{0x3ada,0},{0x3aa7,0x80},{0x3b03,0x260017},{0x3b04,0x1136},
    {0x3b05,0x1e641},{0x3b1c,0x14e5e},{0x4d14,0x30},{0x4f8a,0x400},{0x4fea,2719},
    {0x4feb,0x700a70},{0x4fec,0x200000},{0x4fed,0},{0x4fef,1480},{0x4ff3,0},
    {0x4ff6,0x2605c6},{0x4ff7,0x50000},{0x4ff8,1},{0x5001,0x10201},{0x5045,0x10101},
    {0x5046,13},{0x5047,0x14002a8},{0x5048,300},{0x504a,0},{0x5081,512},{0x5101,512},
    {0x5181,512},{0x53d4,0x12},{0x584b,0x1000000},{0x584e,31},{0x5851,0x1d},{0x5854,0x10011},
    {0x5871,0x30800},{0x5872,0x101},{0x5858,0},{0x585e,4},{0x585b,0x88888888},
    {0x585f,0},{0x5867,0x10010},{0x5828,0x12}
};
static Regs target = {{0x4fef,1509},{0x4ff6,0x4305e3},{0x39ee,0x85e30001},{0x5046,69},
    {0x5047,0xf702a8},{0x5048,328},{0x584b,0x1000100},{0x5854,0x1001f},
    {0x3b03,0x43000d},{0x3b04,0x1790},{0x3b05,0x14b4d},{0x3b1c,0xf973}};

struct Model {
    Regs v = base;
    uint64_t us=0, pixels=0;
    uint32_t frames=0xfffffe, clock=241500, slot[16]{};
    unsigned writes=0, highCount=0, failAt=0;
    bool noClocks=false, badSink=false, badRate=false, noAck=false, noBack=false, noConfig=false;
    bool configured=false, enabled=true, underflow=false;
    unsigned missing=0, reads=0, badRead=0, unlockAt=0;
    bool errorLow=false, errorHigh=false;
    bool dropPacket=false;
    std::vector<uint32_t> avi;
    phxdmub::St dmub{};
    static Model &get(void *c) { return *static_cast<Model *>(c); }
    void write(unsigned reg, unsigned val) {
        assert(!dmub.dead);
        ++writes;
        switch (reg) {
        case 0x3696:
            if (failAt && dmub.sent+1 == failAt) { v[reg]=val; return; }
            if (slot[0]==0x10000280) {
                assert(!enabled && !(v[0x5001]&1));
                if (slot[1]) {
                    assert(slot[3]==0 && slot[2]==0x32017);
                    if (!(badRate && slot[1]==4105000)) clock=slot[1]/10;
                }
            } else if (slot[0]==0x3c000180) {
                enabled=slot[1]==0x04030103;
                v[0x5872]=enabled?0x101:0;
                if (enabled) {
                    assert(configured == (slot[2]==41050));
                    if (configured) ++highCount;
                }
            }
            v[0x3697]=val; break;
        case 0x5001:
            val=(val&~0x10000u)|((val&1)<<16);
            v[0x5045]=(v[0x5045]&~0x10000u)|(val&0x10000);
            break;
        case 0x5851:
            val=(val&~0x100000u)|((val&2)&&!noAck?0x100000u:0u);
            break;
        case 0x5829:
            assert(!enabled && !(v[0x585b]&3) && (v[0x5828]&255)==avi.size());
            avi.push_back(val); ++v[0x5828]; return;
        case 0x582c: assert(val==16); return;
        case 0x582b: assert(val==1 && avi.size()==9); return;
        case 0x585b: if (dropPacket && (val&3)) return; break;
        case 0x5828: case 0x5858: case 0x585f: case 0x5867: break;
        case 0x4f8a: if (val&0x1000) val&=~0x1400u; break;
        case 0x3ab3: case 0x5871: case 0x584b: case 0x5854: case 0x103: case 0x39ee: break;
        default:
            assert(!(v[0x5001]&1));
            assert(target.count(reg) || reg==0x41d0);
        }
        v[reg]=val;
    }
    Report run(Request request) {
        phxdmub::Io io{
            this, [](void *c,unsigned r){ auto &m=get(c); return r==0x500c ? m.frames : m.v[r]; },
            [](void *c,unsigned r,unsigned val){ get(c).write(r,val); },
            [](void *c,uint64_t off){ return get(c).slot[(off/4)%16]; },
            [](void *c,uint64_t off,unsigned val){ get(c).slot[(off/4)%16]=val; },
            [](void *c,unsigned dt){
                auto &m=get(c); m.us+=dt;
                if (!(m.v[0x5001]&1)) return;
                m.pixels += uint64_t(dt)*m.clock;
                const uint64_t total=uint64_t(m.v[0x4fea]+1)*(m.v[0x4fef]+1)*1000;
                m.frames=(m.frames+m.pixels/total)&0xffffff;
                m.pixels%=total;
                if (m.underflow && m.configured) m.v[0x4f8a]|=0x400;
            }};
        Env env{io,12ull<<30,&dmub,[](void *c){return get(c).us;},
            [](void *c){ auto &m=get(c); if (m.noClocks) return false; m.v[0x124]=0x291f2929; return true; },
            [](void *c,phxddc::ScdcStatus *s)->int {
                auto &m=get(c);
                if (++m.reads==m.badRead) return phxddc::kErrTimeout;
                s->sinkVersion=1;
                s->tmdsConfig=m.configured?3:0;
                s->scrambler=m.configured?1:0;
                const bool locked=m.enabled && !(m.badSink && m.configured) &&
                    !(m.noBack && m.highCount && !m.configured) && m.reads!=m.unlockAt;
                s->flags0=locked?0x0f:0;
                for (unsigned i=0;i<3;++i) s->err[2*i+1]=(m.missing&(1u<<i))?0:0x80;
                if (m.configured?m.errorHigh:m.errorLow) s->err[0]=1;
                return phxddc::kOk;
            },
            [](void *c,bool high){ get(c).configured=high; return !(get(c).noConfig && high); }};
        Report report;
        Switch sw{env, report, {}, 0, 0};
        sw.run(request);
        return report;
    }
    void restored() {
        assert(!configured && enabled && clock==241500);
        for (const auto &f : kTiming) assert(v[f.reg]==base[f.reg]);
        for (const auto &f : kPacket) assert(v[f.reg]==base[f.reg]);
        assert(v[0x5828]==base[0x5828]);
        for (auto reg : {0x5854,0x584b,0x5871,0x5851,0x5001,0x3ab3}) assert(v[reg]==base[reg]);
    }
};
int main(int argc,char **argv) {
    synthetic(); checkMonitor();
    assert(!monitor(edid,256,true));
    memmove(edid+143,edid+140,18);
    edid[130]=15; edid[140]=0xe2; edid[141]=0; edid[142]=0x40;
    checksum(edid+128);
    assert(monitor(edid,256,true));
    edid[142]=0x80; checksum(edid+128);
    assert(!monitor(edid,256,true));
    synthetic();
    for (auto index : {8,54,126,130,133,134,137,138,140,146,157}) {
        edid[index]^=index==137 ? 4 : 1;
        if (index==138) edid[index]=0;
        checksum(edid); checksum(edid+128);
        assert(!monitor(edid,sizeof edid)); synthetic();
    }
    edid[255]^=1; assert(!monitor(edid,256)); synthetic();
    if (argc==3) {
        FILE *in=fopen(argv[1],"rb");
        assert(in && fread(edid,1,256,in)==256 && fgetc(in)==EOF); fclose(in); checkMonitor();
        assert(monitor(edid,256,true));
        in=fopen(argv[2],"r"); assert(in);
        unsigned reg,val; char mode;
        while (fscanf(in," %c %x %x",&mode,&reg,&val)==3)
            (mode=='L'?base:target)[reg]=val;
        fclose(in);
    }
    assert(request("1",1)==Off && request(nullptr,0)==Off && request("qhd-trial ",10)==Off);
    assert(request("qhd-survey",10)==Survey && request("qhd-trial",9)==Trial && request("qhd-desktop",11)==Desktop);
    assert(request("qhd-rgb",7)==Rgb100 && request("qhd-rgb",6)==Off && request("qhd-rgbx",8)==Off);
    for (unsigned i=0;i<Count;++i) {
        Cmd cmd=static_cast<Cmd>(i);
        uint32_t a[16]; memcpy(a,kCmd[i],sizeof a);
        assert(exact(a,&cmd,nullptr));
        for (unsigned j=0;j<16;++j) { a[j]^=1; assert(!exact(a,&cmd,nullptr)); a[j]^=1; }
    }
    assert(!phxdmub::cmdAllowed(kCmd[Clock100],nullptr));
    // This monitor reports all channels locked with invalid counters
    // after reboot. An unavailable count is distinct from a valid error.
    for (bool high : {false,true}) {
        phxddc::ScdcStatus s{};
        s.sinkVersion=1; s.flags0=15; s.tmdsConfig=high?3:0; s.scrambler=high;
        uint32_t missing;
        assert(!checkLink(s,high,missing) && missing==7);
        assert(checkLink(s,!high,missing));
        s.scrambler^=1; assert(checkLink(s,high,missing)); s.scrambler^=1;
        for (unsigned i=0;i<4;++i) {
            s.flags0=15^(1u<<i); assert(checkLink(s,high,missing));
        }
        s.flags0=15;
        for (unsigned i=0;i<3;++i) {
            s.err[2*i+1]=0x80;
            s.err[2*i]=1; assert(checkLink(s,high,missing)); s.err[2*i]=0;
            s.err[2*i+1]=0x81; assert(checkLink(s,high,missing)); s.err[2*i+1]=0x80;
        }
        assert(!checkLink(s,high,missing) && missing==0);
    }
    for (unsigned mask=0;mask<=7;++mask) {
        Model m; m.missing=mask;
        auto report=m.run(Survey);
        assert(report.result==Surveyed && report.missingCounters==mask && !m.writes);
        assert(m.reads==(mask?2u:1u));
    }
    Model lenovo; lenovo.missing=7;
    auto reboot=lenovo.run(Desktop);
    assert(reboot.result==Active100 && reboot.missingCounters==7 && reboot.back>=59000 && reboot.high>=99000);
    for (unsigned sample : {1u,2u}) {
        Model brokenRead; brokenRead.missing=7; brokenRead.badRead=sample;
        assert(brokenRead.run(Desktop).result==Refused && !brokenRead.writes);
        Model unlocked; unlocked.missing=7; unlocked.unlockAt=sample;
        assert(unlocked.run(Desktop).result==Refused && !unlocked.writes);
    }
    Model positive; positive.errorLow=true; positive.missing=6;
    assert(positive.run(Desktop).result==Refused && !positive.writes);
    Model linkErrors; linkErrors.errorHigh=true; linkErrors.missing=6;
    assert(linkErrors.run(Desktop).result==FellBack); linkErrors.restored();
    for (Request req : {Off,Survey}) {
        Model m; auto r=m.run(req);
        assert(r.result==(req==Off?Refused:Surveyed) && !m.writes && !m.dmub.sent);
    }
    for (auto reg : {0x5081,0x5101,0x5181,0x584b,0x4fef,0x4fea,0x5001,0x36a4,0x3697,0x5572,0x176,0x584e,0x3aa7,0x39ee,0x5854,0x3ada}) {
        Model m; m.v[reg]^=reg==0x3ada?2:1;
        assert(m.run(Desktop).result==Refused && !m.writes);
    }
    Model trial; const Report rt=trial.run(Trial);
    assert(rt.result==Returned60 && rt.high>=99000 && rt.back>=59000 && trial.highCount==1);
    trial.restored();
    Model desk; const Report success=desk.run(Desktop);
    assert(success.result==Active100 && desk.highCount==2 && desk.clock==410500 && desk.configured);
    assert(desk.avi.empty());
    Model rgb; rgb.missing=7;
    auto direct=rgb.run(Rgb100);
    assert(direct.result==Active100 && direct.back==0 && direct.high>=99000 && rgb.highCount==1);
    assert(rgb.dmub.sent==6 && rgb.avi.size()==9 && rgb.v[0x585b]==0x8888888b);
    assert(rgb.v[0x5858]==0x31 && rgb.v[0x585f]==2 && rgb.v[0x5828]==base[0x5828]);
    assert(rgb.avi[0]==0x000d0282 && (rgb.avi[1]>>8)==0x082810);
    unsigned sum=0;
    for (unsigned i=0;i<rgb.avi.size();++i) {
        if (i>1) assert(!rgb.avi[i]);
        for (unsigned shift=0;shift<32;shift+=8) sum+=(rgb.avi[i]>>shift)&255;
    }
    assert(sum%256==0);
    for (unsigned r : {0x585b,0x585e,0x584b,0x5867}) {
        Model busy; busy.v[r]|=(r==0x584b?0x10000000u:r==0x5867?0x100u:1u);
        assert(busy.run(Rgb100).result==Refused && !busy.writes);
    }
    for (unsigned i=1;i<=rgb.dmub.sent;++i) {
        Model m; m.failAt=i;
        assert(m.run(Rgb100).result==(i==1?Refused:Lost));
        assert(m.dmub.dead && m.dmub.sent==i);
    }
    for (auto fault : {&Model::badRate,&Model::badSink,&Model::noConfig,&Model::underflow,&Model::dropPacket,&Model::errorHigh}) {
        Model m; m.*fault=true;
        assert(m.run(Rgb100).result==FellBack);
        m.restored();
    }
    Model conflict; conflict.v[0x582c]=2;
    assert(conflict.run(Rgb100).result==FellBack && conflict.avi.empty()); conflict.restored();
    printf("PASS direct RGB, one transition, %u firmware commands, AVI checksum and 60 Hz fallback\n",rgb.dmub.sent);
    for (auto f : target) assert(desk.v[f.first]==f.second);
    for (unsigned i=1;i<=desk.dmub.sent;++i) {
        Model m; m.failAt=i;
        assert(m.run(Desktop).result==(i==1?Refused:Lost));
        assert(m.dmub.dead && m.dmub.sent==i && m.dmub.timeouts==1);
    }
    for (auto fault : {&Model::badRate,&Model::badSink,&Model::noConfig,&Model::underflow}) {
        Model m; m.*fault=true;
        assert(m.run(Desktop).result==FellBack);
        m.restored();
    }
    Model blocked; blocked.noClocks=true; assert(blocked.run(Desktop).result==Refused); blocked.restored();
    Model broken; broken.noBack=true; assert(broken.run(Desktop).result==Lost && broken.highCount==1);
    Model fifo; fifo.noAck=true; assert(fifo.run(Trial).result==Lost);
    printf("PASS %s, simulated %u -> %u -> %u mHz, %u firmware timeout positions and fallback checks\n",
           argc==3?"private replay":"synthetic",rt.low,rt.high,rt.back,desk.dmub.sent);
}
