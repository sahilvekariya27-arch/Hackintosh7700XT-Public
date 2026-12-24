#!/bin/bash
# SPDX-License-Identifier: MIT
# Local build only. No loading or installation.
set -euo pipefail
cd "$(dirname "$0")"
umask 022
out=build
sdk=$(xcrun --sdk macosx --show-sdk-path)
vers=$(xcrun --sdk macosx --show-sdk-version)
headers="$sdk/System/Library/Frameworks/Kernel.framework/Headers"
mkdir -p "$out"
tmp=$(mktemp -d "$out/staging.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
bundle="$tmp/Raptor13400F.kext"
bin="$bundle/Contents/MacOS/Raptor13400F"
mkdir -p "$bundle/Contents/MacOS"
cp Info.plist "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
xcrun clang -arch x86_64 -mmacosx-version-min="$vers" -std=gnu11 -mkernel -nostdinc \
  -isystem "$headers" -isystem "$(xcrun clang -print-resource-dir)/include" \
  -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -DRP_TRIAL=0 \
  -ffile-prefix-map="$PWD"=/raptor -Wall -Wextra -Werror -O2 -fno-common -fno-builtin \
  -c Raptor13400F.c -o "$tmp/cpu.o"
xcrun ld -arch x86_64 -kext -no_fixup_chains -platform_version macos "$vers" "$vers" \
  -o "$bin" "$tmp/cpu.o" "$sdk/usr/lib/libkmod.a"
codesign --sign - --force "$bundle"
codesign --verify --deep --strict "$bundle"
nm -u "$bin" | LC_ALL=C sort > "$tmp/imports"
diff -u imports.txt "$tmp/imports"
otool -tvV "$bin" > "$tmp/assembly"
if grep -E '[[:space:]](wrmsr|rdmsr)([[:space:]]|$)' "$tmp/assembly"; then
  echo "Unexpected raw register access" >&2
  exit 1
fi
# Replace only the output owned by this build. No merge with a stale bundle.
if [[ -e "$out/Raptor13400F.kext" ]]; then
  mv "$out/Raptor13400F.kext" "$tmp/previous.kext"
fi
if ! mv "$bundle" "$out/Raptor13400F.kext"; then
  if [[ -e "$tmp/previous.kext" ]]; then mv "$tmp/previous.kext" "$out/Raptor13400F.kext"; fi
  exit 1
fi
codesign --verify --deep --strict "$out/Raptor13400F.kext"
echo "Built $PWD/$out/Raptor13400F.kext (read-only)"
