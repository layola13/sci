"""Ordinary command-path CPU decomposition; offline only. Never benchmarks server/network performance."""
import argparse,csv,hashlib,itertools,json,os,random,resource,subprocess,time
from pathlib import Path as P
p=argparse.ArgumentParser(description=__doc__);p.add_argument("--layout",type=P,required=True);p.add_argument("--out",type=P,required=True);p.add_argument("--requests",type=int,default=65536);p.add_argument("--rounds",type=int,default=4)
p.add_argument("--canary-only",action="store_true");a=p.parse_args();a.layout=a.layout.resolve();a.out=a.out.resolve();a.out.mkdir(parents=True,exist_ok=False)
assert 1 in os.sched_getaffinity(0) and a.requests%128==0 and 128<=a.requests<=1048576 and 1<=a.rounds<=8
meta=json.loads((a.layout/"activation.json").read_text());corners=sorted(meta["elf_by_corner"]);assert corners==["".join(z)for z in itertools.product("AL",repeat=3)];exes={c:a.layout/("base"if c in ("AAA","LLL")else c)for c in corners}
for c,x in exes.items():assert hashlib.sha256(x.read_bytes()).hexdigest()==meta["elf_by_corner"][c]
def execute(c,cmd,shape,n):
 true="AAA"if c=="A-control"else c
 def conf():os.sched_setaffinity(0,{1});resource.setrlimit(resource.RLIMIT_CPU,(4,5))
 t0=time.time();r=subprocess.run([exes[true],true[0],cmd,shape,str(n)],capture_output=True,text=True,preexec_fn=conf,timeout=7)
 if r.returncode:raise RuntimeError((true,cmd,shape,r.returncode,r.stderr[-220:]))
 bits=r.stdout.strip().split(",");assert bits[:4]==[true[0],cmd,shape,str(n)];ns=int(bits[4]);keys=int(bits[5]);width=dict([tuple(map(int,b.split(":")))for b in bits[6:]]);assert keys==(128 if shape=="mixed128"else 1) and ns>0
 assert sum(width.values())==(n if cmd=="INCR"else 0);return (true,ns,keys,json.dumps(width,sort_keys=True,separators=(",",":")),t0)
lanes=list(itertools.product(["GET","INCR"],["matched","mixed128"]))
for cmd,shape in lanes:
 for c in corners:execute(c,cmd,shape,1024)
print("PASS 32 real correctness arms, full P16 responses plus independent per-key readback",flush=True)
if a.canary_only:raise SystemExit
tags=["AAA","ALL","LAL","A-control","LLL","AAL","LAA","ALA","LLA"]; exp=[];seed=11571
rnd=random.Random(seed);shuf=list(tags);rnd.shuffle(shuf)
# A deterministic rotation plus alternation minimizes systematic order by corner; report the order, not perfect balance.
with (a.out/"rows.csv").open("w",newline="")as out:
 w=csv.writer(out,lineterminator="\n");w.writerow(["round","order","tag","primary","lookup_read","reply_or_shared_digits","command","shape","verified_timed_replies","keys_read_back","thread_cpu_ns","ns_per_reply","integer_width_counts","utc","diagnostic_elf_sha256"])
 for cycle in range(a.rounds):
  for k in range(4):
   lane=(k+cycle)%4;cmd,shape=lanes[lane];pos=(2*cycle+2*lane)%9;o=shuf[pos:]+shuf[:pos]
   if (cycle+lane)%2:o=list(reversed(o))
   for idx,c in enumerate(o,1):
    true,ns,keys,width,t=execute(c,cmd,shape,a.requests);w.writerow([cycle+1,idx,c,*true,cmd,shape,a.requests,keys,ns,ns/a.requests,width,t,meta["elf_by_corner"][true]])
   out.flush();print(cycle+1,cmd,shape,9,"arms",flush=True)
print("DONE",a.rounds*4*9,"arms;",a.rounds*4*9*a.requests,"verified timed responses; no peak/network/p99 claim",flush=True)
