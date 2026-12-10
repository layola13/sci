#!/usr/bin/env python3
"""Control the link layout of two local, already-built hosted x86-64 applications.

Diagnostic only. Accept no network target; never modify inputs. Refuse unfamiliar
assembly, a different natural link or an unexpected changed-function set.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import tempfile


def run(*argv):
    return subprocess.check_output(list(map(str,argv)),stderr=subprocess.STDOUT)


def symbols(exe):
    return {m[2]:int(m[1],16) for line in run("nm","-n",exe).decode().splitlines()
            if (m:=re.fullmatch(r"([0-9a-f]+) [tT] (.+)",line))}


def text_base(exe):
    m=re.search(r"^\s*\d+\s+\.text\s+[0-9a-f]+\s+([0-9a-f]+)",run("objdump","-h",exe).decode(),re.M)
    if not m:raise ValueError("missing text section")
    return int(m[1],16)


def require(b,msg):
    if not b:raise ValueError(msg)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for s in ("old","trial"):
        p.add_argument("--"+s+"-asm",type=Path,required=True)
        p.add_argument("--"+s+"-bin",type=Path,required=True)
    for s in ("native-archive","module-archive","out"):p.add_argument("--"+s,type=Path,required=True)
    p.add_argument("--changed",action="append",required=True,help="expected original function name; repeat for every changed body")
    p.add_argument("--cc",default=os.environ.get("CC","cc"))
    a=p.parse_args()
    require((platform.system(),platform.machine())==("Linux","x86_64"),"requires hosted Linux x86-64/GNU binutils")
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=False)
    kinds=("old","trial"); bins={k:getattr(a,k+"_bin").resolve(strict=True) for k in kinds}
    path={k:getattr(a,k+"_asm").resolve(strict=True) for k in kinds};src={k:path[k].read_text() for k in kinds}
    ms={k:list(re.finditer(r"^([\w.$]+):\n    pushq %rbp\n",src[k],re.M)) for k in kinds}
    names=[m[1] for m in ms["old"]]
    require(len(names)>1 and len(set(names))==len(names) and names==[m[1] for m in ms["trial"]],"function lineup or order differs")
    bodies={k:{m[1]:src[k][m.start():ms[k][i+1].start() if i+1<len(names) else len(src[k])]
              for i,m in enumerate(ms[k])} for k in kinds}
    changed=[n for n in names if bodies["old"][n]!=bodies["trial"][n]]
    require(set(changed)==set(a.changed) and names[-1] not in changed,"unexpected changed functions, or last function has no sized successor")
    after={n:names[names.index(n)+1] for n in changed}; natural={k:symbols(bins[k]) for k in kinds}
    sizes={k:{n:natural[k][after[n]]-natural[k][n] for n in changed} for k in kinds}
    require(all(v>0 for row in sizes.values() for v in row.values()),"invalid function extent")
    def link(s,e):
        run(a.cc,"-no-pie","-Wl,--gc-sections,-z,noexecstack",s,"-Wl,--start-group",a.native_archive.resolve(strict=True),
            a.module_archive.resolve(strict=True),"-Wl,--end-group","-lpthread","-lm","-ldl","-licuuc","-licudata","-o",e)
    with tempfile.TemporaryDirectory(prefix="sections-",dir=out) as t:
        d=Path(t)
        def section(e,k):
            b=d/"section"; q=d/"scratch.elf"
            run("objcopy","--dump-section",k+"="+str(b),e,q)
            return b.read_bytes()
        aligned={}; raw={}; addr={};proof={}
        for k in kinds:
            orig=out/(k+"-natural");link(path[k],orig)
            for sn in (".text",".rodata",".data"):require(section(orig,sn)==section(bins[k],sn),k+" natural relink differs: "+sn)
            require(symbols(orig)==natural[k],k+" natural text symbol map differs")
            pads={}; text=src[k]
            for n in changed:
                count=max(sizes[z][n] for z in kinds)-sizes[k][n]
                if not count:continue
                require(bool(re.search(r"(?m)^    (?:ret|ud2)\n\s*\Z",bodies[k][n])),"cannot prove terminal predecessor: "+n)
                nxt=after[n];anchor="\n"+nxt+":\n    pushq %rbp\n"
                require(text.count(anchor)==1,"anchor not unique: "+nxt)
                pads[nxt]=count;text=text.replace(anchor,"\n    .fill "+str(count)+",1,0x90"+anchor)
            sa=out/(k+"-aligned.s");sa.write_text(text);aligned[k]=out/(k+"-aligned");link(sa,aligned[k])
            raw[k]=section(aligned[k],".text");addr[k]=symbols(aligned[k])
            h=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
            proof[k]={"official_sha256":h(bins[k]),"natural_relink_sha256":h(orig),"aligned_sha256":h(aligned[k]),"pad_before":pads}
        off=text_base(aligned["old"])
        require(off==text_base(aligned["trial"]) and len(raw["old"])==len(raw["trial"]),"whole-text origin/size differs")
        require(all(addr["old"][n]==addr["trial"][n] for n in names),"not all app entries coincide")
        first=addr["old"][names[0]]-off
        require(first>=0 and raw["old"][:first]==raw["trial"][:first],"different code before first app entry")
        for i,n in enumerate(names):
            if n in changed:continue
            lo=addr["old"][n]-off; hi=addr["old"][names[i+1]]-off if i+1<len(names) else len(raw["old"])
            require(hi>lo>=0 and raw["old"][lo:hi]==raw["trial"][lo:hi],"unchanged code range differs: "+n)
        for sn in (".rodata",".data"):require(section(aligned["old"],sn)==section(aligned["trial"],sn),"aligned data differs: "+sn)
    proof.update(entry_addresses=len(names),unchanged_ranges=len(names)-len(changed),changed=changed,
                 original_function_bytes=sizes,text_base=off)
    (out/"proof.json").write_text(json.dumps(proof,indent=2)+"\n")
    print("PASS",len(names),"identical entry addresses;",len(names)-len(changed),"unchanged function ranges byte-identical")
    print("Diagnostic ELF files only. Changed function internals, concurrency and host noise are not controlled by padding.")


if __name__=="__main__":main()
