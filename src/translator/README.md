# Shader translator (`libnvmtl_translate.dylib`)

The Metal plugin (`src/metal-plugin`) loads this library at run time to translate Metal AIR (the LLVM IR inside a
`.metallib`) into Vulkan SPIR-V, which RADV then compiles. It is installed next to the plugin, as
`NVMTLDriver.bundle/Contents/MacOS/libnvmtl_translate.dylib` ([docs/INSTALL.md](../../docs/INSTALL.md)).

**License: LGPL-3.0-or-later** ([`LICENSE`](LICENSE) = the GNU LGPL 3.0, [`COPYING`](COPYING) = the GNU GPL 3.0 it
builds on; also in [`../../LICENSES/`](../../LICENSES)). This directory is a complete, buildable source of the library
Vermilion ships, as the LGPL asks: anyone may change it and rebuild the library with `scripts/build/translator.sh`.

| Directory | What | Source |
|---|---|---|
| `translator/` | `metal2vulkan`, the AIR to SPIR-V compiler core with local changes | NullMoth's `nvidia-macos-driver`, tag `v2.6.5`, directory `translator/translator` (git tree `2f1f6b3913f3348d1091d05f4676fe71982eea3e` for the whole `translator/` directory). Upstream of that: https://github.com/steelbrain/metal2vulkan (Anees Iqbal) |
| `wrapper/` | `nvmtl_translate`, the C ABI the plugin calls (`cdylib`), with Vermilion's passes | NullMoth's wrapper (`translator/wrapper` of the same tag) with Vermilion's changes: `tg_struct_info.rs` (retry without the threadgroup struct description), the `OpCopyMemory` lowering and the stage-input rule in `buffer_addresses.rs`, the diagnostics switches in `lib.rs` |
| `LICENSE`, `COPYING` | the license texts shipped with the upstream `translator/` directory | unchanged |

The tree ID above identifies the upstream baseline. Vermilion and Hackintosh7700XT modified the compiler core
and added regression tests. The Navi 32 work includes [texture pointer merging](translator/src/native/emitter/pointers/phi_merge.rs)
when two branches load the same texture slot. The [sampler tests](translator/tests/sampler_descriptor_arrays.rs)
cover that case. The wrapper's `NVMTL_*` switches are optional diagnostics.

## Building

```sh
scripts/build/translator.sh            # x86_64 release build -> build/libnvmtl_translate.dylib, ad-hoc signed
```

It needs a Rust toolchain (1.87 or newer; tested with 1.99.1) with the `x86_64-apple-darwin` target
(`rustup target add x86_64-apple-darwin` on Apple Silicon) and network access for the first `cargo` fetch of the
crates pinned in `wrapper/Cargo.lock` (or `CARGO_NET_OFFLINE=true` with a filled cargo cache).
`TRANSLATOR_TEST=1` also runs the wrapper's tests (these build SPIRV-Tools from source).
The pixel sampler and function-constant tests use small checked-in AIR fixtures.
To validate local captures too, point `NVMTL_K7_DIAGNOSTICS` at a directory containing
`GPUPass.ll`, `named-fixed_vert_lpf_spc.spv` and `named-fixed_frag_lpf_cpf.spv`.

The two optional corpus tests sample the driver cache by default. To run them against a directory
of AIR text files, set `NVMTL_TEST_AIR_DIR` and run `cargo test --locked -- --include-ignored` in
`wrapper/`. Supply enough shaders for at least 101 buffer-address conversions and a storage image.
The standard tests use no local driver cache.

At run time the plugin hands the translator LLVM IR text through `nvmtl_translate`; that path does not run `spirv-val`.
The translator's library entry points, examples and tests validate their output with `spirv-val` from SPIRV-Tools (found
on the search path, or `METAL2VULKAN_SPIRV_VAL`; see `translator/README.md`). Neither `spirv-val` nor the plugin's
`air-opt` tool is part of this repository ([docs/INSTALL.md](../../docs/INSTALL.md)).
