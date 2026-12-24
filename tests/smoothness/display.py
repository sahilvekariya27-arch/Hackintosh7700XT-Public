"""Software observations of the framebuffer present counter, not panel light output."""
import csv,sys,statistics as stats,math
for name in sys.argv[1:]:
    with open(name) as f:data=[{k:int(v) for k,v in row.items()} for row in csv.DictReader(f)]
    if not data or data[-1]['t_us']<5000000:raise SystemExit('Short or aborted presentation test')
    data=[x for x in data if 500000<=x['t_us']<data[-1]['t_us']-250000]
    if len(data)<2:raise SystemExit('No steady motion')
    def diff(k):return data[-1][k]-data[0][k]
    def times(k):
        values=sorted((b[k]-a[k])/1000 for a,b in zip(data,data[1:]) if b['nvaccel_iop_ok']==a['nvaccel_iop_ok']+1)
        return [round(stats.median(values),3),values[math.ceil(.95*len(values))-1],values[math.ceil(.99*len(values))-1],max(values)]
    f=diff('nvaccel_iop_ok');s=diff('t_us')/1e6
    print(name.split('/')[-1], 'observed', f, 'fps',round(f/s,2),'vblank/s',round(diff('phxfb_vbl_n')/s,2),'gap histogram',[diff('nvaccel_iop_gap'+str(i)) for i in range(1,5)],'unsampled',f+1-len(data),'interval ms p50 p95 p99 max',times('t_us'),'copy ms',times('nvaccel_iop_copy_us_sum'))
