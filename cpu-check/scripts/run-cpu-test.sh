#!/bin/bash
# HansolTS | Hardware Stress Test
# Version: 1.0.0 | Build No.: 2026.11.27.001 | Build Date: 2026-11-27
BASE="$(cd "$(dirname "$0")/.." && pwd)"
exec /usr/bin/python3 -u - "$BASE" "$@" <<'PY'
import csv, os, sys, time, signal, threading, subprocess
from pathlib import Path
from datetime import datetime
import psutil
BRAND = 'HansolTS'
VERSION = '1.0.0'
BUILD_NO = '2026.11.27.001'
BUILD_DATE = '2026-11-27'
base=Path(sys.argv[1]); duration=int(sys.argv[2]) if len(sys.argv)>2 else 1800
method=sys.argv[3] if len(sys.argv)>3 else 'all'; load=int(sys.argv[4]) if len(sys.argv)>4 else 93
if duration<=0 or not 1<=load<=100 or method not in ('all','matrixprod'):
    raise SystemExit('Invalid duration, method or load')
workers=len(os.sched_getaffinity(0)); stamp=datetime.now().strftime('%Y%m%d_%H%M%S')
logs=base/'logs'; logs.mkdir(parents=True,exist_ok=True)
monitor=logs/f'cpu_monitor_{stamp}.csv'; result=logs/f'cpu_stress_{stamp}.log'
lock=threading.Lock()
def ts(): return datetime.now().strftime('%Y-%m-%d %H:%M:%S')
def log(s):
    with lock:
        line=f'[{ts()}] {s}'; print(line,flush=True)
        with result.open('a') as f: f.write(line+'\n')
def build_info():
    log('=' * 60)
    log(f'{BRAND} | Hardware Stress Test | CPU')
    log(f'Version    : {VERSION}')
    log(f'Build No.  : {BUILD_NO}')
    log(f'Build Date : {BUILD_DATE}')
    log('=' * 60)
def readint(p):
    try: return int(p.read_text().strip())
    except (OSError,ValueError): return None
domains={}
for p in sorted(Path('/sys/class/powercap').glob('*rapl:*'),key=lambda p:('mmio' in str(p),str(p))):
    try:
        name=(p/'name').read_text().strip()
        if name.lower().startswith(('package','socket')): domains.setdefault(name,p)
    except OSError: pass
def energy(): return {n:readint(p/'energy_uj') for n,p in domains.items()}
def watts(old,new,dt):
    vals={}
    for n,p in domains.items():
        if old.get(n) is None or new.get(n) is None or dt<=0: continue
        delta=new[n]-old[n]
        if delta<0:
            top=readint(p/'max_energy_range_uj')
            if top is None: continue
            delta+=top
        if delta>=0: vals[n]=delta/1e6/dt
    return (round(sum(vals.values()),2) if domains and len(vals)==len(domains) else 'N/A', '; '.join(f'{n}={v:.2f}' for n,v in vals.items()) or 'N/A')
def temps():
    vals=[]; detail=[]
    try:
        for chip,entries in psutil.sensors_temperatures().items():
            if not chip.startswith(('coretemp','k10temp','zenpower','cpu_thermal','x86_pkg_temp')): continue
            for i,e in enumerate(entries):
                if e.current is not None:
                    vals.append(e.current); detail.append(f'{chip}:{e.label or i}={e.current:.2f}')
    except (OSError,AttributeError): pass
    return (round(max(vals),2) if vals else 'N/A', '; '.join(detail) or 'N/A')
def clocks():
    try:
        vals=[f.current for f in (psutil.cpu_freq(percpu=True) or []) if f.current>0]
        if vals: return tuple(round(x,2) for x in (sum(vals)/len(vals),min(vals),max(vals)))
    except (OSError,NotImplementedError): pass
    return ('N/A',)*3
def capture(p):
    for line in p.stdout: log(line.rstrip())
def interrupt(*a): raise KeyboardInterrupt
signal.signal(signal.SIGTERM,interrupt)
p=None; reader=None; rc=1
build_info()
log(f'CPU Stress Test | workers={workers} | duration={duration}s | load={load}% | method={method}')
log(f'Power sensors: {list(domains) or "N/A"}')
try:
    with monitor.open('w',newline='',buffering=1) as f:
        w=csv.writer(f); w.writerow(['timestamp','elapsed_sec','cpu_utilization_pct','cpu_temp_max_c','cpu_power_total_w','cpu_power_detail','cpu_freq_avg_mhz','cpu_freq_min_mhz','cpu_freq_max_mhz','memory_used_gib','memory_total_gib','memory_utilization_pct','load_avg_1min','cpu_temp_detail'])
        psutil.cpu_percent(None); previous=energy(); prevtime=time.monotonic()
        p=subprocess.Popen(['stress-ng','--cpu',str(workers),'--cpu-load',str(load),'--cpu-method',method,'--timeout',f'{duration}s','--verify','--metrics-brief'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,bufsize=1,start_new_session=True)
        reader=threading.Thread(target=capture,args=(p,),daemon=True); reader.start()
        start=last=time.monotonic()
        while p.poll() is None:
            time.sleep(1); now=time.monotonic(); util=psutil.cpu_percent(None); temp,td=temps(); current=energy(); sampletime=time.monotonic()
            power,pd=watts(previous,current,sampletime-prevtime); previous,prevtime=current,sampletime
            avg,lo,hi=clocks(); mem=psutil.virtual_memory()
            w.writerow([ts(),round(now-start,2),util,temp,power,pd,avg,lo,hi,round(mem.used/2**30,2),round(mem.total/2**30,2),mem.percent,round(os.getloadavg()[0],2),td]); f.flush()
            if now-last>=10:
                log(f'elapsed={now-start:.1f}s CPU={util}% Temp={temp}C Power={power}W Clock={avg}MHz RAM={mem.percent}%'); last=now
        rc=p.wait(); rc=128-rc if rc<0 else rc
except KeyboardInterrupt:
    log('CPU stress interrupted'); rc=130
except Exception as e:
    log(f'ERROR: {e}'); rc=1
finally:
    if p is not None and p.poll() is None:
        try:
            os.killpg(p.pid,signal.SIGTERM); p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid,signal.SIGKILL); p.wait()
        except ProcessLookupError: pass
    if reader is not None: reader.join(timeout=5)
    log('CPU stress completed OK' if rc==0 else 'CPU stress stopped or failed'); log(f'Test end: {ts()}'); log(f'Test exit code: {rc}'); log(f'CPU monitor log: {monitor}'); log(f'CPU stress log: {result}')
    build_info()
sys.exit(rc)
PY
