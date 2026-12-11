"""Bind original lookup and reply bodies in a normal, offline Redis measurement. No server is run."""
import argparse,collections,csv,hashlib,itertools,json,os,platform,re,struct,subprocess,sys,time
from pathlib import Path as P
p=argparse.ArgumentParser(description=__doc__)
for n in ("asm-s","sa","llvm-dir","native","modules","out","support","fixture"):p.add_argument("--"+n,type=P,required=True)
a=p.parse_args();a.out=a.out.resolve();a.out.mkdir(parents=True,exist_ok=False);d=a.out
sys.path.insert(0,str(a.support.resolve()));from profile_redis_stage_cross import symbols
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def run(*c):return subprocess.check_output([str(x) for x in c],stderr=subprocess.STDOUT,text=True)
def build(*c):
 try:return run(*c)
 except subprocess.CalledProcessError as x:print(x.output[-2100:],flush=True);raise
def require(z,s):
 if not z:raise ValueError(s)
def read_sections(path):
 t=path.read_bytes();assert t[:6]==b"\x7fELF\x02\x01";off=struct.unpack_from("<Q",t,40)[0];sz,n,si=struct.unpack_from("<HHH",t,58);hs=[struct.unpack_from("<IIQQQQIIQQ",t,off+i*sz) for i in range(n)];y=hs[si];names=t[y[4]:y[4]+y[5]];return {names[x[0]:].split(b"\0")[0].decode():(x[3],t[x[4]:x[4]+x[5]])for x in hs if x[1]!=8 and x[5]}
def code_hash(p):return hashlib.sha256(read_sections(p)['.text'][1]).hexdigest()
F=["sla__view_hash","sla__store_find_slot_view__sret","sla__parse_i64_full__sret"];R=["sla__resp_bulk","sla__append_i64"]
E=["sla__store_new","sla__view_parse","sla__view_classify","sla__view_exec","sa_vec_new","sa_vec_free","sla__vcmd_get","sla__vcmd_set","sla__vcmd_incr_by"]
entry=E+F+R;expected_s="784b3605867ddd744384df702ef8e358822302a0677141cd60185a7d4b3ca573"
require(sha(a.asm_s)==expected_s and sha(a.sa)=="af95487ab246aad2638818f9a23b321b40460d3f69c494361a959f77bde5438f","pinned public G3 inputs")
llvm=[a.llvm_dir.resolve()/f"llvm_cgu_{i}.o"for i in range(4)];require([sha(f)for f in llvm]==["53c5bd407cbe27f44a348ae3de942558f014a0ca539b988a0f0bb465264ff452","8347480ea3b199522dc85b32a0cc989e7fa378b90da09fe0a5db73c98a5cbf25","bbfcbdae984c82030989babc1fa1c8a4bee48173744bc2015141d68e86b55435","e9f203a2338a4cc2a793d4080ec04cb75295094f65ae0318a8b046825c1642bf"],"four pinned LLVM objects")
require(sha(a.native)=="bc63f4fbed321da17b5452944cfa46500a384fb5bed8642f0adc735fe3f02b64" and sha(a.modules)=="b3a4b17b97afd8e9e58bae164b0c2e7f1dec3c6831ec4cbbaf50c8b10a542363","exact common SDK")
fixture=d/"caller.o";build("cc","-O2","-std=c11","-Wall","-Wextra","-Werror","-c",a.fixture,"-o",fixture)
# Only symbol declarations are added; neutral final linked code+data are checked below.
text=a.asm_s.read_text();globals_s=d/"named-input.s";globals_s.write_text("".join("    .globl "+n+"\n" for n in F+R)+text)
aso={};sources=[("A",globals_s),("P",a.asm_s)]
for tag,source in sources:
 raw=d/(tag+"-raw.o");visible=d/(tag+"-visible.o");build("cc","-c",source,"-o",raw);build("objcopy",*["--globalize-symbol="+n for n in entry],raw,visible);require(code_hash(raw)==code_hash(visible),"visibility altered producer code");aso[tag]=visible
def namespace(seq,label,space):
 defs={}
 for f in seq:
  for n,t in symbols(f,True).items():
   require(n not in defs or t in ("W","V"),"ambiguous global "+n);defs[n]=t
 require(set(entry)<=defs.keys(),"public function definitions missing")
 spec=d/(label+".map");spec.write_text("".join(n+" sadiag_"+space+"_"+n+"\n" for n in sorted(defs)))
 ans=[]
 for j,f in enumerate(seq):
  o=d/f"{label}{j}.o";build("objcopy","--redefine-syms",spec,f,o);require(code_hash(o)==code_hash(f),"namespace changed executable bytes");ans.append(o)
 return ans
osets={k:namespace([aso[k]],k,"a")for k in ("P","A")};osets["L"]=namespace(llvm,"L","l")
def pairnm(e,n):return "sadiag_"+e.lower()+"_"+n
def link(target,base,src,to_swap):
 alt="L"if src=="A"else"A";alias=["-Wl,--defsym,"+pairnm(src,k)+"="+pairnm(alt,k)for k in to_swap]
 build("cc","-no-pie","-Wl,--gc-sections,-z,noexecstack",fixture,*osets[base],*osets["L"],*alias,"-Wl,--start-group",a.native,a.modules,"-Wl,--end-group","-lpthread","-lm","-ldl","-licuuc","-licudata","-o",target)
base=d/"base";pristine=d/"pristine";link(pristine,"P","A",[]);link(base,"A","A",[])
S=read_sections(base);T=read_sections(pristine)
for name in (".text",".rodata",".data"):
 require(S[name]==T[name],f"neutral declaration differs in {name}: {len(S[name][1])} vs {len(T[name][1])}")
print("PASS neutral final linked .text/.rodata/.data byte-for-byte identical to original unaltered public declarations",flush=True)
rawsym=run("nm","-SP",base).splitlines();nm={}
for l in rawsym:
 z=l.split()
 if len(z)>=3 and z[1] in ("t","T","W"):nm[z[0]]=(int(z[2],16),int(z[3],16) if len(z)>3 else 0)
vt={int(z[2],16):z[0] for line in rawsym if len(z:=line.split())>=3 and z[1]in ("r","R") and z[0].startswith("SLA_FNPTR_VT_")}
base_start,base_bytes=S[".text"];counted=[]
for l in run("objdump","-dw","-j",".text",base).splitlines():
 m=re.match(r"^\s*([0-9a-f]+):\s+((?:[0-9a-f]{2}\s+)+)(.*)$",l)
 if m:
  b=bytes.fromhex(m[2]);at=int(m[1],16)
  if len(b)==5 and b[0] in (232,233):counted.append((at,at+5+int.from_bytes(b[1:],"little",signed=True)))
require(len(counted)>100,"missing normal direct calls")
expected_edges={"sla__vcmd_get":[*F[:2],R[0]],"sla__vcmd_incr_by":[*F,R[1]]}
E_ranges={}
for e in "AL":
 for fn in expected_edges:
  st,sz=nm[pairnm(e,fn)];end=st+sz if sz else nm[pairnm(e,"sla__vcmd_set" if fn=="sla__vcmd_get" else "sla__view_exec")][0]
  require(st<end,"unrecognized command symbol extent");E_ranges[e,fn]=(st,end)
  actual=[nm[pairnm(e,k)][0]for k in expected_edges[fn]];require(all(any(st<=x<end and y==wanted for x,y in counted)for wanted in actual),"missing real command call "+e+fn)
summary={};hashes={}
for e in "AL":
 for f,r in itertools.product("AL",repeat=2):
  tag=e+f+r;swap=(F if f!=e else [])+(R if r!=e else []);target=base if not swap else d/tag
  if swap:link(target,"A",e,swap)
  Z=read_sections(target);require(Z[".text"][0]==base_start and len(Z[".text"][1])==len(base_bytes) and all(Z[q]==S[q]for q in (".data",".data.rel.ro",".got",".eh_frame")) and Z[".rodata"][0]==S[".rodata"][0] and len(Z[".rodata"][1])==len(S[".rodata"][1]),"layout or ordinary data differs "+tag);new=Z[".text"][1]
  # These read-only named slots are the product's own pre-linked function directory.
  # Normalize only an enumerated address slot pointing old->exact same function of the other backend.
  robase,oldro=S[".rodata"];nr=bytearray(Z[".rodata"][1]);vslots=[];other="L"if e=="A"else"A"
  for pc,label in vt.items():
   off=pc-robase
   if off<0 or off+8>len(nr) or nr[off:off+8]==oldro[off:off+8]:continue
   srcpc=int.from_bytes(oldro[off:off+8],"little");dstpc=int.from_bytes(nr[off:off+8],"little");want=[k for k in swap if nm[pairnm(e,k)][0]==srcpc and nm[pairnm(other,k)][0]==dstpc and label=="SLA_FNPTR_VT_"+k.removeprefix("sla__")]
   require(len(want)==1,"unexpected named read-only slot "+label);nr[off:off+8]=oldro[off:off+8];vslots.append(label)
  require(nr==oldro,"other read-only data changed "+tag)
  restored=bytearray(new);redirect={}
  for pc,dst in counted:
   p0=pc-base_start;candidate=[k for k in swap if nm[pairnm(e,k)][0]==dst]
   if not candidate or new[p0:p0+5]==base_bytes[p0:p0+5]:continue
   require(len(candidate)==1 and new[p0]==base_bytes[p0],"unexpected call shape")
   dest=pc+5+int.from_bytes(new[p0+1:p0+5],"little",signed=True);other="L"if e=="A"else"A";name=candidate[0]
   require(dest==nm[pairnm(other,name)][0],"destination mismatch "+name);restored[p0+1:p0+5]=base_bytes[p0+1:p0+5];redirect[pc]=name
  require(restored==base_bytes,"a non-declared instruction/addressing byte changed in "+tag)
  true_edges={}
  for fn,expect in expected_edges.items():
   st,end=E_ranges[e,fn]
   observed={name for pc,name in redirect.items()if st<=pc<end};want=set(expect)&set(swap);require(observed==want,"activation mismatch "+tag+"/"+fn+": "+str([observed,want]));true_edges[fn]=sorted(observed)
  summary[tag]=dict(all_bound_call_or_jump_sites=len(redirect),named_matching_function_slots=vslots,actual_changed_command_edges=true_edges);hashes[tag]=sha(target)
  print(tag,len(redirect),true_edges,flush=True)
json.dump(dict(public_asm=expected_s,sa=sha(a.sa),llvm=[sha(z) for z in llvm],sdk=sha(a.native),modules=sha(a.modules),caller_source=sha(a.fixture),neutral_final_equal_sections=[".text",".rodata",".data"],base_text_sha256=code_hash(base),elf_by_corner=hashes,actual_activation=summary),open(d/"activation.json","w"),indent=2)
