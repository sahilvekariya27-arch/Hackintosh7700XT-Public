"""Swap only the two verified RX 7700 XT Metal bundles. Use --verify, --install or --restore."""
import ctypes, hashlib, os, pathlib, stat, subprocess, sys
Path = pathlib.Path
here = Path(__file__).resolve().parent
app = Path('/Library/GPUBundles/NVMTLDriver.bundle')
recovery = Path('/Library/Application Support/RX7700XT-Smoothness-1eaa45982b1d')
spare = recovery/'NVMTLDriver.bundle'
names = ['Contents/Info.plist','Contents/MacOS/NVMTLDriver','Contents/MacOS/libnvmtl_translate.dylib','Contents/_CodeSignature/CodeResources']
old = ['576007a1a7d4fa94f391e00d6ecfb64cdb9d8571b9b226aa1923ae9f5dbf2289', '50e985afb82c5e29d34686d1f49fa9ddb27b48ac6a864ee59c59e9feb90361a5', '3cab4709940584a6374a8200afb944e5a0c2e6ca422e41205a2b535187c196db', '2409efebb1dc2e64af51301579f6828a0fda23248631c9b00d37b9ad14374acb']
new = ['576007a1a7d4fa94f391e00d6ecfb64cdb9d8571b9b226aa1923ae9f5dbf2289', '1eaa45982b1df348bfe2b6fa85ebb4247cc32f6c75a3e7e1200d508868918c69', '3cab4709940584a6374a8200afb944e5a0c2e6ca422e41205a2b535187c196db', '2409efebb1dc2e64af51301579f6828a0fda23248631c9b00d37b9ad14374acb']
def check(ok, detail):
    if not ok: raise RuntimeError(str(detail))
def run(*a): subprocess.run(a, check=True,env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin'})
def verify(path, expected, system=False):
    check(path.is_dir() and not path.is_symlink(),path)
    dirs=['Contents','Contents/MacOS','Contents/_CodeSignature']
    check(set(p.relative_to(path).as_posix() for p in path.rglob('*'))==set(names+dirs),'Extra or missing files in '+str(path))
    for n in ['']+dirs+names:
        p=path/n
        info=p.lstat()
        check(stat.S_ISREG(info.st_mode) if n in names else stat.S_ISDIR(info.st_mode),p)
        if system:
            check(info.st_uid==info.st_gid==0 and stat.S_IMODE(info.st_mode)==(0o644 if n in (names[0],names[3]) else 0o755),('unexpected ownership or permissions',p))
        if n in names:
            check(info.st_nlink==1 and hashlib.sha256(p.read_bytes()).hexdigest()==expected[names.index(n)],p)
    run('/usr/bin/codesign','--verify','--deep','--strict',str(path))
    run('/usr/bin/codesign','--verify','--strict',str(path/names[2]))
def swap():
    rename=ctypes.CDLL(None,use_errno=True).renamex_np
    rename.argtypes=(ctypes.c_char_p,ctypes.c_char_p,ctypes.c_uint)
    rename.restype=ctypes.c_int
    if rename(os.fsencode(app),os.fsencode(spare),2):
        err=ctypes.get_errno()
        raise OSError(err,os.strerror(err))

filehashes = [['5479d278e36487347eba92479ed525303284ab5535387869b439deb5337c3077', '0a2168db3cff3ac5495b8f3c587050cdc63ade3bd0bb17f06403bfd2e8008c80'], ['23b80ad1f1cfe95a1f522d93a35e5910138398590c9ad1572c2546f35211b14f', '5a4a4197c6f8de5fd7993d712de0bc913eb306ce7a8eada7e108814127db0da1']]
import tempfile
root=Path('/Library/RX7700XT')
files=[root/'gpu/phxboot-navi32.sh',root/'inventory.sha256']
modes=[0o755,0o644]
def hashbytes(b):return hashlib.sha256(b).hexdigest()
def checked_data(p,h):
    st=p.lstat()
    check(stat.S_ISREG(st.st_mode) and st.st_nlink==1 and st.st_size<32*1024*1024,p)
    data=p.read_bytes()
    check(hashbytes(data)==h,p)
    return data
def owned(p,i,v):
    meta=p.lstat()
    check(meta.st_uid==meta.st_gid==0 and stat.S_IMODE(meta.st_mode)==modes[i],p)
    return checked_data(p,filehashes[v][i])
def active(version):
    verify(app,[old,new][version],True)
    for i,f in enumerate(files):owned(f,i,version)
def exchange_file(path,i,v,data):
    check(hashbytes(data)==filehashes[v][i],path)
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False) as f:
        tmp=Path(f.name)
        f.write(data)
        f.flush()
        os.fchmod(f.fileno(),modes[i])
        os.fchown(f.fileno(),0,0)
        os.fsync(f.fileno())
    try:
        owned(tmp,i,v)
        if i==0:run('/bin/bash','-n',str(tmp))
        os.replace(tmp,path)
    finally:
        if tmp.exists():tmp.unlink()
def require_rootdir(p,mode=None):
    st=p.lstat()
    check(stat.S_ISDIR(st.st_mode) and st.st_uid==0 and not st.st_mode & 0o022,p)
    if mode is not None:check(stat.S_IMODE(st.st_mode)==mode,p)
def check_local():
    for v,dir in enumerate(['Original','Candidate']):
        verify(here/dir/app.name,[old,new][v])
        for i,f in enumerate(files):checked_data(here/dir/f.name,filehashes[v][i])
    a=(here/'Original'/files[0].name).read_bytes()
    b=(here/'Candidate'/files[0].name).read_bytes()
    check(a.count(old[1].encode())==1 and b==a.replace(old[1].encode(),new[1].encode()+b'|'+bytes([92])+b'\n      '+old[1].encode()),'unexpected boot change')
    x=(here/'Original'/files[1].name).read_text()
    check(x.replace(filehashes[0][0],filehashes[1][0])==(here/'Candidate'/files[1].name).read_text(),'unexpected inventory change')
    run('/bin/bash','-n',str(here/'Candidate'/files[0].name))
def main(cmd):
    check(cmd in ('--check','--verify','--install','--restore','--check-old'),cmd)
    for p in [root,root/'gpu',app.parent,recovery.parent]:require_rootdir(p)
    if cmd in ('--check','--install'):check_local()
    ver=int(cmd in ('--restore','--verify'))
    active(ver)
    if cmd in ('--verify','--check-old','--check'):
        print('Verified system bundle, active script and inventory',ver);return
    check(os.getuid()==0,'Administrator approval required')
    os.umask(0o077)
    if ver==0 and not recovery.exists():recovery.mkdir(mode=0o700)
    require_rootdir(recovery,0o700)
    import fcntl
    lock=os.open(recovery/".transaction.lock",os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    try:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        active(ver)
        transaction(cmd,ver)
    finally:
        os.close(lock)
def transaction(cmd,ver):
    if ver==0 and not spare.exists():
        # Only a signed, verified spare may become the active bundle.
        # Stage the entire bundle before giving it the rollback name.
        work = Path(tempfile.mkdtemp(dir=recovery)) / app.name
        run('/bin/cp','-Rp',str(app),str(work))
        verify(work,old,True)
        for n in names:
            j=names.index(n)
            if old[j]==new[j]:continue
            data=checked_data(here/'Candidate'/app.name/n,new[j])
            with (work/n).open('wb') as f:
                f.write(data);f.flush();os.fsync(f.fileno())
        verify(work,new,True)
        os.rename(work,spare)
        work.parent.rmdir()
    verify(spare,[new,old][ver],True)
    for n in ['', 'Contents','Contents/MacOS','Contents/_CodeSignature']+names:
        check((app/n).stat().st_flags==(spare/n).stat().st_flags,('flag mismatch',n))
    original=[owned(f,i,ver) for i,f in enumerate(files)]
    for i,f in enumerate(files):
        backup=recovery/f.name
        if ver==0 and not backup.exists():exchange_file(backup,i,0,original[i])
        owned(backup,i,0)
    wanted=[owned(recovery/f.name,i,0) if ver else checked_data(here/'Candidate'/f.name,filehashes[1][i]) for i,f in enumerate(files)]
    swapped=False;replaced=[]
    try:
        # New script accepts both builds. Install it first and restore it last.
        if ver:swap();swapped=True
        for i,f in enumerate(files):
            owned(f,i,ver)
            exchange_file(f,i,1-ver,wanted[i])
            replaced.append(i)
        if not ver:swap();swapped=True
        active(1-ver)
        verify(spare,[old,new][ver],True)
        for i,f in enumerate(files):owned(recovery/f.name,i,0)
    except BaseException:
        if swapped:swap()
        for i in reversed(replaced):exchange_file(files[i],i,ver,original[i])
        active(ver)
        raise
    print('Verified active files, spare signed bundle and original startup files after '+cmd)
if __name__=='__main__':
    if len(sys.argv)!=2:raise SystemExit('Expected one operation')
    main(sys.argv[1])
