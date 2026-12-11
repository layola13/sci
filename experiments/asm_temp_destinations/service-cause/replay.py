"""Local diagnostic. Public paced fixture semantics, exact sealed executables, no production code edits."""
import csv,ctypes,hashlib,json,os,pathlib,platform,select,socket,statistics,subprocess,sys,time
from pathlib import Path as P
import argparse,itertools
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("kind",choices=("fixed","burst"))
for k in ("old","llvm","client","out"):p.add_argument("--"+k,required=True,type=P)
p.add_argument("--candidate",type=P,help="optional exact retained ELF; if unavailable omit B, never substitute")
p.add_argument("--rate",type=int,default=150000);p.add_argument("--requests",type=int);p.add_argument("--rounds",type=int)
cfg=p.parse_args()
root=P(__file__).resolve().parents[3];dest=cfg.out.resolve()
sys.path.insert(0,str(root/"scripts"))
from compare_slaredis_hosted import controls
PTH={"A":cfg.old.resolve(strict=True),"L":cfg.llvm.resolve(strict=True)};PTH["a"]=PTH["A"]
if cfg.candidate:PTH["B"]=cfg.candidate.resolve(strict=True)
HS={"A":"6e6296a78c04c09d9bd69d87fff624bd08d8e5a035edfce83a17c484d9eb9f3c","B":"0916a02ddbc39eb9259e63cee1f33ef9e18796fe9e85ed352427b599cf817261","L":"55e0804bc46103124e72b8ff56c193cbe9b04da976598f6e7f61acb7c2cad79f"};HS["a"]=HS["A"]
for k in PTH: assert hashlib.sha256(PTH[k].read_bytes()).hexdigest()==HS[k]
cl=cfg.client.resolve(strict=True); cpu_count=int(os.sysconf("SC_CLK_TCK")); lib=ctypes.CDLL(None,use_errno=True)
def remote_clock(pid):
 c=ctypes.c_int(0);r=lib.clock_getcpuclockid(ctypes.c_int(pid),ctypes.byref(c))
 if r:return None
 try:return time.clock_gettime_ns(c.value)
 except OSError:return None
def snap(pid):
 d=P("/proc")/str(pid);t0=time.monotonic_ns();cpu=remote_clock(pid);s=(d/"stat").read_text().rsplit(")",1)[1].split()
 ts={}
 for t in (d/"task").iterdir():
  try:
   f=list(map(int,(t/"schedstat").read_text().split())); u=(t/"status").read_text().splitlines()
   h={k:int(v.strip())for line in u if "ctxt_switches:"in line for k,v in [line.split(":",1)]}
   if len(f)==3:ts[t.name]=[f[0],f[1],f[2],h.get("voluntary_ctxt_switches",0),h.get("nonvoluntary_ctxt_switches",0)]
  except (FileNotFoundError,PermissionError):pass
 return dict(utc=time.time(),at_ns=t0,end_ns=time.monotonic_ns(),pid=pid,clock_ns=cpu,user=int(s[11]),sys=int(s[12]),minor=int(s[7]),maj=int(s[9]),threads=int(s[17]),task=ts)
def diff(b,e):
 out={k:e[k]-b[k] for k in ["user","sys","minor","maj"]};out["clock_ns"]=e["clock_ns"]-b["clock_ns"] if b["clock_ns"]is not None and e["clock_ns"]is not None else None
 ids=b["task"].keys()&e["task"].keys();out["stable_threads"]=b["task"].keys()==e["task"].keys() and bool(ids);out["threads"]=len(ids)
 for j,k in enumerate(["run","rqwait","slice","vcs","ivcs"]):
  out[k]=sum(e["task"][x][j]-b["task"][x][j] for x in ids) if out["stable_threads"] else None
 return out
def line(p,s):
 r=select.select([p.stdout],[],[],12)[0]
 if not r:raise TimeoutError("client "+s)
 actual=p.stdout.readline().strip()
 if actual!=s.encode():raise AssertionError((s,actual,p.poll()))
def go(p):p.stdin.write(b"GO\n");p.stdin.flush()
rate=cfg.rate;requests=(200000 if cfg.kind=="fixed"else 160000) if cfg.requests is None else cfg.requests
rounds=(8 if cfg.kind=="fixed"else 4) if cfg.rounds is None else cfg.rounds
assert 1<=rounds<=8 and requests%800==0 and 3200<=requests<=1600000 and 20000<=rate<=500000
assert set(range(9))<=os.sched_getaffinity(0),"fixed original CPU layout unavailable"
loc=dest;loc.mkdir(parents=True,exist_ok=False)
src=P(__file__).with_name("paced-clock.c"if cfg.kind=="fixed"else"paced-groups.c")
(loc/"inputs.json").write_text(json.dumps(dict(elf={a:HS[a]for a in PTH},client=hashlib.sha256(cl.read_bytes()).hexdigest(),source=hashlib.sha256(src.read_bytes()).hexdigest(),cpus=sorted(os.sched_getaffinity(0)),tick_hz=cpu_count,platform=platform.platform(),clock="CLOCK_MONOTONIC"),indent=2))
labels=["full","due_to_full","prior_wave","wake","fanout","send_to_poll","poll_to_recv"]
orders=["AaLB","aBAL","BLaA","LABa"] if "B" in PTH else ["".join(q) for q in itertools.permutations("AaL")]
if "B" in PTH:assert len({tuple(z)for s in orders for z in zip(s,s[1:])})==12 and all(len({s[i]for s in orders})==4 for i in range(4))
rows=[]
for i in range(rounds):
 models=[("poll","GET"),("default","INCR")][::1 if i%2==0 else -1]
 for model,verb in models:
  sc={1}if model=="poll" else set(range(7));cc={2} if model=="poll" else {8}
  ordered=[(a,g) for jj,a in enumerate(orders[(i+(0 if model=="poll" else 2))%len(orders)]) for g in ((50,) if cfg.kind=="fixed" else ((50,10) if (i+jj+int(model=="default"))%2==0 else (10,50)))]
  for j,(a,group) in enumerate(ordered):
   h=loc/f"{i+1}-{model}-{a}-{group}";h.mkdir();e={k:v for k,v in os.environ.items()if not k.startswith(("SLAREDIS_","SA_TASK_"))}
   with socket.socket()as sock:sock.bind(("127.0.0.1",0));port=sock.getsockname()[1]
   e.update(SLAREDIS_HOST="127.0.0.1",SLAREDIS_PORT=str(port),SA_POLICY_ALLOW_ALL="1")
   e["DIAG_FAN"]=str(group)
   if model=="poll":e["SLAREDIS_LOOP_MODEL"]="poll"
   lp=None;start=time.time();fail=None;load=os.getloadavg()[0]
   with (h/"server.log").open("wb")as sl,(h/"client.err").open("wb")as ce:
    s=subprocess.Popen([PTH[a]],cwd=h,env=e,stdout=sl,stderr=sl,preexec_fn=lambda:os.sched_setaffinity(0,sc))
    try:
     for trial in range(120):
      if s.poll()is not None:raise RuntimeError("server exited before ready")
      try:controls(port,[(("PING",),b"PONG")]);break
      except OSError:time.sleep(.025)
     else:raise TimeoutError("ready")
     controls(port,[(("SET","benchcount","10000000"),b"OK"),(("SET","benchkeypad","abcde"),b"OK")])
     lp=subprocess.Popen([cl,str(port),verb,str(requests),str(rate)],cwd=h,env=e,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=ce,preexec_fn=lambda:os.sched_setaffinity(0,cc),bufsize=0)
     line(lp,"READY");sb=snap(s.pid);cb=snap(lp.pid);go(lp);line(lp,"STOP");se=snap(s.pid);cend=snap(lp.pid);go(lp)
     rest,_=lp.communicate(timeout=20);assert lp.returncode==0
     (h/"client.csv").write_bytes(rest)
     controls(port,[(("GET","benchcount"),str(10000000+(requests+6400 if verb=="INCR" else 0)).encode()),(("GET","benchkeypad"),b"abcde"),(("PING",),b"PONG")]);assert s.poll()is None
     (h/"proc.json").write_text(json.dumps(dict(sb=sb,se=se,cb=cb,ce=cend)))
     q={};tails={};wcnt=0
     for x in csv.reader(rest.decode().splitlines()):
      if x[0]=="Q":q[x[1]]=list(map(int,x[2:]))
      elif x[0]=="TAIL":tails[x[1]]=list(map(int,x[2:]))
      elif x[0]=="W":wcnt+=1
      elif x[0]=="COUNTS":n,w,elapsed=map(int,x[1:])
      else:raise ValueError(x)
     assert n==requests and w==6400 and set(q)==set(labels) and wcnt==n//(group*16)
     data=dict(cid=i+1,order=j+1,mode=model,group=group,cmd=verb,arm=a,sha=HS[a],utc=start,load=load,target=rate,n=n,warm=w,rps=n*1e9/elapsed,elapsed=elapsed)
     for p,vals in (("srv",diff(sb,se)),("cli",diff(cb,cend))):
      for k,v in vals.items():data[p+"_"+k]=v
     for l,vals in q.items():
      for pct,v in zip(("p50","p95","p99","p999"),vals):data[l+"_"+pct+"_ns"]=v
     for l,vs in tails.items():
      count=vs[0];data[l+"_tail_n"]=count
      assert vs[2]==vs[1]+sum(vs[3:6]) and vs[1]==vs[6]+vs[7],vs
      for nm,v in zip(labels,vs[1:]):data[l+"_tail_"+nm+"_avg_ns"]=v/count
     rows.append(data)
     with (loc/"arms.csv").open("w",newline="")as out:
      wr=csv.DictWriter(out,fieldnames=rows[0]);wr.writeheader();wr.writerows(rows)
     print(i+1,model,a,group,"PASS",round(data["full_p99_ns"]/1e6,3),round(data["due_to_full_p99_ns"]/1e6,3),"CPU",data["srv_clock_ns"],flush=True)
    finally:
     if lp is not None and lp.poll()is None:lp.kill();lp.wait()
     if s.poll()is None:s.terminate()
     try:s.wait(timeout=3)
     except subprocess.TimeoutExpired:s.kill();s.wait()
print("DONE",len(rows),sum(x["n"] for x in rows),flush=True)
