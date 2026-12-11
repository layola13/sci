from pathlib import Path as P
import argparse,csv,hashlib,itertools,os,random,struct,subprocess
p=argparse.ArgumentParser();p.add_argument("--work",type=P,required=True);p.add_argument("--raw",type=P,required=True);p.add_argument("--llvm",type=P,required=True);p.add_argument("--sdk",type=P,required=True);p.add_argument("--modules",type=P,required=True);p.add_argument("--candidate",type=P);a=p.parse_args();d=a.work.resolve();d.mkdir(parents=True,exist_ok=False)
def sh(*x):return subprocess.check_output([str(s)for s in x],text=True,stderr=subprocess.STDOUT)
def sha(x):return hashlib.sha256(x.read_bytes()).hexdigest()
def text(p):
 b=p.read_bytes();o=struct.unpack_from("<Q",b,40)[0];sz,n,si=struct.unpack_from("<HHH",b,58);h=[struct.unpack_from("<IIQQQQIIQQ",b,o+i*sz)for i in range(n)];z=h[si];names=b[z[4]:z[4]+z[5]];return [b[x[4]:x[4]+x[5]]for x in h if x[2]&4 and x[5]]
caller=d/"caller.o";sh("cc","-O2","-std=c11","-Wall","-Wextra","-Werror","-c",P(__file__).with_name("normal_keys.c"),"-o",caller)
old=a.raw.resolve();assert sha(old)=="784b3605867ddd744384df702ef8e358822302a0677141cd60185a7d4b3ca573"
ins={}
for tag,source in [('A',old)]+([('B',a.candidate.resolve())]if a.candidate else []):
 base=d/(tag+"-base.o");globalized=d/(tag+"-visible.o");sh("cc","-c",source,"-o",base);sh("objcopy","--globalize-symbol=sla__view_eq_vec","--redefine-sym=main=product_main_unused",base,globalized);assert text(base)==text(globalized);ins[tag]=[globalized]
objs=[a.llvm.resolve()/f"llvm_cgu_{i}.o"for i in range(4)];assert [sha(x)for x in objs]==["53c5bd407cbe27f44a348ae3de942558f014a0ca539b988a0f0bb465264ff452","8347480ea3b199522dc85b32a0cc989e7fa378b90da09fe0a5db73c98a5cbf25","bbfcbdae984c82030989babc1fa1c8a4bee48173744bc2015141d68e86b55435","e9f203a2338a4cc2a793d4080ec04cb75295094f65ae0318a8b046825c1642bf"]
ins["L"]=[]
for i,o in enumerate(objs):
 z=d/f"L{i}.o";sh("objcopy","--redefine-sym=main=product_main_unused",o,z);assert text(o)==text(z);ins["L"].append(z)
assert sha(a.sdk)=="bc63f4fbed321da17b5452944cfa46500a384fb5bed8642f0adc735fe3f02b64"and sha(a.modules)=="b3a4b17b97afd8e9e58bae164b0c2e7f1dec3c6831ec4cbbaf50c8b10a542363"
for tag,objects in ins.items():sh("cc","-no-pie","-Wl,--gc-sections,-z,noexecstack",caller,*objects,"-Wl,--start-group",a.sdk,a.modules,"-Wl,--end-group","-lm","-lpthread","-ldl","-licuuc","-licudata","-o",d/tag)
tags=list(ins);keys=[0,1,4,8,10,11,16,24,32,64,128];shapes=['equal','first','middle','last','different_length','alias']
for tag,n,shape in itertools.product(tags,keys,range(6)):
 sh("taskset","-c","1",d/tag,n,shape,32)
print("PASS ordinary complete comparison results for every length, mismatch placement and valid overlapping views",flush=True)
with (d/"rows.csv").open("w",newline="")as fd:
 wr=csv.writer(fd,lineterminator="\n");wr.writerow(["round","position","arm","length","shape","calls","true","ns_per_call","elf_sha256"])
 hashes={tag:sha(d/tag)for tag in tags}
 for i in range(4):
  conditions=list(itertools.product(keys,range(6)));random.Random(702+i).shuffle(conditions)
  for j,(n,shape)in enumerate(conditions):
   order=(tags[(i+j)%len(tags):]+tags[:(i+j)%len(tags)])[::1 if i%2==0 or len(tags)==2 else -1]
   for pos,tag in enumerate(order,1):
    rr=sh("taskset","-c","1",d/tag,n,shape,65536).strip().split(",");assert rr[:3]==[str(n),str(shape),"65536"];wr.writerow([i+1,pos,tag,n,shapes[shape],65536,int(rr[3]),float(rr[4]),hashes[tag]])
  fd.flush()
print("PASS direct function timing only",flush=True)
