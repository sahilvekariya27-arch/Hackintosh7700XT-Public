// SPDX-License-Identifier: MIT
// Included by phx_qhd.cpp after the one-boot audio setup. VoodooHDA's
// framebuffer match reads these two properties directly on IOFramebuffer.
#pragma once
#include "PhxHdmiAudio.h"

namespace phxhdmi {
inline const char *publishRoute(IOService *fb, OSData *edid) {
    auto *source = OSDynamicCast(OSNumber, fb->getProperty("phx-edid-src"));
    if (!source || source->unsigned32BitValue()!=0x10 ||
        fb->getProperty("phx-edid-live")!=kOSBooleanTrue || !edid ||
        !stereo(static_cast<const uint8_t *>(edid->getBytesNoCopy()),edid->getLength()))
        return "no live Lenovo HDMI EDID";

    // AMD audio-codec-info, codec address 0, digital pin NID 9.
    uint8_t pin[] = {0,1,9,0};
    OSObject *prior = fb->getProperty("audio-codec-info");
    auto *info = OSDynamicCast(OSData, prior);
    if (prior && (!info || info->getLength()!=sizeof pin || !info->isEqualTo(pin,sizeof pin)))
        return "codec pin conflict";
    OSObject *display = fb->getProperty("IODisplayEDID");
    if (display && !edid->isEqualTo(display)) return "EDID conflict";
    if (!prior && !fb->setProperty("audio-codec-info",pin,sizeof pin)) return "codec pin publication failed";
    if (!display && !fb->setProperty("IODisplayEDID",edid)) {
        if (!prior) fb->removeProperty("audio-codec-info");
        return "EDID publication failed";
    }
    return "live EDID and pin 9 published";
}

inline bool framebufferPublished(void *target, void *, IOService *fb, IONotifier *) {
    auto *owner = static_cast<IOService *>(target);
    IOService *nub = fb ? fb->getProvider() : nullptr;
    if (!owner || !nub || !owner->getProvider() || nub->getProvider()!=owner->getProvider()) return true;
    auto *head = OSDynamicCast(OSNumber, fb->getProperty("IOFBDependentIndex"));
    if (!head || head->unsigned32BitValue()!=0) return true;
    OSObject *edid = fb->copyProperty("phx-edid");
    owner->setProperty("phx-hdmi-framebuffer",publishRoute(fb,OSDynamicCast(OSData,edid)));
    OSSafeReleaseNULL(edid);
    return true;
}
} // namespace phxhdmi
