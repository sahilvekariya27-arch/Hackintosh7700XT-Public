"""Alternating runs with fresh processes, persistent private caches and raw samples."""
from pathlib import Path
import os, sys, csv, math, statistics, subprocess, time
def pct(data,p):
    return sorted(data)[math.ceil(len(data)*p)-1]
def report(out):
    files=sorted(out.glob('r*-*-*.csv'))
    groups={}
    for path in files:
        run,k,tag=path.stem.split('-')
        records=list(csv.DictReader(path.open()))
        if not records or 'PASS ' not in path.with_suffix('.log').read_text():raise ValueError(str(path))
        groups.setdefault((k,tag),[]).append(records)
    with (out/'summary.csv').open('w') as f:
        w=csv.writer(f)
        w.writerow(['scene','variant','runs','n','encode_p50_us','p50_us','p95_us','p99_us','max_us','over_10ms','run_medians_us'])
        for (k,tag),runs in sorted(groups.items()):
            enc=[float(x['encode_us']) for r in runs for x in r]
            end=[[float(x['completed_us']) for x in r] for r in runs]
            total=sum(end,[])
            row=[k,tag,len(runs),len(total),round(statistics.median(enc),2),round(statistics.median(total),2),pct(total,.95),pct(total,.99),max(total),sum(t>10000 for t in total),' '.join(str(round(statistics.median(s))) for s in end)]
            w.writerow(row);print(*row)
if __name__=='__main__':
    root=Path(sys.argv[1]).resolve()
    out=Path(sys.argv[2]).resolve()
    action=sys.argv[3]
    if action=='report': report(out);sys.exit()
    choices={'control':('Original',-1),'probe0':('Probe',0),'reuse':('Probe',1),'blend':('Probe',2),'both':('Probe',3),'release':('Candidate',-1)}
    plan={'matrix':['control','probe0','reuse','blend','both'],'validate':['control','release']}[action]
    n=int(sys.argv[4]);frames=int(sys.argv[5])
    assert 1<=n<=12 and 1<=frames<=500
    out.mkdir(mode=0o700)
    env={k:v for k,v in os.environ.items() if not k.startswith(('NVMTL_', 'DYLD_', 'MESA_', 'VK_'))}
    for key,folder in [('MESA_SHADER_CACHE_DIR','mesa'),('NVMTL_AIRCACHE','air')]:
        (out/folder).mkdir();env[key]=str(out/folder)
    env.update(NVMTL_ENABLE='1',NVMTL_LOG_PATH=str(out/'metal.log'))
    for variant in ('Original','Candidate'):
        path=root/variant/'NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver'
        with (out/('state-'+variant+'.log')).open('x') as log:
            subprocess.run([str(root/'frames'),str(path),'1','-1','4'],env=env,check=True,timeout=85,stderr=log)
    for r in range(n):
        for k in range(4):
            at=(r+k)%len(plan)
            order=plan[at:]+plan[:at]
            for tag in order:
                location,mode=choices[tag]
                path=root/location/'NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver'
                name='r%02d-%d-%s'%(r,k,tag)
                print(time.strftime('%H:%M:%S'),name,flush=True)
                env['NVMTL_RX_PROBE_MODE']=str(mode)
                with (out/(name+'.csv')).open('x') as result,(out/(name+'.log')).open('x') as log:
                    subprocess.run([str(root/'frames'),str(path),str(frames),str(mode),str(k)],env=env,check=True,timeout=85,stdout=result,stderr=log)
                time.sleep(.08)
    report(out)
