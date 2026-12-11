"""Ordinary No-I/O path control: independently public *baseline* ASM + matching LLVM objects only."""
from pathlib import Path as P
import csv,hashlib,itertools,json,os,platform,statistics,struct,subprocess,sys,time
import argparse
p=argparse.ArgumentParser(description=__doc__)
for k in ("asm-s","llvm-dir","llvm-elf","sa","native","modules","out"):p.add_argument("--"+k,type=P,required=True)
p.add_argument("--prefix",choices=("llvm","redis"),default="llvm",help="filename prefix for original four CGU objects")
cfg=p.parse_args();root=P(__file__).resolve().parents[3];src=root/"tests/hosted-scalar/redis_memory_path.c"
d=cfg.out.resolve();d.mkdir(parents=True,exist_ok=False);old=cfg.asm_s.resolve(strict=True);ll=cfg.llvm_dir.resolve(strict=True)
sdk=cfg.native.resolve(strict=True);mods=cfg.modules.resolve(strict=True);sdk_hash="bc63f4fbed321da17b5452944cfa46500a384fb5bed8642f0adc735fe3f02b64";mods_hash="b3a4b17b97afd8e9e58bae164b0c2e7f1dec3c6831ec4cbbaf50c8b10a542363"
assert set([1])<=os.sched_getaffinity(0),"fixed original diagnostic CPU unavailable"
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
assert sha(sdk)==sdk_hash and sha(mods)==mods_hash
assert sha(old)=="784b3605867ddd744384df702ef8e358822302a0677141cd60185a7d4b3ca573" and sha(cfg.sa)=="af95487ab246aad2638818f9a23b321b40460d3f69c494361a959f77bde5438f"
assert sha(cfg.llvm_elf)=="55e0804bc46103124e72b8ff56c193cbe9b04da976598f6e7f61acb7c2cad79f"
cgus=[ll/f"{cfg.prefix}_cgu_{i}.o" for i in range(4)];assert [sha(f) for f in cgus]==["53c5bd407cbe27f44a348ae3de942558f014a0ca539b988a0f0bb465264ff452","8347480ea3b199522dc85b32a0cc989e7fa378b90da09fe0a5db73c98a5cbf25","bbfcbdae984c82030989babc1fa1c8a4bee48173744bc2015141d68e86b55435","e9f203a2338a4cc2a793d4080ec04cb75295094f65ae0318a8b046825c1642bf"]
def sections(path):
 t=path.read_bytes();assert t[:6]==b"\x7fELF\x02\x01";off=struct.unpack_from("<Q",t,40)[0];sz,n,si=struct.unpack_from("<HHH",t,58)
 hs=[struct.unpack_from("<IIQQQQIIQQ",t,off+i*sz)for i in range(n)];sh=hs[si];names=t[sh[4]:sh[4]+sh[5]]
 return [(names[x[0]:].split(b"\0",1)[0].decode(),x[5],hashlib.sha256(t[x[4]:x[4]+x[5]]).hexdigest())for x in hs if x[2]&4 and x[5]]
def launch(*c,**kw):return subprocess.run([str(i) for i in c],check=True,**kw)
c=src.read_text();repls={r'$8\r\nbenchkey\r\n':r'$11\r\nbenchkeypad\r\n',r'$3\r\nabc\r\n':r'$5\r\nabcde\r\n',r'$1\r\n0\r\n':r'$8\r\n10000000\r\n',r'r*B+j+1);':r'10000000u+r*B+j+1);',r'abcde\r\n",9);e->n+=9;':r'abcde\r\n",11);e->n+=11;'}
for a,b in repls.items():assert a in c,a;c=c.replace(a,b)
fixture=d/"ordinary.c";fixture.write_text(c);caller=d/"caller.o";raw=d/"baseline.o";obj=d/"baseline-public-symbols.o"
launch("cc","-O2","-c",fixture,"-o",caller);launch("cc","-c",old,"-o",raw)
ns=["sla__store_new","sla__view_parse","sla__view_classify","sla__view_exec","sa_vec_new","sa_vec_free"];opts=["--globalize-symbol="+s for s in ns];rename="--redefine-sym=main=main_unused_product_entry"
launch("objcopy",rename,*opts,raw,obj);assert sections(raw)==sections(obj) and sections(obj)
objects=[]
for i,l in enumerate(cgus):
 target=d/f"llvm_{i}.o";launch("objcopy",rename,l,target);assert sections(l)==sections(target) and sections(target);objects.append(target)
for b,ls in [("A",[obj]),("L",objects)]:
 cmd=["cc","-no-pie","-Wl,--gc-sections,-z,noexecstack",caller,*ls,"-Wl,--start-group",sdk,mods,"-Wl,--end-group","-lpthread","-lm","-ldl","-licuuc","-licudata","-o",d/b];launch(*cmd)
PTH={a:d/("A"if a=="a"else a) for a in "AaL"}
manifest=dict(original_public_asm=sha(old),frozen_sa=sha(cfg.sa),llvm_product=sha(cfg.llvm_elf),llvm_objects=[sha(q) for q in cgus],sdk=sha(sdk),modules=sha(mods),public_original_fixture=sha(src),wire_matched_fixture=sha(fixture),diagnostic_elves={a:sha(p)for a,p in PTH.items()},exec_sections_verified=[len(sections(q))for q in [raw,*cgus]],cpu=1)
(d/"inputs.json").write_text(json.dumps(manifest,indent=2))
ws=list(itertools.product(["GET","INCR"],["full","parse","exec"]))
def run(a,verb,stage,n):
 p=subprocess.run([PTH[a],verb,stage,str(n)],preexec_fn=lambda:os.sched_setaffinity(0,{1}),capture_output=True,text=True,timeout=7)
 if p.returncode:raise RuntimeError((a,verb,stage,p.returncode,p.stdout,p.stderr[-200:]))
 v,s,c,t=p.stdout.strip().split(",");assert (v,s,int(c))==(verb,stage,16*n);return float(t)
for verb,stage in ws:
 for a in "AL":run(a,verb,stage,2)
print("PASS twelve nominal command/stage/backend witnesses including wire-matched payloads",flush=True)
orders=list(itertools.permutations("AaL"));rows=[]
with (d/"rows.csv").open("w",newline="") as fp:
 wr=csv.writer(fp);wr.writerow(["round","order","arm","command","stage","wire_replies_or_valid_parses","thread_cpu_ns_per_request","sha256","utc"])
 for k in range(6):
  for jj in range(6):
   verb,stage=ws[(k+jj)%6]
   for pos,a in enumerate(orders[(k+((ws.index((verb,stage))*2)%6))%6]):
    t0=time.time();x=run(a,verb,stage,20000);wr.writerow([k+1,pos+1,a,verb,stage,320000,x,manifest["diagnostic_elves"][a],t0]);rows.append(x)
   fp.flush()
print("PASS",len(rows),"arms; parse-only and complete response payloads distinguished; no service/tail claim",flush=True)
