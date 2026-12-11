"""Narrow confirmation only: bind the two real common lookup edges, not numeric parsing."""
from pathlib import Path as P
import argparse,csv,hashlib,itertools,json,os,re,resource,struct,subprocess,time
p=argparse.ArgumentParser(description=__doc__)
for k in ("layout","out","native","modules"):p.add_argument("--"+k,type=P,required=True)
cfg=p.parse_args();layout=cfg.layout.resolve();out=cfg.out.resolve();out.mkdir(parents=True,exist_ok=False);a=json.loads((layout/"activation.json").read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(cfg.native)==a["sdk"] and sha(cfg.modules)==a["modules"] and 1 in os.sched_getaffinity(0)
base=layout/"base";allF=layout/"ALA";common=out/"A-common";assert sha(base)==a["elf_by_corner"]["AAA"] and sha(allF)==a["elf_by_corner"]["ALA"]
def sh(*cmd):return subprocess.check_output([str(x) for x in cmd],text=True)
def sec(p):
 b=p.read_bytes();o=struct.unpack_from("<Q",b,40)[0];z,n,si=struct.unpack_from("<HHH",b,58);h=[struct.unpack_from("<IIQQQQIIQQ",b,o+i*z)for i in range(n)];y=h[si];names=b[y[4]:y[4]+y[5]];return {names[x[0]:].split(b"\0",1)[0].decode():(x[3],b[x[4]:x[4]+x[5]])for x in h if x[5]and x[1]!=8}
f=["sla__view_hash","sla__store_find_slot_view__sret"];aliases=["-Wl,--defsym,sadiag_a_"+n+"=sadiag_l_"+n for n in f]
sh("cc","-no-pie","-Wl,--gc-sections,-z,noexecstack",layout/"caller.o",layout/"A0.o",*[layout/f"L{i}.o"for i in range(4)],*aliases,"-Wl,--start-group",cfg.native,cfg.modules,"-Wl,--end-group","-lpthread","-lm","-ldl","-licuuc","-licudata","-o",common)
b,x,z=sec(base),sec(allF),sec(common);at,raw=b[".text"];new=bytearray(raw);sy={k[0]:int(k[2],16)for line in sh("nm","-P",base).splitlines()if len(k:=line.split())>=3 and k[0].startswith(("sadiag_","SLA_FNPTR_VT_")) and re.fullmatch("[0-9a-fA-F]+",k[2])}
oldpc={sy["sadiag_a_"+n]:n for n in f};changed={n:[]for n in f}
for line in sh("objdump","-dw","-j",".text",base).splitlines():
 m=re.match(r"^\s*([0-9a-f]+):\s+((?:[0-9a-f]{2}\s+)+)",line)
 if not m:continue
 op=bytes.fromhex(m[2]);pc=int(m[1],16)
 if len(op)!=5 or op[0]not in(232,233):continue
 target=pc+5+int.from_bytes(op[1:],"little",signed=True)
 if target not in oldpc:continue
 off=pc-at+1;name=oldpc[target];window=x[".text"][1][off:off+4]
 if window==op[1:]:continue
 assert pc+5+int.from_bytes(window,"little",signed=True)==sy["sadiag_l_"+name]
 new[off:off+4]=window;changed[name].append(pc)
assert all(changed.values()) and z[".text"]==(at,new)
ro,base_ro=b[".rodata"];ro_new=bytearray(base_ro);vt=[]
for name in f:
 label="SLA_FNPTR_VT_"+name.removeprefix("sla__")
 if label in sy:
  off=sy[label]-ro
  if x[".rodata"][1][off:off+8]!=base_ro[off:off+8]:
   assert int.from_bytes(base_ro[off:off+8],"little")==sy["sadiag_a_"+name] and int.from_bytes(x[".rodata"][1][off:off+8],"little")==sy["sadiag_l_"+name]
   ro_new[off:off+8]=x[".rodata"][1][off:off+8];vt.append(label)
assert z[".rodata"]==(ro,ro_new) and all(b[k]==z[k] for k in (".data",".data.rel.ro",".got",".eh_frame"))
by={"old":base,"old-again":base,"shared":common,"all-read":allF};hashes={k:sha(v)for k,v in by.items()}
json.dump(dict(calls={k:len(v)for k,v in changed.items()},readonly_vt=vt,sole_changed_functions=f,elf_sha256=hashes),open(out/"activation.json","w"),indent=2)
def arm(tag,shape,n):
 def pin():os.sched_setaffinity(0,{1});resource.setrlimit(resource.RLIMIT_CPU,(4,5))
 utc=time.time();pr=subprocess.run([by[tag],"A","INCR",shape,str(n)],capture_output=True,text=True,check=True,timeout=7,preexec_fn=pin)
 fs=pr.stdout.strip().split(",");assert fs[:4]==["A","INCR",shape,str(n)];nk=int(fs[5]);widths={k:int(v)for item in fs[6:]for k,v in [item.split(":")]};assert sum(widths.values())==n and nk==(128 if shape=="mixed128"else 1)
 return int(fs[4]),nk,json.dumps(widths,sort_keys=True,separators=(",",":")),utc
for tag in by:
 for shape in ["matched","mixed128"]:arm(tag,shape,1024)
orders=[["old","old-again","all-read","shared"],["old-again","shared","old","all-read"],["shared","all-read","old-again","old"],["all-read","old","shared","old-again"]];assert all(len({x[p]for x in orders})==4 for p in range(4))
with (out/"confirm.csv").open("w",newline="")as fd:
 wr=csv.writer(fd,lineterminator="\n");wr.writerow(["block","repeat","order","tag","command","shape","verified_timed_replies","keys_read_back","thread_cpu_ns","ns_per_reply","integer_width_counts","utc","diagnostic_elf_sha256"])
 for block in range(4):
  for rep in range(2):
   for jj,shape in enumerate(["matched","mixed128"][::1 if (block+rep)%2==0 else -1]):
    for ix,tag in enumerate(orders[(block+rep*2+(1 if shape=="mixed128" else 0))%4],1):
     n=65536;ns,nk,ws,t=arm(tag,shape,n);wr.writerow([block+1,rep+1,ix,tag,"INCR",shape,n,nk,ns,ns/n,ws,t,hashes[tag]])
   fd.flush()
print("PASS 64 focused INCR arms 4194304 exact replies. Numeric parsing remains on old ASM in the shared-only arm.")
