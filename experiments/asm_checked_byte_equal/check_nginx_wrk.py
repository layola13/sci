"""Same-source three-arm 32-byte hosted nginx comparison, exact real access records, localhost only."""
import argparse, csv, datetime, gzip, hashlib, http.client, os, re, socket, subprocess, time
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for k in ('off','on','llvm','project','wrk','out'):p.add_argument('--'+k,type=Path,required=True)
p.add_argument('--rounds',type=int,choices=range(1,9),default=4);p.add_argument('--seconds',type=int,choices=range(2,11),default=3)
a=p.parse_args();d=a.out.resolve();d.mkdir(exist_ok=False,parents=True);project=a.project.resolve(strict=True);wrk=a.wrk.resolve(strict=True)
bins={s:getattr(a,s).resolve(strict=True)for s in ('off','on','llvm')};sha=lambda f:hashlib.sha256(f.read_bytes()).hexdigest();hashes={s:sha(f) for s,f in bins.items()}
body=(project/'www/hello.txt').read_bytes();assert len(body)==32
template=(project/'slanginx.toml').read_text();assert not re.search(r'^(workers|serve_model)\s*=',template,re.M)
assert set(range(1,9))<=os.sched_getaffinity(0)
orders=[('off','on','llvm'),('llvm','on','off'),('on','llvm','off'),('off','llvm','on')]
fields='connection round order arm utc sha256 server_cpus client_cpus server_ticks hz duration_s load1 rps p99_ms client_completed logged_timed log_extra log_sha256 warm_elapsed_s timed_errors body_bytes log_200_0B unrecognized_log_records complete_log_match connection_header_verified'.split()
with (d/'rows.csv').open('w',newline='') as fp:
 w=csv.DictWriter(fp,fieldnames=fields);w.writeheader()
 for conn in ['keepalive','churn']:
  for i in range(a.rounds):
   for j,tag in enumerate(orders[i%len(orders)],1):
    home=d/f'{conn}-{i+1}-{tag}';home.mkdir();log=home/'access.log'
    with socket.socket()as s:s.bind(('127.0.0.1',0));port=s.getsockname()[1]
    conf=template
    for pat,val in [(r'^port = .+$',f'port = {port}'),(r'^access_log = .+$',f'access_log = "{log}"')]:
     conf,n=re.subn(pat,val,conf,flags=re.M);assert n==1
    (home/'test.toml').write_text(conf);env={k:v for k,v in os.environ.items() if not k.startswith(('SLANGINX_','SA_TASK_'))};env.update(SLANGINX_CONFIG=str(home/'test.toml'),SA_POLICY_ALLOW_ALL='1')
    with (home/'server.log').open('wb')as f:proc=subprocess.Popen([bins[tag]],cwd=project,env=env,stdout=f,stderr=f,preexec_fn=lambda:os.sched_setaffinity(0,set(range(1,7))))
    close_header=[]
    def ordinary(marker):
     c=http.client.HTTPConnection('127.0.0.1',port,timeout=3);c.connect();sock=c.sock
     try:
      for _ in range(2 if conn=='keepalive' else 1):
       c.request('GET','/hello.txt',headers={'User-Agent':marker,'Connection':'close' if conn=='churn' else 'keep-alive'});q=c.getresponse();assert q.status==200 and q.read()==body
       if conn=='keepalive':assert c.sock is sock and not q.will_close
       else:close_header.append(q.will_close)
     finally:c.close()
    def ticks():return sum(map(int,Path(f'/proc/{proc.pid}/stat').read_text().split()[13:15]))
    try:
     for _ in range(140):
      if proc.poll() is not None:raise RuntimeError(f'startup {proc.returncode}')
      try:ordinary('owned-before');break
      except ConnectionRefusedError:time.sleep(.025)
     else:raise TimeoutError('startup')
     t=datetime.datetime.now(datetime.timezone.utc).isoformat();load=os.getloadavg()[0];results={}
     for phase,sec in [('warm',1),('timed',a.seconds)]:
      argv=[str(wrk),'-t2','-c50',f'-d{sec}s','--latency','-H','User-Agent: owned-'+phase]
      if conn=='churn':argv.extend(['-H','Connection: close'])
      argv.append(f'http://127.0.0.1:{port}/hello.txt')
      begin=time.monotonic();t0=ticks();z=subprocess.run(argv,check=True,capture_output=True,text=True,timeout=sec+8,env=env,preexec_fn=lambda:os.sched_setaffinity(0,{7,8}));dt=time.monotonic()-begin;cpu=ticks()-t0;out=z.stdout+z.stderr;(home/(phase+'.wrk')).write_text(out)
      err=[x.strip()for x in out.splitlines()if 'Socket errors:' in x or 'Non-2xx' in x];assert not err,(conn,tag,err)
      n=int(re.search(r'(\d+) requests in',out)[1]);rps=float(re.search(r'Requests/sec:\s*([\d.]+)',out)[1]);v,unit=re.search(r'99%\s+([\d.]+)(us|ms|s)',out).groups();lat=float(v)*{'us':.001,'ms':1,'s':1000}[unit]
      results[phase]=(n,rps,lat,dt,cpu)
     ordinary('owned-after');time.sleep(.45);assert proc.poll() is None
    finally:
     if proc.poll() is None:
      proc.terminate()
      try:proc.wait(timeout=4)
      except subprocess.TimeoutExpired:proc.kill();proc.wait()
    counts={k:0 for k in ('before','after','warm','timed')};zero=0;unknown=0;dg=hashlib.sha256()
    zipped=home/'access.log.gz'
    with log.open('rb')as lf,gzip.open(zipped,'wb',compresslevel=1)as wf:
     for l in lf:
      m=re.fullmatch(rb'127\.0\.0\.1 GET /hello\.txt 200 ([0-9]+) "owned-(before|after|timed|warm)"\n',l)
      if m:
       counts[m[2].decode()]+=1
       if m[1]==b'0':zero+=1
       elif m[1]!=b'32':unknown+=1
      else:unknown+=1
      dg.update(l);wf.write(l)
    assert counts['before']==counts['after']==(2 if conn=='keepalive' else 1)
    # wrk omits up to one still-in-flight request/connection at its cutoff.
    count_ok=all(0<=counts[phase]-results[phase][0]<=50 for phase in ('timed','warm')); header_ok=(conn=='keepalive' or (len(close_header)==2 and all(close_header)))
    complete_ok=(zero==0 and unknown==0 and count_ok and header_ok)
    with gzip.open(zipped,'rb')as back:assert hashlib.file_digest(back,'sha256').hexdigest()==dg.hexdigest()
    log.unlink()  # Only this new generated arm's own log, after byte-exact archived copy.
    num,rps,lat,dt,cpu=results['timed'];w.writerow(dict(connection=conn,round=i+1,order=j,arm=tag,utc=t,sha256=hashes[tag],server_cpus='1-6',client_cpus='7-8',server_ticks=cpu,hz=os.sysconf('SC_CLK_TCK'),duration_s=dt,load1=load,rps=rps,p99_ms=lat,client_completed=num,logged_timed=counts['timed'],log_extra=counts['timed']-num,log_sha256=dg.hexdigest(),warm_elapsed_s=results['warm'][3],timed_errors=0,body_bytes=len(body),log_200_0B=zero,unrecognized_log_records=unknown,complete_log_match=complete_ok,connection_header_verified=header_ok));fp.flush()
print('Finished: consult every per-arm complete_log_match; any False means the strict window has NOT passed.')
