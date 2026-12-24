from pathlib import Path
import tempfile,os,stat,shutil
here=Path(__file__).resolve().parent
os.chdir(here)
if not os.getuid() or not __debug__:raise SystemExit('Run as the testing account, with assertions enabled.')
with tempfile.TemporaryDirectory(dir=here) as d:
    d=Path(d);root=d/'RX7700XT'; app=d/'GPU'/'NVMTLDriver.bundle';recovery=d/'Recovery'
    text=(here/'switch.py').read_text()
    text=text.replace('st_uid==info.st_gid==0','st_uid==os.getuid()').replace('meta.st_uid==meta.st_gid==0','meta.st_uid==os.getuid()').replace('st.st_uid==0','st.st_uid==os.getuid()').replace('os.getuid()==0','os.getuid()!=0').replace('os.fchown(f.fileno(),0,0)','pass')
    for k,p in {'app':app,'recovery':recovery,'root':root}.items():
        text='\n'.join(k+'=Path('+repr(str(p))+')' if l.startswith(k+'=Path(') or l.startswith(k+' = Path(') else l for l in text.splitlines())
    (root/'gpu').mkdir(parents=True)
    shutil.copytree('Original/NVMTLDriver.bundle',app)
    for n in [app,*app.rglob('*')]:
        n.chmod(0o755 if n.is_dir() or n.parent.name=='MacOS' else 0o644)
    for name,p,mode in [('phxboot-navi32.sh',root/'gpu',0o755),('inventory.sha256',root,0o644)]:
        shutil.copyfile(here/'Original'/name,p/name);(p/name).chmod(mode)
    c={'__name__':'test','__file__':str(here/'switch.py')};exec(compile(text,'rehearsal','exec'),c)
    assert c['app']==app and c['recovery']==recovery and c['root']==root
    assert all(d in k.parents for k in c['files']+[c['spare']])
    c['main']('--check');c['main']('--install');c['main']('--verify');c['main']('--restore');c['main']('--check-old')
    orig=c['active']
    def fail(v):
        orig(v)
        if v==1:raise RuntimeError('simulated post-install error')
    c['active']=fail
    try:c['main']('--install')
    except RuntimeError as e:assert str(e)=='simulated post-install error'
    else:raise ValueError('rollback not exercised')
    c['main']('--check-old')
    print('PASS unprivileged staging, install, restore and rollback after a forced verification failure in private copies')
