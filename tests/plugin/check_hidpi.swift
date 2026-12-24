// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Read-only CoreGraphics inspection, no mode switch. Run with swift.
import CoreGraphics
import Foundation
let main=CGMainDisplayID()
let candidates=CGDisplayCopyAllDisplayModes(main,[kCGDisplayShowDuplicateLowResolutionModes as String:true] as CFDictionary) as? [CGDisplayMode] ?? []
func desc(_ m:CGDisplayMode)->String { "\(m.width)x\(m.height) backed by \(m.pixelWidth)x\(m.pixelHeight) \(m.refreshRate) Hz id=\(m.ioDisplayModeID) flags=\(String(m.ioFlags,radix:16))" }
print("Main display",String(CGDisplayVendorNumber(main),radix:16),String(CGDisplayModelNumber(main),radix:16))
if let m=CGDisplayCopyDisplayMode(main){print("Current",desc(m))}
for m in candidates {print("Public",desc(m),m.isUsableForDesktopGUI())}
for (w,h,d) in [(2560,1440,1),(2304,1296,2),(2048,1152,2),(1920,1080,2),(1707,960,2),(1280,720,2)] {
 let ok=candidates.contains{$0.width==w && $0.height==h && $0.pixelWidth==d*w && $0.pixelHeight==d*h && $0.isUsableForDesktopGUI() && abs($0.refreshRate-100)<1}
 print(ok ? "FOUND" : "UNCONFIRMED","\(w)x\(h) @\(d)x")
}
