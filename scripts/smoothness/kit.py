"""Local, manual operations for the tested build. No daemon and no restart."""
import os,sys,hashlib,tempfile,shlex,subprocess as sp,zipfile,shutil,datetime
from pathlib import Path
base=Path(__file__).resolve().parent
os.chdir(base)
os.umask(0o077)
env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','HOME':os.environ['HOME'],'TMPDIR':os.environ.get('TMPDIR','/tmp')}
def require(ok,message):
    if not ok:raise SystemExit(message)
def digest(b):return hashlib.sha256(b).hexdigest()
def run(*args,**kwargs):
    sp.run(args,check=True,env=env,**kwargs)
def text(*args):
    return sp.check_output(args,text=True,env=env).strip()
def verify_kit():
    run('/usr/bin/shasum','-a','256','-c','Package.sha256',stdout=sp.DEVNULL)
    print('Package checksums verified.',flush=True)
def check(mode):
    run('/usr/bin/python3','-I',str(base/'switch.py'),mode)
def ensure_target():
    require(text('/usr/bin/sw_vers','-buildVersion')=='25G342','Different macOS build. Revalidate this package.')
    run('/usr/bin/shasum','-a','256','-c','Stack.sha256',stdout=sp.DEVNULL)
    vals=text('/usr/sbin/sysctl','-n','debug.nvaccel_iop_fail','debug.phxfb_flip_timeouts','debug.nvaccel_surface_gpu_timeouts','debug.phxfb_refresh','debug.phxscan','debug.phxfb_flip','debug.nvaccel_iop_async_drop')
    require(vals.split()==['0','0','0','100000','0','1','0'],'Current GPU state differs from the healthy 100 Hz test system.')
    require('fault STATUS 0x00000000' in text('/usr/sbin/sysctl','-n','debug.phxfaultdef_stat'),'GPU fault detected')
    require('RX 7700 XT' in text('/usr/sbin/system_profiler','SPDisplaysDataType'),'Different GPU')
def backup():
    check('--check')
    dest=Path(tempfile.mkdtemp(dir=str(base),prefix='Before-'))
    orig=Path('/Library/GPUBundles')
    bundle=orig/'NVMTLDriver.bundle'
    source={p.relative_to(orig).as_posix():p for p in bundle.rglob('*') if p.is_file()}
    for p in [orig/'nvmtl-allow.txt',Path('/Library/RX7700XT/gpu/phxboot-navi32.sh'),Path('/Library/RX7700XT/inventory.sha256')]:
        source[p.name]=p
    archive=dest/'Live.zip'
    with zipfile.ZipFile(archive,'x',compression=zipfile.ZIP_DEFLATED) as z:
        for name,p in source.items():z.write(p,name)
    with zipfile.ZipFile(archive) as z:
        require(z.testzip() is None,'Bad archive')
        for name,p in source.items():
            require(z.read(name)==p.read_bytes()==(base/'Original'/name).read_bytes(),'Backup mismatch '+name)
    (dest/'Live.sha256').write_text(digest(archive.read_bytes())+'  Live.zip\n')
    check('--check')
    print('Verified backup at',archive,flush=True)
def admin(mode):
    require(mode in ('--install','--restore'),'Invalid action')
    src=(base/'switch.py').read_bytes()
    expected=next(line.split()[0] for line in Path('Package.sha256').read_text().splitlines() if line.endswith('  ./switch.py'))
    require(digest(src)==expected,'Switch script mismatch')
    # Pass the already verified source to the local prompt, without reopening it as root.
    code='__file__='+repr(str(base/'switch.py'))+'\n'+src.decode()
    command=shlex.join(['/usr/bin/python3','-I','-c',code,mode])
    prompt=('Install the RX 7700 XT Metal test and its startup checksum. No restart.' if mode=='--install' else 'Restore the saved RX 7700 XT Metal plugin and startup files. No restart.')
    run('/usr/bin/osascript','-e','on run argv','-e','with timeout of 300 seconds','-e','do shell script (item 1 of argv) with administrator privileges with prompt "'+prompt+'"','-e','end timeout','-e','end run',command)
def diagnose():
    run('/usr/bin/sw_vers')
    run('/usr/sbin/sysctl','kern.boottime','debug.phxfb_refresh','debug.nvaccel_iop_ok','debug.nvaccel_iop_fail','debug.nvaccel_iop_async_drop','debug.nvaccel_surface_gpu_timeouts','debug.phxfb_flip_timeouts','debug.nvaccel_iop_copy_us','debug.nvaccel_surface_gpu_wait_max_us')
    print('\n'.join(line for line in text('/usr/sbin/system_profiler','SPDisplaysDataType','SPAudioDataType').splitlines() if any(x in line for x in ['RX 7700','Metal Support','Resolution','UI Looks','Lenovo','Default Output','Lane Width','VRAM'])))
    run('/usr/bin/shasum','-a','256','/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver','/Library/RX7700XT/gpu/phxboot-navi32.sh')
def command(op):
    if op=='Diagnostics':diagnose();return
    if op=='Rollback':
        # Keep rollback independent of missing benchmark tools and live GPU health.
        installed=digest(Path('/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver').read_bytes())
        if installed=='50e985afb82c5e29d34686d1f49fa9ddb27b48ac6a864ee59c59e9feb90361a5':
            check('--check-old');print('Original already active.');return
        check('--verify');admin('--restore');check('--check-old');return
    verify_kit()
    if op=='Backup':backup();return
    if op=='Rehearse':
        check('--check')
        run('/usr/bin/python3','-I','rehearse.py');return
    ensure_target()
    if op=='Benchmark':
        dest=Path(tempfile.mkdtemp(dir=str(base),prefix='Benchmark-'))
        print('Writing raw timing data to',dest,flush=True)
        run('/usr/bin/python3','-I','compare.py',str(base),str(dest/'offscreen'),'validate','4','60')
        with (dest/'screen.csv').open('x') as f:run(str(base/'presentation'),'7',stdout=f)
        run('/usr/bin/python3','-I','display.py',str(dest/'screen.csv'))
        ensure_target();return
    if op=='Install':
        print('The installer replaces the Metal bundle, adds its verified hash to the existing startup script and updates the inventory. Save your work and keep Recovery.md available. No apps will be closed.',flush=True)
        backup()
        run('/usr/bin/python3','-I','rehearse.py')
        ensure_target()
        admin('--install')
        try:
            check('--verify')
            ensure_target()
        except BaseException:
            print('Verification failed. Requesting rollback.',flush=True)
            admin('--restore');check('--check-old');raise
        print('Installed. Running apps and WindowServer keep their previous version until relaunched.')
        return
    raise SystemExit('Unknown operation')
if __name__=='__main__': command(sys.argv[1])
