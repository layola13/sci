#!/usr/bin/env python3
"""Run two validated diagnostic callers linked with the actual SA Redis releases.

Not a socket or application benchmark. This requires the canonical Linux x86-64
product .s, the four corresponding LLVM .o files and the original SDK/archive.
All generated diagnostics go below a new, explicitly supplied directory.
"""
import argparse
import csv
import hashlib
import os
from pathlib import Path
import platform
import resource
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
NAMES = ("sla__siphash13_span", "sla__parse_i64_range__sret", "sla__find_line__sret",
         "sla__view_eq_vec", "sla__view_parse")


def run(*args, cpu=None, capture=False):
    return subprocess.run(list(map(str, args)), check=True, text=True, capture_output=capture,
                          preexec_fn=(None if cpu is None else lambda: os.sched_setaffinity(0, {cpu})))


def text_hash(objcopy, src, out):
    # Supply a distinct output file, so objcopy never rewrites the input object.
    scratch = out.with_suffix(".copy.o")
    run(objcopy, "--dump-section", ".text=" + str(out), src, scratch)
    return hashlib.sha256(out.read_bytes()).hexdigest()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("--asm-s","--llvm-objects","--native-archive","--module-archive","--out"):
        p.add_argument(arg,type=Path,required=True)
    p.add_argument("--cpu",type=int,required=True);p.add_argument("--smoke-only",action="store_true")
    p.add_argument("--memory-path",action="store_true",help="use actual view parser, store dispatch and RESP output in ordinary P16 batches")
    p.add_argument("--cc",default=os.getenv("CC","cc"));p.add_argument("--objcopy",default="objcopy")
    a=p.parse_args()
    if (platform.system(),platform.machine())!=("Linux","x86_64") or a.cpu not in os.sched_getaffinity(0):
        raise SystemExit("requires Linux x86-64 and an available CPU index; not a pass elsewhere")
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=False)
    cgus=[a.llvm_objects/f"redis_cgu_{i}.o" for i in range(4)]
    if len(list(a.llvm_objects.glob("redis_cgu_*.o")))!=4 or not all(s.is_file() for s in cgus):
        raise SystemExit("expected the four pinned LLVM objects")
    caller=out/"caller.o";raw=out/"asm-input.o";published=out/"asm-functions.o"
    fixture="redis_memory_path.c" if a.memory_path else "function_costs.c"
    names=("sla__store_new","sla__view_parse","sla__view_classify","sla__view_exec","sa_vec_new","sa_vec_free") if a.memory_path else NAMES
    run(a.cc,"-O2","-c",ROOT/"tests/hosted-scalar"/fixture,"-o",caller)
    run(a.cc,"-c",a.asm_s,"-o",raw)
    rename="main=product_default_main"
    run(a.objcopy,"--redefine-sym",rename,*("--globalize-symbol="+n for n in names),raw,published)
    def equal_code(before,after,tag):
        if text_hash(a.objcopy,before,out/(tag+".before.text"))!=text_hash(a.objcopy,after,out/(tag+".after.text")):
            raise RuntimeError("symbol exposure changed the source .text: "+tag)
    equal_code(raw,published,"asm")
    copied=[]
    for i,o in enumerate(cgus):
        b=out/o.name;run(a.objcopy,"--redefine-sym",rename,o,b);equal_code(o,b,"llvm"+str(i));copied.append(b)
    common=("-Wl,--start-group",a.native_archive,a.module_archive,"-Wl,--end-group","-lpthread","-lm","-ldl","-licuuc","-licudata")
    for backend,objs in (("asm",[published]),("llvm",copied)):
        exe=out/(backend+"-functions");run(a.cc,"-no-pie","-Wl,--gc-sections,-z,noexecstack",caller,*objs,*common,"-o",exe)
        if a.memory_path:
            for cmd in ("GET","INCR"):
                for stage in ("full","exec","parse"):run(exe,cmd,stage,2,cpu=a.cpu)
        else:
            for which in range(5):run(exe,which,2,cpu=a.cpu)
    if a.smoke_only:
        print("PASS both compilers, nominal return-value checks per selected fixture; no timing score")
        return
    if a.memory_path:
        stages=[(x,y) for x in ("GET","INCR") for y in ("full","exec","parse")]
        with (out/"paired.csv").open("w",newline="") as fd:
            w=csv.writer(fd,lineterminator="\n");w.writerow("cycle,order,backend,command,stage,operations,cpu_ns_per_op,max_rss_kib".split(","))
            for c in range(6):
                for ri in range(len(stages)):
                    i=(ri+c)%len(stages);cmd,stage=stages[i]
                    for order,b in enumerate((("asm","llvm") if (c+i)%2==0 else ("llvm","asm")),1):
                        def limit():
                            os.sched_setaffinity(0,{a.cpu});resource.setrlimit(resource.RLIMIT_CPU,(8,10))
                        proc=subprocess.Popen([out/(b+"-functions"),cmd,stage,"24000"],text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE,preexec_fn=limit)
                        _,status,usage=os.wait4(proc.pid,0);proc.returncode=os.waitstatus_to_exitcode(status)
                        so,se=proc.communicate();row=so.strip().split(",")
                        if proc.returncode or len(row)!=4 or row[:3]!=[cmd,stage,"384000"]:
                            raise RuntimeError("compiled path failed: "+str(proc.returncode)+" "+se[-200:])
                        w.writerow([c+1,order,b,*row,usage.ru_maxrss]);fd.flush()
        return
    with (out/"paired.csv").open("w",newline="") as fd:
        w=csv.writer(fd,lineterminator="\n");w.writerow("cycle,order,backend,function,n_calls,cpu_ns_per_call".split(","))
        for which in range(5):
            for pair in range(1,7):
                bs=("asm","llvm") if pair%2 else ("llvm","asm")
                for order,b in enumerate(bs,1):
                    row=run(out/(b+"-functions"),which,18000 if which==4 else 120000,cpu=a.cpu,capture=True).stdout.strip().split(",")
                    if len(row)!=3 or row[0]!=str(which):
                        raise ValueError("unexpected diagnostic measurement")
                    w.writerow([pair,order,b,*row]);fd.flush()


if __name__=="__main__":main()
