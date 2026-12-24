"""Stage only the tested plugin hash and the resulting startup inventory entry."""
import hashlib
from pathlib import Path
import sys
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
root=Path(sys.argv[1]).resolve()
a,b=root/'Original',root/'Candidate'
metal='NVMTLDriver.bundle/Contents/MacOS'
old,new=(sha(x/metal/'NVMTLDriver') for x in [a,b])
if old==new or sha(a/metal/'libnvmtl_translate.dylib') != sha(b/metal/'libnvmtl_translate.dylib'):
    raise SystemExit("Unexpected Metal pair or translator change")
s='phxboot-navi32.sh'
m='inventory.sha256'
text=(a/s).read_text()
if text.count(old)!=1 or new in text: raise SystemExit('Unrecognized startup version')
(b/s).write_text(text.replace(old,new+'|'+chr(92)+'\n      '+old))
(b/s).chmod(0o700)
t=(a/m).read_text()
if t.count(sha(a/s))!=1 or sha(a/s)+'  gpu/'+s not in t: raise SystemExit('Startup inventory mismatch')
(b/m).write_text(t.replace(sha(a/s),sha(b/s)))
print('Original',old,'Candidate',new)
