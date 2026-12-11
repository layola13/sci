"""Fixed-count diagnostic separate from wrk: t2/c50, ordinary strict 32-byte complete replies and real logs."""
import argparse,csv,datetime,gzip,hashlib,http.client,os,re,socket,subprocess,time
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for k in ('off','on','llvm','project','client','out'):p.add_argument('--'+k,type=Path,required=True)
p.add_argument('--rounds',type=int,choices=range(1,9),default=4)
p.add_argument('--keepalive-n',type=int,default=200000);p.add_argument('--churn-n',type=int,default=20000)
a=p.parse_args();assert all(i%50==0 and 50<=i<=2000000 for i in (a.keepalive_n,a.churn_n))
d=a.out.resolve();d.mkdir(exist_ok=False,parents=True);project=a.project.resolve(strict=True);client=a.client.resolve(strict=True)
bins={s:getattr(a,s).resolve(strict=True)for s in ('off','on','llvm')};sha=lambda f:hashlib.sha256(f.read_bytes()).hexdigest();hashes={s:sha(f) for s,f in bins.items()}
bodyfile=project/'www/hello.txt';body=bodyfile.read_bytes();assert len(body)==32
template=(project/'slanginx.toml').read_text();assert not re.search(r'^(workers|serve_model)\s*=',template,re.M)
assert set(range(1,9))<=os.sched_getaffinity(0)
orders=[('off','on','llvm'),('llvm','on','off'),('on','llvm','off'),('off','llvm','on')]
fields='connection round order arm utc sha256 client_sha256 server_cpus client_cpus server_ticks hz load1 rps latency_p50_ms latency_p95_ms p99_ms active_ms checked_32byte_bodies opened_sockets timed_log_records total_log_records log_sha256 warm_n timed_errors'.split()
with (d/'rows.csv').open('w',newline='') as fp:
 w=csv.DictWriter(fp,fieldnames=fields);w.writeheader()
 for conn in ('keepalive','churn'):
  for i in range(a.rounds):
   for j,tag in enumerate(orders[i%len(orders)],1):
    home=d/f'{conn}-{i+1}-{tag}';home.mkdir();log=home/'access.log'
    with socket.socket()as s:s.bind(('127.0.0.1',0));port=s.getsockname()[1]
    conf=template
    for pat,val in [(r'^port = .+$',f'port = {port}'),(r'^access_log = .+$',f'access_log = "{log}"')]:
     conf,n=re.subn(pat,val,conf,flags=re.M);assert n==1
    (home/'test.toml').write_text(conf);env={k:v for k,v in os.environ.items() if not k.startswith(('SLANGINX_','SA_TASK_'))};env.update(SLANGINX_CONFIG=str(home/'test.toml'),SA_POLICY_ALLOW_ALL='1')
    with (home/'server.log').open('wb')as ff:proc=subprocess.Popen([bins[tag]],cwd=project,env=env,stdout=ff,stderr=ff,preexec_fn=lambda:os.sched_setaffinity(0,set(range(1,7))))
    def ordinary(mark):
     c=http.client.HTTPConnection('127.0.0.1',port,timeout=3)
     try:
      c.request('GET','/hello.txt',headers={'User-Agent':'owned-'+mark});resp=c.getresponse();assert resp.status==200 and resp.read()==body
     finally:c.close()
    def ticks():return sum(map(int,Path(f'/proc/{proc.pid}/stat').read_text().rsplit(')',1)[-1].split()[11:13]))
    try:
     for _ in range(160):
      if proc.poll() is not None:raise RuntimeError('early server exit')
      try:ordinary('before');break
      except ConnectionRefusedError:time.sleep(.025)
     else:raise TimeoutError('ready')
     utc=datetime.datetime.now(datetime.timezone.utc).isoformat();load=os.getloadavg()[0];data={}
     for phase,n in [('warm',1000),('timed',a.churn_n if conn=='churn' else a.keepalive_n)]:
      b=ticks();q=subprocess.run([client,str(port),conn,str(n),bodyfile,phase,'7','8'],capture_output=True,text=True,timeout=110,preexec_fn=lambda:os.sched_setaffinity(0,{7,8}));t=ticks()-b
      (home/(phase+'.out')).write_text(q.stdout+q.stderr);q.check_returncode();vals=list(map(int,q.stdout.strip().split(',')));assert len(vals)==6 and vals[0]==n and vals[1]==(n if conn=='churn' else 50) and vals[2]>0
      data[phase]=[*vals,t]
     ordinary('after');time.sleep(.45);assert proc.poll() is None
    finally:
     if proc.poll() is None:
      proc.terminate()
      try:proc.wait(timeout=4)
      except subprocess.TimeoutExpired:proc.kill();proc.wait()
    counts={k:0 for k in ('before','after','timed','warm')};dg=hashlib.sha256();archive=home/'access.log.gz'
    with log.open('rb')as src,gzip.open(archive,'wb',compresslevel=1)as dest:
     for l in src:
      m=re.fullmatch(rb'127\.0\.0\.1 GET /hello\.txt 200 32 "owned-(before|after|timed|warm)"\n',l);assert m,'unexpected status, size or log record';counts[m[1].decode()]+=1;dg.update(l);dest.write(l)
    assert counts==dict(before=1,after=1,warm=data['warm'][0],timed=data['timed'][0]),(tag,conn,counts)
    with gzip.open(archive,'rb')as back:assert hashlib.file_digest(back,'sha256').hexdigest()==dg.hexdigest()
    log.unlink() # Only this arm's generated file after byte-verified archive.
    n,opened,ns,p50,p95,p99,t=data['timed'];w.writerow(dict(connection=conn,round=i+1,order=j,arm=tag,utc=utc,sha256=hashes[tag],client_sha256=sha(client),server_cpus='1-6',client_cpus='7,8',server_ticks=t,hz=os.sysconf('SC_CLK_TCK'),load1=load,rps=n*1e9/ns,latency_p50_ms=p50/1e6,latency_p95_ms=p95/1e6,p99_ms=p99/1e6,active_ms=ns/1e6,checked_32byte_bodies=n,opened_sockets=opened,timed_log_records=counts['timed'],total_log_records=sum(counts.values()),log_sha256=dg.hexdigest(),warm_n=data['warm'][0],timed_errors=0));fp.flush()
print('PASS all exact response bodies, complete matching owned logs, and requested sockets')
