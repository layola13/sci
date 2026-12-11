"""Secondary fixed-rate end-of-reply latency, not the redis-benchmark score."""
from pathlib import Path
import argparse,csv,datetime,hashlib,os,socket,subprocess,sys,time
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'scripts'))
from compare_slaredis_hosted import controls
p=argparse.ArgumentParser(description=__doc__)
for x in ('off','on','llvm','client','out'):p.add_argument('--'+x,type=Path,required=True)
p.add_argument('--requests',type=int,default=100000);p.add_argument('--rate',type=int,default=150000)
a=p.parse_args();assert a.requests%800==0 and 3200<=a.requests<=1600000 and 20000<=a.rate<=500000
dest=a.out.resolve();dest.mkdir(parents=True,exist_ok=False);bins={v:getattr(a,v).resolve(strict=True) for v in ('off','on','llvm')};hashes={v:hashlib.sha256(x.read_bytes()).hexdigest()for v,x in bins.items()}
aff=os.sched_getaffinity(0);assert set(range(0,9))<=aff
with (dest/'rows.csv').open('w',newline='')as fp:
 fields='model verb round order arm sha256 utc load1 server_cpus client_cpu requests target_rps measured_rps warmup p50_ms p95_ms p99_ms complete_verified'.split();w=csv.DictWriter(fp,fieldnames=fields);w.writeheader()
 for model,verb in [('poll','GET'),('default','INCR')]:
  server_cpus={1} if model=='poll' else set(range(7));cli_cpu=2 if model=='poll' else 8
  for i,perm in enumerate([('off','on','llvm'),('llvm','on','off'),('on','llvm','off'),('off','llvm','on')],1):
   for j,v in enumerate(perm,1):
    home=dest/f'{model}-{verb}-{i}-{v}';home.mkdir();t=datetime.datetime.now(datetime.timezone.utc).isoformat();load=os.getloadavg()[0]
    with socket.socket()as s:s.bind(('127.0.0.1',0));port=s.getsockname()[1]
    env={k:z for k,z in os.environ.items()if not k.startswith(('SLAREDIS_','SA_TASK_'))};env.update(SLAREDIS_HOST='127.0.0.1',SLAREDIS_PORT=str(port),SA_POLICY_ALLOW_ALL='1')
    if model=='poll':env['SLAREDIS_LOOP_MODEL']='poll'
    with (home/'server.log').open('wb') as log:
     proc=subprocess.Popen([bins[v]],cwd=home,env=env,stdout=log,stderr=log,preexec_fn=lambda:os.sched_setaffinity(0,server_cpus))
     try:
      for _ in range(120):
       if proc.poll() is not None:raise AssertionError('server exited')
       try:controls(port,[(('PING',),b'PONG')]);break
       except OSError:time.sleep(.025)
      else:raise TimeoutError('owned server not ready')
      controls(port,[(('SET','benchcount','10000000'),b'OK'),(('SET','benchkeypad','abcde'),b'OK')])
      q=subprocess.run([a.client.resolve(strict=True),str(port),verb,str(a.requests),str(a.rate)],env=env,capture_output=True,text=True,check=True,timeout=15,preexec_fn=lambda:os.sched_setaffinity(0,{cli_cpu}))
      n,warm,elapsed,p50,p95,p99=map(int,q.stdout.strip().split(','));assert n==a.requests and warm==6400 and 0<p50<=p95<=p99
      end=10000000+(n+warm if verb=='INCR' else 0);controls(port,[(('GET','benchcount'),str(end).encode()),(('GET','benchkeypad'),b'abcde'),(('PING',),b'PONG')]);assert proc.poll() is None
      w.writerow(dict(model=model,verb=verb,round=i,order=j,arm=v,sha256=hashes[v],utc=t,load1=load,server_cpus=','.join(map(str,sorted(server_cpus))),client_cpu=cli_cpu,requests=n,target_rps=a.rate,measured_rps=round(n*1e9/elapsed,2),warmup=warm,p50_ms=p50/1e6,p95_ms=p95/1e6,p99_ms=p99/1e6,complete_verified=n));fp.flush()
     finally:
      if proc.poll() is None:
       proc.terminate()
       try:proc.wait(timeout=3)
       except subprocess.TimeoutExpired:proc.kill();proc.wait()
print('PASS 24 arms with all timed replies fully received and independently matched; capped workload, not peak throughput.')
