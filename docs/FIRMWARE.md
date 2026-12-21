# AMD firmware

The bring-up (`tools/phxctl/bringup_navi32.sh`, `vcn_up.sh`) loads AMD microcode from linux-firmware `amdgpu/`
through the PSP, and VermilionBoot's cold-boot PHY fix (`debug.phxc3`, `src/vermilion-boot/PhxC3Load.h`) embeds one slice of
`dcn_3_2_0_dmcub.bin`. These files are AMD's, under `LICENSE.amdgpu` ([`../LICENSES/LICENSE.amdgpu.txt`](../LICENSES/LICENSE.amdgpu.txt)):
redistribution in binary form only, no reverse engineering, decompilation or disassembly.

**This repository ships no firmware and no excerpt of it**, following nullarc (its `.gitignore` keeps `*.bin` out of
the tree and `tools/fetch_test_firmware.sh` downloads the blobs from linux-firmware). Instead:

1. Run `tools/firmware/fetch_firmware.sh --target navi32`. The default target is the RX 7700 XT.
   The script checks all 13 files in [fw.navi32.lock](../tools/firmware/fw.navi32.lock) against the
   pinned MD5 values and saves them to `~/gpu/fw/navi32`. The offsets in the loader depend on these revisions.
   The RX 7900 XT uses `--target navi31`, [fw.lock](../tools/firmware/fw.lock) and `~/gpu/fw/navi31`.
   Both manifests pin their linux-firmware commit. `LINUX_FIRMWARE_URL` selects a mirror.
2. `tools/firmware/c3_image.py [--fw <dcn_3_2_0_dmcub.bin>]` generates `src/vermilion-boot/phx_c3_image.inc` from your copy
   (it checks the slice's sha256 first). `scripts/build/kext.sh` regenerates it on every build. The generated
   header is a local build input: `.gitignore` keeps it out.
