#!/usr/bin/env python3
"""Offline attribution of normal Redis pipeline CPU across original product stages.
Does not link, start or benchmark a network server. Local Linux x86-64 only.
"""
import argparse
import csv
import hashlib
import itertools
import json
import os
from pathlib import Path
import platform
import re
import resource
import subprocess
import tempfile

SOURCE=Path(__file__).resolve().parents[1]
ENTRY=("sla__store_new","sla__view_parse","sla__view_classify","sla__view_exec","sa_vec_new","sa_vec_free")
def require(b,msg):
    if not b:raise ValueError(msg)
def run(*args):
    return subprocess.check_output(list(map(str,args)),text=True,stderr=subprocess.STDOUT)
def symbols(src,defined):
    cmd=["nm","-P","-g","--defined-only" if defined else "--undefined-only",src]
    return {z[0]:z[1] for l in run(*cmd).splitlines() if len(z:=l.split())>=2}
def relocs(src):
    lines=run("objdump","-r","-j",".text",src).splitlines()
    return [m.groups() for x in lines if (m:=re.fullmatch(r"([0-9a-f]+)\s+(R_X86_64_\w+)\s+(\S+)\s*",x.strip()))]
def renamed(value,mapping):
    m=re.fullmatch(r"([^+-]+)([+-].*)?",value)
    if not m:return value
    return mapping.get(m[1],m[1])+(m[2] or "")
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def timed(exe,cpu,cmd,combo,batches,external=False):
    def limit():
        os.sched_setaffinity(0,{cpu});resource.setrlimit(resource.RLIMIT_CPU,(8,10))
    label="full" if external else combo
    q=subprocess.Popen([str(exe),cmd,label,str(batches)],preexec_fn=limit,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    _,st,usage=os.wait4(q.pid,0);q.returncode=os.waitstatus_to_exitcode(st);so,se=q.communicate();r=so.strip().split(",")
    require(q.returncode==0 and len(r)==4 and r[:3]==[cmd,label,str(batches*16)],f"normal fixture {cmd}/{combo} failed: rc={q.returncode}; {se[-160:]}")
    return float(r[3]),usage.ru_maxrss
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("asm-s","llvm-objects","native-archive","module-archive","out"):
        p.add_argument("--"+n,type=Path,required=True)
    p.add_argument("--pure-asm-caller",type=Path);p.add_argument("--pure-llvm-caller",type=Path)
    p.add_argument("--cpu",type=int,required=True);p.add_argument("--rounds",type=int,default=4);p.add_argument("--batches",type=int,default=24000)
    p.add_argument("--smoke-only",action="store_true");p.add_argument("--cc",default=os.getenv("CC","cc"));a=p.parse_args()
    require((platform.system(),platform.machine())==("Linux","x86_64") and a.cpu in os.sched_getaffinity(0),"requires available Linux x86-64 CPU")
    require(1<=a.rounds<=8 and 1<=a.batches<=30000,"invalid diagnostic size")
    require(bool(a.pure_asm_caller)==bool(a.pure_llvm_caller),"provide both independent pure callers or neither")
    extra={} if not a.pure_asm_caller else {"separate-ASM":a.pure_asm_caller.resolve(strict=True),"separate-LLVM":a.pure_llvm_caller.resolve(strict=True)}
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=False)
    objects=[a.llvm_objects/f"redis_cgu_{i}.o" for i in range(4)]
    require(set(a.llvm_objects.glob("redis_cgu_*.o"))==set(objects),"require all four pinned LLVM product objects")
    native=a.native_archive.resolve(strict=True);modules=a.module_archive.resolve(strict=True)
    src=SOURCE/"tests/hosted-scalar/redis_stage_cross.c";caller=out/"caller.o";run(a.cc,"-O2","-c",src,"-o",caller)
    raw=out/"asm-input.o";visible=out/"asm-visible.o";run(a.cc,"-c",a.asm_s,"-o",raw)
    run("objcopy",*("--globalize-symbol="+k for k in ENTRY),raw,visible)
    obj={"A":[visible],"L":objects};namespaced={};audit={}
    with tempfile.TemporaryDirectory(prefix="section-check-",dir=out) as t:
        temp=Path(t)
        def text_sha(o):
            dump=temp/"code";run("objcopy","--dump-section",".text="+str(dump),o,temp/"scratch");return sha(dump)
        require(text_sha(raw)==text_sha(visible) and relocs(raw)==relocs(visible),"exposure changed ASM instructions or relocations")
        for arm,files in obj.items():
            pre="sadiag_"+arm.lower()+"_";defs={}
            for original in files:
                for name,binding in symbols(original,True).items():
                    require(re.fullmatch(r"[A-Za-z_.$][\w.$]*",name) is not None,"unsupported symbol "+name)
                    if name in defs:require(binding in ("W","V") and defs[name] in ("W","V"),"ambiguous strong symbol "+name)
                    defs[name]=binding
            require(set(ENTRY)<=defs.keys() and "sa_mem_free" not in defs,"missing product ABI or unexpected heap owner")
            mapping={n:pre+n for n in sorted(defs)};spec=out/(arm+"-symbols.map")
            spec.write_text("".join(n+" "+v+"\n" for n,v in mapping.items()));namespaced[arm]=[];audit[arm]=[]
            for i,original in enumerate(files):
                renamed_obj=out/f"product-{arm}-{i}.o"
                run("objcopy","--redefine-syms",spec,original,renamed_obj)
                h=text_sha(original);require(h==text_sha(renamed_obj),"object instructions changed")
                rr=relocs(original);want=[(addr,kind,renamed(value,mapping)) for addr,kind,value in rr]
                require(want==relocs(renamed_obj),"non-symbol relocation change in "+original.name)
                actual=symbols(renamed_obj,True);require(set(actual)=={mapping[k] for k in symbols(original,True)},"definition set mismatch")
                unresolved=symbols(renamed_obj,False);other="sadiag_"+("l" if arm=="A" else "a")+"_"
                require(not any(k.startswith((other,"sla__")) for k in unresolved),"unexpected cross-backend app dependency")
                namespaced[arm].append(renamed_obj);audit[arm].append({"sha256_original_object":sha(original),"text_sha256":h,"verified_text_relocations":len(rr),"origin":original.name})
    common=["-Wl,--start-group",native,modules,"-Wl,--end-group","-lpthread","-lm","-ldl","-licuuc","-licudata"]
    exes={}
    for label,arms in (("asm-first","AL"),("llvm-first","LA")):
        exe=out/(label+"-offline");allobj=[v for arm in arms for v in namespaced[arm]]
        run(a.cc,"-no-pie","-Wl,--gc-sections,-z,noexecstack",caller,*allobj,*common,"-o",exe);exes[label]=exe
        sy=symbols(exe,True);require(all("sadiag_"+k+"_"+n in sy for k in "al" for n in ENTRY),"missing isolated entry family")
        require("sa_mem_free" in sy,"shared native free not resolved")
    (out/"audit.json").write_text(json.dumps({"asm_source_sha256":sha(a.asm_s),"native_sdk_sha256":sha(native),"module_archive_sha256":sha(modules),"namespace_checks":audit,"executables":{k:sha(v)for k,v in {**exes,**extra}.items()},"cpu":a.cpu},indent=2)+"\n")
    combos=["".join(x) for x in itertools.product("AL",repeat=3)]
    for exe in exes.values():
        for cmd in ("GET","INCR"):
            for code in combos:timed(exe,a.cpu,cmd,code,2)
    for name,exe in extra.items():
        for cmd in ("GET","INCR"):timed(exe,a.cpu,cmd,name,2,True)
    print("PASS all 32 nominal crossed-layout/command/implementation checks; original object text + text relocations verified",flush=True)
    if a.smoke_only:return
    seq=["AAA","LLL","ALA","LAL","ALL","LAA","AAL","LLA",*extra]
    with (out/"cross.csv").open("x",newline="") as fd:
        w=csv.writer(fd,lineterminator="\n");w.writerow("cycle order link_layout command parse_classify_exec verified_requests cpu_ns_per_request max_rss_kib".split())
        for cycle in range(a.rounds):
            layout_order=["asm-first","llvm-first"] if cycle%2==0 else ["llvm-first","asm-first"]
            for j,layout in enumerate(layout_order):
                for ci,cmd in enumerate(("GET","INCR") if (cycle+j)%2==0 else ("INCR","GET")):
                    k=(cycle*3+j*2+ci)%len(seq);o=seq[k:]+seq[:k]
                    if (cycle+j+ci)%2:o=list(reversed(o))
                    for order,tag in enumerate(o,1):
                        ext=tag in extra
                        ns,rss=timed(extra[tag] if ext else exes[layout],a.cpu,cmd,tag,a.batches,ext)
                        w.writerow([cycle+1,order,layout,cmd,tag,a.batches*16,ns,rss]);fd.flush()
    print("PASS each normal full batch response and per-command stage checks; diagnostic CPU only, not a server benchmark",flush=True)
if __name__=="__main__":main()
