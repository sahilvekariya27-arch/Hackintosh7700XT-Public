// SPDX-License-Identifier: MIT
// Included after phx_pipe0.cpp. Only the root driver's pre-claim path
// can request this switch. No runtime modeset or public MMIO interface.
#include "PhxHdmiRoute.h"

void PhxBringup::watchHdmiFramebuffer() {
    // PhxDisplay starts only after claimAccel. Install the notification
    // before then, ahead of VoodooHDA's later gIOMatchedNotification.
    if (hdmiFramebufferNote) return;
    setProperty("phx-hdmi-framebuffer","waiting for primary");
    if (OSDictionary *match = serviceMatching("PhxAMDFB")) {
        hdmiFramebufferNote = addMatchingNotification(gIOFirstPublishNotification,match,
            phxhdmi::framebufferPublished,static_cast<IOService *>(this));
        match->release();
    }
    if (!hdmiFramebufferNote) setProperty("phx-hdmi-framebuffer","notification unavailable");
}

static bool qhdCodecAttached() {
    auto *gpu = OSDynamicCast(IOPCIDevice, gPhx->getProvider());
    OSDictionary *match = IOService::serviceMatching("VoodooHDADevice");
    IOService *codec = match ? IOService::copyMatchingService(match) : nullptr;
    OSSafeReleaseNULL(match);
    IOService *provider = codec ? codec->getProvider() : nullptr;
    auto *audio = OSDynamicCast(IOPCIDevice, provider);
    const bool ok = gpu && audio && gpu->getProvider() && gpu->getProvider()==audio->getProvider() &&
        gpu->getDeviceNumber()==audio->getDeviceNumber() && gpu->getFunctionNumber()==0 &&
        audio->getFunctionNumber()==1 && audio->configRead32(0)==0xab301002;
    OSSafeReleaseNULL(codec);
    return ok;
}

static const char *qhdTryAudio(phxqhd::Switch &sw, const uint8_t *edid, unsigned len) {
    if (sw.r.result!=phxqhd::Active100 || !sw.rgb || !phxhdmi::stereo(edid,len))
        return "no verified stereo RGB mode";
    if (!qhdCodecAttached()) return "missing GPU codec";
    if (!sw.single() || !sw.clean() || !sw.packetMatches(true)) return "display busy";
    phxhdmi::Audio audio{sw.e.io};
    const char *error = audio.start();
    uint32_t rate=0;
    if (!error && (!sw.measure(true,rate) || !sw.single() || !sw.clean() || !sw.packetMatches(true)))
        error = "display check";
    if (error) {
        const bool restored = audio.restore();
        if (audio.mismatch.reg) {
            char detail[128];
            snprintf(detail,sizeof detail,"%s reg=0x%x value=0x%x mask=0x%x want=0x%x",
                     error,audio.mismatch.reg,audio.observed,audio.mismatch.mask,audio.mismatch.value);
            gPhx->setProperty("phx-hdmi-audio-mismatch",detail);
        }
        if (!restored) return "audio rollback unverified";
    }
    return error;
}
static phxddc::Io qhdDdc(void *c) {
    return {c, p2IoRd, p2IoWr, p2IoDelay};
}
static int qhdReadSink(void *c, phxddc::ScdcStatus *s) {
    phxddc::Diag diag{};
    return phxddc::scdcReadStatus(qhdDdc(c), 0, s, &diag);
}
static bool qhdConfig(void *c, bool high) {
    phxddc::Diag diag{};
    uint8_t version = 0;
    return phxddc::scdcSetTmdsConfig(qhdDdc(c), 0, high, &diag, &version) == phxddc::kOk && version == 1;
}
static bool qhdClocks(void *c) {
    // DAL SetHardMinByFreq like the secondary HDMI plan. Validate
    // DENTIST afterwards. Never write its dividers directly. The first
    // DAL transaction may start at RESP=0 (PhxBringup::dalMessage).
    if (gDalDead || !p2IoRd(c, PHX_SMU_RESP_REG)) return false;
    for (unsigned clk = 8; clk <= 9; ++clk)
        if (p2Dal(c, phxp2::kDalSetHardMinByFreq, (clk << 16) | 425) != 1) return false;
    IOSleep(20);
    return p2PmfwIdle(c);
}

static bool phxQhdClaim(phxqhd::Request requested) {
    // Only the video request is renewed by phxboot-auto. Audio is one-shot.
    const bool audio = requested==phxqhd::Rgb100Audio;
    const auto req = audio ? phxqhd::Rgb100 : requested;
    const char *audioStatus = "video unavailable";
    if (!p2Up() || gPhx->deviceId() != 0x747e || !OSCompareAndSwap(0, 1, &gP2Busy)) return true;
    phxqhd::Report r{};
    r.reason = "display engine busy";
    if (!gP0Enable && !gP0Modes && !gP2.level && !gP2.halted && !gP2.failed && !gP2.dmub.sent &&
        !gDalDead && p2I2cLock(gPhx, 1)) {
        uint8_t edid[256] = {};
        unsigned len = 0;
        phxddc::Diag diag{};
        const auto ddc = qhdDdc(gPhx);
        r.reason = "HDMI EDID";
        if (phxddc::scanoutSource(ddc) == 0x10 &&
            phxddc::readEdid(ddc, 0x10, edid, &len, &diag) == phxddc::kOk &&
            phxqhd::monitor(edid, len, req == phxqhd::Rgb100)) {
            const phxqhd::Env e{p2Env().io, gPhx->p2VramBytes(), &gP2.dmub, p0NowUs, qhdClocks, qhdReadSink, qhdConfig};
            phxqhd::Switch sw{e, r, {}, 0, 0};
            sw.run(req);
            if (audio) audioStatus=qhdTryAudio(sw,edid,len);
        }
        p2I2cLock(gPhx, 0);
    }
    if (audio) {
        gPhx->setProperty("phx-hdmi-audio-status", audioStatus ? audioStatus : "DIG3 pin 9 configured");
        if (!audioStatus) gPhx->watchHdmiFramebuffer();
    }
    char status[384];
    snprintf(status, sizeof status, "request=%u result=%u reason=%s restore=%s initial_mHz=%u high_mHz=%u return_mHz=%u reg=0x%x value=0x%x "
             "unavailable_counters=0x%x last_link_failure=%s dentist=0x%x dmub_rc=%u dmub_sent=%u",
             static_cast<unsigned>(req), static_cast<unsigned>(r.result), r.reason, r.restore, r.low, r.high, r.back, r.mismatch, r.observed,
             r.missingCounters, r.lastLinkFailure, gPhx->p2Rd(0x124), gP2.dmub.lastRc, gP2.dmub.sent);
    gPhx->setProperty("phx-qhd-status", status);
    IOLog("PhxBringup: primary HDMI %s\n", status);
    OSCompareAndSwap(1, 0, &gP2Busy);
    // If recovery could not be verified, fail the claim so that the
    // existing boot daemon takes its firmware recovery path.
    return r.result != phxqhd::Lost;
}
