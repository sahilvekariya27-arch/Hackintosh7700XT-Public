"""Run only in an unprivileged private tree, without any real volume."""
import os,subprocess as sp,sys,shutil,tempfile
from pathlib import Path
if os.getuid()==0 or not __debug__:raise SystemExit('Use the testing account with assertions enabled')
k=Path(sys.argv[1]).resolve()
sections=(k/'Recovery.md').read_text().split('```sh\n')[1:]
assert len(sections)==3
with tempfile.TemporaryDirectory(dir=k) as tmp:
    volume=Path(tmp)/'Mock Data'
    g=volume/'Library/GPUBundles'
    s=volume/'Library/RX7700XT'
    r=volume/'Library/Application Support/RX7700XT-Smoothness-1eaa45982b1d'
    g.mkdir(parents=True);(s/'gpu').mkdir(parents=True);r.mkdir(parents=True)
    for src,bundle,script,inv in [('Original',r,r,r),('Candidate',g,s/'gpu',s)]:
        shutil.copytree(k/src/'NVMTLDriver.bundle',bundle/'NVMTLDriver.bundle')
        for name,parent,mode in [('phxboot-navi32.sh',script,0o755),('inventory.sha256',inv,0o644)]:
            shutil.copyfile(k/src/name,parent/name)
            (parent/name).chmod(mode)
    body='\n'.join(x.split('```',1)[0] for x in sections)
    assert body.startswith('V="/Volumes/Macintosh HD - Data"')
    body=body.replace('V="/Volumes/Macintosh HD - Data"','V="$1"')
    assert '/Volumes/' not in body
    sp.run(['/bin/bash','-eu','-c',body,'mock',str(volume)],check=True)
    assert (g/'NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver').read_bytes()==(k/'Original/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver').read_bytes()
    sp.run(['/usr/bin/codesign','--verify','--deep','--strict',str(g/'NVMTLDriver.bundle')],check=True)
    print('PASS Recovery steps in a private mock Data volume tree')
