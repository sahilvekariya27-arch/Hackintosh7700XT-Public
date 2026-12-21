#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Relink the standalone Darwin RADV driver with missing table entries set to NULL.

Run after the normal Ninja build. dyld otherwise searches every loaded image
for thousands of optional Vulkan entry points each time an app opens Metal.
Only the original driver's unresolved weak imports qualify. Everything is
rebuilt in a temporary directory outside Mesa's generated sources.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile

DRIVER = 'src/amd/vulkan/libvulkan_radeon.dylib'
TABLES = {
    'src/amd/vulkan/radv_entrypoints.c': None,
    'src/vulkan/runtime/vk_cmd_enqueue_entrypoints.c': 'src/vulkan/runtime/libvulkan_lite_runtime.a',
    'src/vulkan/runtime/vk_common_entrypoints.c': 'src/vulkan/runtime/libvulkan_lite_runtime.a',
    'src/vulkan/wsi/wsi_common_entrypoints.c': 'src/vulkan/wsi/libvulkan_wsi.a',
}
WEAK = re.compile(r'_(\w+) \[weak-import\] \(from <flat-namespace>\)')
ENTRY = re.compile(r'^(\s*\.\w+ = )(\w+),', re.MULTILINE)


def output(*args):
    return subprocess.check_output(args, text=True)


def imports(lib):
    return {line.strip() for line in output('xcrun', 'dyld_info', '-imports', lib).splitlines()
            if '(from ' in line}


def exports(lib):
    return {line.split(None, 1)[1] for line in output('xcrun', 'dyld_info', '-exports', lib).splitlines()
            if line.strip().startswith('0x')}


def prune(text, missing, used):
    def replace(m):
        if m[2] not in missing:
            return m[0]
        used.add(m[2])
        return m[1] + '0,'
    return ENTRY.sub(replace, text)


def table_sizes(command, name):
    text = output(*command, '-E', '-P', name)
    sizes = {}
    for kind, body in re.findall(r'struct vk_(\w+)_entrypoint_table \{([^{}]+)\};', text):
        if not body.count(';') or body.count(';') != body.count('PFN_'):
            raise SystemExit('Unexpected entry point table fields')
        sizes[kind] = 8 * body.count(';')
    if set(sizes) != {'instance', 'physical_device', 'device'}:
        raise SystemExit('Unexpected entry point table types')
    return sizes


def tables(lib, sizes):
    # The x86_64 dylib uses zero-based VM addresses and classic dyld rebases.
    # Missing imports have a zero slot before binding. Compare every slot,
    # including implemented functions, even if a whole table moved to __TEXT.
    data = Path(lib).read_bytes()
    symbols = output('nm', '-nm', lib)
    found = {}
    for addr, name in re.findall(r'^([0-9a-f]+) \(__\w+,__const\).* (_\w+_entrypoints)$',
                                 symbols, re.MULTILINE):
        start = int(addr, 16)
        size = next(sizes[k] for k in sorted(sizes, key=len, reverse=True)
                    if name.endswith('_' + k + '_entrypoints'))
        if not start or start + size > len(data):
            raise SystemExit('Incompatible Mach-O layout')
        found[name] = data[start:start + size]
    if not found or not any(any(v) for v in found.values()):
        raise SystemExit('Missing entry point tables')
    return found


def relink(work, candidate):
    original = imports(DRIVER)
    weak = {s for s in original if WEAK.fullmatch(s)}
    missing = {WEAK.fullmatch(s)[1] for s in weak}
    if not missing:
        raise SystemExit('No optional entry points found. Check the driver and dyld_info version.')
    db = json.loads(Path('compile_commands.json').read_text())
    used = set()
    sizes = None
    replacements = {}
    for name, archive in TABLES.items():
        entry, = [e for e in db if e['file'] == name]
        source = work / Path(name).name
        source.write_text(prune(Path(name).read_text(), missing, used))
        argv = shlex.split(entry['command'])
        obj = argv[argv.index('-o')+1]
        target = work / Path(obj).name
        if argv[-2:] != ['-c', name] or '-MD' not in argv:
            raise SystemExit('Unrecognized compile command for ' + name)
        compiler = argv[:argv.index('-MD')]
        if archive is None:
            sizes = table_sizes(compiler, name)
        subprocess.run(compiler + ['-c', source, '-o', target], check=True)
        if archive:
            lib = work / Path(archive).name
            if archive not in replacements:
                shutil.copyfile(archive, lib)
                replacements[archive] = lib
            if target.name not in output('ar', '-t', lib).splitlines():
                raise SystemExit('Unexpected archive layout in ' + archive)
            subprocess.run(['ar', 'rs', lib, target], check=True)
        else:
            replacements[obj] = target
    if missing != used:
        raise SystemExit('Unexpected weak imports outside the Vulkan tables')
    link = shlex.split(output('ninja', '-t', 'commands', DRIVER).splitlines()[-1])
    if link[link.index('-o')+1] != DRIVER or any(link.count(k) != 1 for k in replacements):
        raise SystemExit('Unexpected RADV link command')
    replacements[DRIVER] = candidate
    subprocess.run([replacements.get(x, x) for x in link], check=True)
    if imports(candidate) != original - weak or not exports(DRIVER) or exports(DRIVER) != exports(candidate):
        raise SystemExit('Unexpected change in imports or exports')
    slots = tables(DRIVER, sizes)
    if tables(candidate, sizes) != slots:
        raise SystemExit('Dispatch tables changed')
    print(f'All {sum(map(len, slots.values())) // 8} dispatch slots match.')
    print(f'Checked {len(used)} absent entries. All other imports and exported names match.')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('build', type=Path)
    ap.add_argument('out', type=Path)
    args = ap.parse_args()
    dest = args.out.absolute()
    os.chdir(args.build)
    if dest.exists() or dest.is_symlink():
        ap.error('Choose a new file for the candidate')
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        candidate = Path(tmp) / Path(DRIVER).name
        relink(Path(tmp), candidate)
        subprocess.run(['codesign', '-fs', '-', candidate], check=True)
        subprocess.run(['codesign', '--verify', '--strict', candidate], check=True)
        os.replace(candidate, dest)


if __name__ == '__main__':
    main()
