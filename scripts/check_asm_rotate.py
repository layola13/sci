#!/usr/bin/env python3
"""Exercise actual hosted x86-64 rotate selection and deliberately unfused ordinary arithmetic."""
import argparse
import os
from pathlib import Path
import platform
import re
import subprocess
import tempfile


def run(cli,base,cc):
    if (platform.system(),platform.machine()) != ("Linux","x86_64"):
        raise SystemExit("requires Linux x86-64; not a pass elsewhere")
    cli=cli.resolve(strict=True);base.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base,prefix="owned-rotate-") as d:
        d=Path(d);sa=[];decl=[];funs=[]
        for k in range(1,64):
            name=f"rotate{k}";decl.append(f"extern uint64_t {name}(uint64_t);");funs.append(name)
            # Cover both definition orders, borrowed count literals, named constants
            # and reversed OR operands without relying on any application symbol.
            left=f" lo = shl x, {k}\n";right=f" hi = lshr x, {64-k}\n"
            if k%3: left=f" ka = {k}\n lo = shl x, ka\n !ka\n"
            if k%4: right=f" kb = {64-k}\n hi = lshr x, kb\n !kb\n"
            seq=left+right if k%2 else right+left
            sa.append(f"@export {name}(x: u64) -> u64:\nentry:\n"+seq+(" z = or lo, hi\n" if k%5 else " z = or hi, lo\n")+" return z\n")
        controls={
            "count_other":" lo = shl x, 13\n hi = lshr x, 50\n z = or lo, hi\n return z\n",
            "other_source":" lo = shl x, 13\n hi = lshr y, 51\n z = or lo, hi\n return z\n",
            "still_used":" lo = shl x, 13\n hi = lshr x, 51\n z = or lo, hi\n v = xor z, lo\n return v\n",
            "changed_source":" lo = shl x, 13\n x = xor x, y\n hi = lshr x, 51\n z = or lo, hi\n return z\n",
            "runtime_count":" lo = shl x, 13\n hi = lshr x, y\n z = or lo, hi\n return z\n",
        }
        for name,body in controls.items():
            sa.append(f"@export {name}(x: u64, y: u64) -> u64:\nentry:\n"+body)
            decl.append(f"extern uint64_t {name}(uint64_t,uint64_t);")
        (d/"rotate.sa").write_text("\n".join(sa))
        c="#include <stdint.h>\n#include <stdio.h>\n"+"\n".join(decl)+"\nstatic uint64_t (*const funcs[])(uint64_t)={"+",".join(funs)+"};\n"
        c+="""
int main(void){
 uint64_t s=UINT64_C(0x49bca65c1c50ba7d), total=0;
 for(unsigned i=0;i<4096;i++){
  s^=s<<13;s^=s>>7;s^=s<<17;
  uint64_t x=i==0?0:i==1?UINT64_MAX:i<66?UINT64_C(1)<<(i-2):s, y=s^(s>>17);
  for(unsigned k=1;k<64;k++){uint64_t want=(x<<k)|(x>>(64-k));if(funcs[k-1](x)!=want)return 1;total++;}
  if(count_other(x,y)!=((x<<13)|(x>>50)))return 2;
  if(other_source(x,y)!=((x<<13)|(y>>51)))return 3;
  if(still_used(x,y)!=(((x<<13)|(x>>51))^(x<<13)))return 4;
  if(changed_source(x,y)!=((x<<13)|((x^y)>>51)))return 5;
  uint64_t count=1+y%63;if(runtime_count(x,count)!=((x<<13)|(x>>count)))return 6;
  total+=5;
 }
 printf("PASS %llu independent word results, 63 rotation amounts and 5 unfused controls\\n",(unsigned long long)total);
 return 0;
}
"""
        (d/"oracle.c").write_text(c)
        asm=d/"rotate.s";subprocess.run([cli,"build-asm",d/"rotate.sa","--lib","--asm-hosted-module","-o",asm],check=True)
        text=asm.read_text()
        for name in [*funs,*controls]:
            m=re.search(r"^"+name+r":\n(.*?)^\s*ret\s*$",text,re.M|re.S)
            if not m:raise RuntimeError("function missing: "+name)
            n=len(re.findall(r"^\s*rolq \$",m[1],re.M))
            if n!=int(name in funs):raise RuntimeError("wrong selection count for "+name+": "+str(n))
        subprocess.run([cc,"-std=c11","-O2","-no-pie",d/"oracle.c",asm,"-o",d/"oracle"],check=True)
        subprocess.run([d/"oracle"],check=True)


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sa",required=True,type=Path);p.add_argument("--work-dir",required=True,type=Path);p.add_argument("--cc",default=os.getenv("CC","cc"))
    a=p.parse_args();run(a.sa,a.work_dir,a.cc)
