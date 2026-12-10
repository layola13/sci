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
    p.add_argument("--cc",default=os.getenv("CC","cc"));p.add_argument("--objcopy",default="objcopy")
    a=p.parse_args()
    if (platform.system(),platform.machine())!=("Linux","x86_64") or a.cpu not in os.sched_getaffinity(0):
        raise SystemExit("requires Linux x86-64 and an available CPU index; not a pass elsewhere")
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=False)
    cgus=[a.llvm_objects/f"redis_cgu_{i}.o" for i in range(4)]
    if len(list(a.llvm_objects.glob("redis_cgu_*.o")))!=4 or not all(s.is_file() for s in cgus):
        raise SystemExit("expected the four pinned LLVM objects")
    caller=out/"caller.o";raw=out/"asm-input.o";published=out/"asm-functions.o"
    run(a.cc,"-O2","-c",ROOT/"tests/hosted-scalar/function_costs.c","-o",caller)
    run(a.cc,"-c",a.asm_s,"-o",raw)
    rename="main=product_default_main"
    run(a.objcopy,"--redefine-sym",rename,*("--globalize-symbol="+n for n in NAMES),raw,published)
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
        for which in range(5):
            run(exe,which,2,cpu=a.cpu)
    if a.smoke_only:
        print("PASS both compilers, five nominal return-value checks per product; no timing score")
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
