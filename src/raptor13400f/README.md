# Raptor13400F for the Core i5-13400F

**Staged diagnostic build for macOS 26.7.3 (25G342), Intel x86-64.** The distributed extension reads hardware-controlled performance state (HWP) information on demand. It does not raise clocks. The separate proposal for changing the maximum and desired performance fields could not link on this version of macOS. No installation is part of this project.

## What this can establish

A hardware performance request is expressed in processor-specific units. A maximum value of 46 would correspond to about 3.62 GHz on a P-core using 78.741 MHz units. The measured 3.599 GHz peak interval average is compatible with this hypothesis. A clock sample alone cannot establish which request was actually sent or explain every slow interval.

The probe checks the processor brand, raw signature 0xB06F2, Intel vendor, hybrid and HWP features, virtual machine flag and the observed APIC IDs. Each sample requires 12 logical P-core threads and four E-cores. Other i5-13400F steppings and other APIC maps are intentionally unsupported. The extension does no register work during its start routine.

On a separately validated system where this kext has been loaded, an administrator can request one text sample with the built-in `sysctl -n debug.raptor13400f`. The handler refuses reads for the first 60 seconds of uptime, limits reads to five per second, rejects concurrent samples, and performs one cross-CPU rendezvous per sample. There is no app, login item, polling loop, kernel hook, Lilu dependency or GPU interface. No daemon, installer or EFI configuration is included.

- The report contains APIC ID, core type, read status, HWP capabilities, current request, proposed request, thermal status, package thermal status, APERF and MPERF. Counter and register fields are hexadecimal. A zero read status means the row is incomplete.
- For HWP requests, bits 7–0 are the minimum, 15–8 the maximum, 23–16 the desired performance, and 31–24 the energy preference. The low byte of the capabilities is the hardware maximum. The proposed value is a calculation only.
- The proposal requires all 16 threads, successful reads, thermal margin and a narrow range of P-core capabilities. It rejects a maximum other than 46, package control or unknown override bits, incompatible capabilities and abnormal ranges. A rejected sample reports the original request in the proposed column. Even an eligible sample cannot establish the reason for an OS limit.
- On an eligible frame the proposed P-core maximum is 58, rounded from the rated 4.6 GHz peak using the hybrid scaling factor. Desired performance zero would allow hardware selection. The minimum, energy preference and activity window stay unchanged. E-core requests are preserved. There are no changes to voltage, power limits, current limits, thermal protection or turbo controls.

## Source review

Reviewed the entire [HybridPM implementation at 235a2f6](https://github.com/yusufklncc/intel-gpu-macos-driver/blob/235a2f619fd2088c7dffea80a40c0cd7185ba912/kernel/HybridPM/HybridPM.cpp) by yusufklncc. Credit to that project and the [XE-PM work it cites](https://github.com/JulioNectar/Hackintosh-XPS13Plus-IrisXe-Tahoe) for the scaling hypothesis. Raptor13400F is a separate implementation.

| HybridPM section | Design decision for this PC |
|---|---|
| CPU detection, lines 88–142 | Use the actual chip signature and topology. The OS reports a different CPU model. |
| HWP conversion, lines 145–166 | Consider the exact 46-unit ceiling only. A wider comparison could also raise an intentionally reduced maximum. Upstream's autonomous and energy preference assignments also run outside the conversion block. Keep E-cores entirely unchanged. |
| Turbo policy, lines 169–184 | Omit the package turbo change. A fixed delay alone cannot show readiness. Read PM enablement on each thread. |
| Telemetry, lines 186–255 | Read only the necessary counters and thermal information. Avoid PCI and physical-memory mapping. Use guarded reads and serialize samples. |
| Routing and lifecycle, lines 275–358 | Omit kernel byte-pattern matching, routing and Lilu. Register a single read-only diagnostic and unregister it when the module stops. |

Cross-checks include the [Linux Intel P-state scaling table](https://github.com/torvalds/linux/blob/master/drivers/cpufreq/intel_pstate.c), [HWP field definitions](https://github.com/torvalds/linux/blob/master/arch/x86/include/asm/msr-index.h), [Intel thermal status definitions](https://cdrdv2-public.intel.com/858456/253669-088-sdm-vol-3b.pdf#page=45) and [Apple's x86-64 export list](https://github.com/apple-oss-distributions/xnu/blob/main/config/Unsupported.x86_64.exports). Apple classifies the rendezvous and protected-read interfaces as unsupported. A new OS build requires another compatibility check.

## Build and tests

On the target Intel machine with Apple Command Line Tools installed, run `./test.sh --this-cpu` in this directory. Use `./test.sh` for synthetic input tests without requiring the local model match. The test runs optimized and sanitized C tests. On Intel macOS it also builds and verifies the read-only bundle. `./build.sh` alone writes `build/Raptor13400F.kext` locally, checks the imported symbols against `imports.txt`, rejects raw MSR instructions and verifies the ad hoc signature. It does not grant trust or permission to load.

The actual 25G342 link test used copies in an isolated temporary volume root. The resulting auxiliary collection listed the expected UUIDs for both Raptor13400F and the existing VermilionAccel. The exact Kernel Debug Kit was unavailable, and the scratch build warned that the kext exclusion list was missing. This verifies offline linkage only. Actual boot, runtime counter accuracy, and GPU coexistence remain untested. Do not install this bundle as a performance fix.

## Why the trial is excluded

The separate, non-shipping experiment in Trial.h and Transaction.h would require an explicit administrative request after 120 seconds of uptime. It would recheck each P-core, try a single short change, verify it, and conditionally restore only the requests it still owns. It never continuously reapplies its policy. Requests can change concurrently, and copying an old value over a newer macOS decision could be unsafe. The mock tests cover those conflicts, changing thermal conditions, partial success, failed readback, retry and restoration.

The isolated OS linker rejected the experimental target because no kext exports `_wrmsr_carefully`. A symbol present in the kernel image is insufficient for an auxiliary extension. The default build omits this code and enforces an import allowlist. No raw register-write fallback is provided.

## Rollback

The test changes no active component. Discarding the staged output returns the checkout to a source-only state. No boot repair, NVRAM change, power reset, kext unload or restart is required. A backup of this PC's power preferences, graphics kext and auxiliary collection is held separately from the source tree. An auxiliary collection is tied to its OS installation and should never be copied over an active one.
