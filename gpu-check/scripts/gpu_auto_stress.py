# HansolTS | Hardware Stress Test
# Version: 1.0.0 | Build No.: 2026.11.27.001 | Build Date: 2026-11-27
import argparse, csv, math, os, signal, statistics, subprocess, sys, time
from collections import deque
GIB=2**30; MIB=2**20

def query(fields,uuid=None):
    cmd=['nvidia-smi',f'--query-gpu={fields}','--format=csv,noheader,nounits']
    if uuid: cmd+=['-i',uuid]
    return [[x.strip() for x in row] for row in csv.reader(subprocess.check_output(cmd,text=True,timeout=10).splitlines()) if row]
def num(x):
    v=float(x)
    if not math.isfinite(v): raise RuntimeError('Invalid sensor reading')
    return v
def clamp(x,lo,hi): return max(lo,min(hi,x))
def interrupt(*a): raise KeyboardInterrupt

def worker(args):
    import torch
    uuid=args.worker
    def log(s): print(f'[{time.strftime("%Y-%m-%d %H:%M:%S")}] [{uuid}] {s}',flush=True)
    if not torch.cuda.is_available() or torch.cuda.device_count()!=1: raise RuntimeError('Expected one CUDA GPU per worker')
    torch.cuda.set_device(0); torch.set_grad_enabled(False)
    name,raw=query('name,power.limit',uuid)[0]; limit=num(raw)
    if limit<=0: raise RuntimeError('Invalid power limit')
    target=limit*args.target_pct/100; lo=target-limit/60; hi=target+limit/60
    def sensors():
        p,t=map(num,query('power.draw,temperature.gpu',uuid)[0])
        if t>=args.max_temp: raise RuntimeError(f'Temperature limit reached: {t:.2f} C')
        return p,t
    sensors()
    free,total=torch.cuda.mem_get_info(); n=8192 if total<=25*GIB else 12288 if total<=49*GIB else 16384
    reserve=max(2*GIB,int(total*.08))
    while n>4096 and (6*n*n+reserve>free or 6*n*n>total*args.mem_frac): n//=2
    matrix_bytes=6*n*n
    if matrix_bytes+reserve>free or matrix_bytes>=total*args.mem_frac: raise RuntimeError('Insufficient VRAM or target fraction')
    log(f'GPU: {name} | torch={torch.__version__} | CUDA={torch.version.cuda} | VRAM={total/GIB:.2f}GiB free={free/GIB:.2f}GiB')
    log(f'Power Limit: {limit:.2f} W | Target Power: {target:.2f} W | Target Range: {lo:.2f}-{hi:.2f} W')
    log(f'Matrix: {n} | VRAM target: {args.mem_frac*100:.1f}% | Duration: {args.duration}s | Temperature Stop: {args.max_temp} C')
    a=torch.empty((n,n),device='cuda',dtype=torch.float16); b=torch.empty_like(a); c=torch.empty_like(a)
    a.uniform_(-.5,.5); b.uniform_(-.5,.5); torch.cuda.synchronize(); log('Matrix allocation OK')
    free,total=torch.cuda.mem_get_info(); count=min(max(0,int(total*args.mem_frac)-matrix_bytes),max(0,free-reserve))//2
    if count<=0: raise RuntimeError('Insufficient VRAM for memory test')
    extra=torch.empty(count,device='cuda',dtype=torch.float16); extra.fill_(1); torch.cuda.synchronize(); sensors()
    log(f'Extra VRAM allocation OK: {count*2/GIB:.2f} GiB')
    for _ in range(3): torch.mm(a,b,out=c)
    torch.cuda.synchronize(); sensors()
    if not torch.isfinite(c).all().item(): raise RuntimeError('Warm-up validation failed')
    log('GPU warm-up completed')
    chunk=64*MIB//2; pos=0; sign=1; sweeps=loops=0
    duty=args.target_pct/100; history=deque(maxlen=3); samples=[]; stable=[]; max_temp=0
    start=last=lastcheck=time.monotonic(); log('Automatic GPU stress started')
    def validate():
        if not torch.isfinite(c).all().item(): raise RuntimeError('NaN or Inf detected')
        stride=1048576
        if pos and not torch.all(extra[:pos:stride]==-sign).item(): raise RuntimeError('VRAM sample mismatch')
        if pos<count and not torch.all(extra[pos::stride]==sign).item(): raise RuntimeError('VRAM sample mismatch')
    while time.monotonic()-start<args.duration:
        tick=time.monotonic(); torch.mm(a,b,out=c); end=min(pos+chunk,count); extra[pos:end].neg_(); pos=end
        if pos==count: pos=0; sign=-sign; sweeps+=1
        torch.cuda.synchronize(); active=time.monotonic()-tick; loops+=1
        delay=active*(1/duty-1)
        if delay>0: time.sleep(delay)
        now=time.monotonic()
        if now-last>=2:
            power,temp=sensors(); max_temp=max(max_temp,temp); history.append(power); avg=statistics.mean(history); samples.append(power)
            elapsed=time.monotonic()-start
            if elapsed>=30: stable.append(power)
            if not lo<=avg<=hi: duty=clamp(duty+clamp((target-avg)/limit*.30,-.05,.05),.15,1)
            free,total=torch.cuda.mem_get_info()
            log(f'elapsed={elapsed:.1f}s power={power:.2f}W avg_power={avg:.2f}W target={target:.2f}W temp={temp:.2f}C duty={duty*100:.2f}% sleep={delay*1000:.2f}ms vram={(total-free)/GIB:.2f}GiB loops={loops} vram_sweeps={sweeps}')
            last=time.monotonic()
        if now-lastcheck>=30:
            validate(); log('Compute / VRAM sample validation OK'); lastcheck=time.monotonic()
    validate(); _,temp=sensors(); max_temp=max(max_temp,temp)
    log(f'Total loops: {loops} | Total VRAM sweeps: {sweeps} | Max sampled temperature: {max_temp:.2f} C')
    if sweeps==0: log('WARNING: No complete VRAM sweep')
    values=stable or samples
    if values:
        avg=statistics.mean(values); hits=sum(lo<=p<=hi for p in values)
        log(f'Average Power: {avg:.2f} W | Minimum Power: {min(values):.2f} W | Maximum Power: {max(values):.2f} W')
        log(f'Target Range Samples: {100*hits/len(values):.2f}%')
        log('Average power target: '+('ACHIEVED' if lo<=avg<=hi else 'NOT ACHIEVED'))
    else: log('Power statistics unavailable')
    log('GPU stress completed OK'); return 0

def main():
    p=argparse.ArgumentParser(); p.add_argument('--duration',type=int,default=1800); p.add_argument('--target-pct',type=float,default=95); p.add_argument('--mem-frac',type=float,default=.85); p.add_argument('--max-temp',type=float,default=85); p.add_argument('--worker'); a=p.parse_args()
    if a.duration<=0 or not 20<=a.target_pct<=98 or not .1<=a.mem_frac<=.9 or not 50<=a.max_temp<=95: p.error('Invalid test options')
    signal.signal(signal.SIGTERM,interrupt)
    if a.worker: return worker(a)
    gpus=query('uuid,name'); procs=[]
    if not gpus: raise RuntimeError('No NVIDIA GPU detected')
    print(f'Detected GPU count: {len(gpus)}',flush=True)
    try:
        for uuid,name in gpus:
            print(f'Starting GPU: {name} / {uuid}',flush=True)
            env=os.environ.copy(); env['CUDA_VISIBLE_DEVICES']=uuid
            procs.append(subprocess.Popen([sys.executable,'-u',os.path.abspath(__file__),*sys.argv[1:],'--worker',uuid],env=env))
        while True:
            codes=[x.poll() for x in procs]
            if any(c is not None and c!=0 for c in codes): raise RuntimeError(f'GPU worker failed: {codes}')
            if all(c==0 for c in codes): print('ALL GPU STRESS TESTS COMPLETED OK',flush=True); return 0
            time.sleep(1)
    finally:
        for x in procs:
            if x.poll() is None: x.terminate()
        for x in procs:
            try: x.wait(timeout=10)
            except subprocess.TimeoutExpired: x.kill(); x.wait()
if __name__=='__main__':
    try: sys.exit(main())
    except KeyboardInterrupt: print('GPU stress interrupted',flush=True); sys.exit(130)
    except Exception as e: print(f'ERROR: {e}',flush=True); sys.exit(1)
