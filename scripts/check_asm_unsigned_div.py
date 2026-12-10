#!/usr/bin/env python3
"""Verify the actual hosted SysV x86-64 backend on ordinary unsigned arithmetic.

Creates only disposable fixtures underneath --work-dir. Unknown or unsupported
divisors deliberately retain their prior paths; division by zero is never run.
"""
from pathlib import Path
import argparse
import os
import platform
import re
import subprocess
import tempfile

DIVISORS = (1, 2, 3, 5, 7, 10, 14, 25, 100, 1000, 8192)
FALLBACK = {7, 25}


def wrappers():
    sa = []
    headers = []
    data = []
    for den in DIVISORS:
        for name, op in (("quo", "udiv"), ("rem", "urem")):
            fun = name + str(den)
            sa.append(f"@export {fun}(x: u64) -> u64:\nentry:\n    out = {op} x, {den}\n    return out\n")
            headers.append(f"extern uint64_t {fun}(uint64_t);\n")
        data.append(f"{{{den},quo{den},rem{den}}}")
    for name, op, args in (("dynamic_quotient", "udiv", "x: u64, y: u64"), ("signed10", "sdiv", "x: i64"),
                           ("nominal_zero_literal", "udiv", "x: u64")):
        rhs = "y" if name == "dynamic_quotient" else ("10" if name == "signed10" else "0")
        typ = "i64" if name == "signed10" else "u64"
        sa.append(f"@export {name}({args}) -> {typ}:\nentry:\n    out = {op} x, {rhs}\n    return out\n")
    c = """#include <stdint.h>
#include <stdio.h>
extern uint64_t dynamic_quotient(uint64_t,uint64_t);
extern int64_t signed10(int64_t);
""" + "".join(headers) + """
struct item {uint64_t d; uint64_t (*q)(uint64_t),(*r)(uint64_t);};
static const struct item rows[]={""" + ",".join(data) + """};
int main(void){
 uint64_t x=2701,checks=0;
 for(unsigned k=0;k<4096;k++){
  x=x*UINT64_C(6364136223846793005)+1442695040888963407ULL;
  for(unsigned i=0;i<sizeof rows/sizeof *rows;i++){
   struct item a=rows[i];uint64_t edge=x/a.d*a.d;
   uint64_t xs[]={0,1,x,UINT64_MAX,UINT64_C(1)<<63,edge-1,edge,edge+1};
   for(unsigned j=0;j<sizeof xs/sizeof *xs;j++){
    uint64_t v=xs[j];if(a.q(v)!=v/a.d || a.r(v)!=v%a.d || dynamic_quotient(v,a.d)!=v/a.d){
     fprintf(stderr,"mismatch divisor %llu, data index %u\\n",(unsigned long long)a.d,j);return 1;
    }checks+=3;
   }
  }
  int64_t s=(int64_t)x;if(signed10(s)!=s/10){fputs("signed control mismatch\\n",stderr);return 1;}checks++;
 }
 printf("PASS %llu actual native generated results against C; zero divisor not evaluated\\n",(unsigned long long)checks);
 return 0;
}
"""
    return "\n".join(sa), c


def check(cli, work, cc):
    if (platform.system(), platform.machine()) != ("Linux", "x86_64"):
        raise SystemExit("requires Linux x86-64; not a pass on other platforms")
    cli = cli.resolve(strict=True)
    work.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="unsigned-div-",dir=work) as t:
        t = Path(t); src = t/"numbers.sa"; asm = t/"numbers.s"; caller = t/"caller.c"
        numbers, c = wrappers(); src.write_text(numbers); caller.write_text(c)
        subprocess.run([cli,"build-asm",src,"--lib","--asm-hosted-module","-o",asm], check=True)
        body = asm.read_text()
        def div_ins(name):
            match = re.search(r"^"+name+r":\n(.*?)^\s*ret\s*$",body,re.S|re.M)
            if not match: raise ValueError("No complete emitted function "+name)
            return re.findall(r"^\s*(i?divq)\s+",match[1],re.M)
        for den in DIVISORS:
            for prefix in ("quo", "rem"):
                if div_ins(prefix+str(den)) != (["divq"] if den in FALLBACK else []):
                    raise ValueError(f"unexpected hardware division path in {prefix}{den}")
        for name, ins in (("dynamic_quotient","divq"),("signed10","idivq"),("nominal_zero_literal","divq")):
            if div_ins(name) != [ins]: raise ValueError(f"changed fallback path: {name}")
        subprocess.run([cc,"-O2","-no-pie",caller,asm,"-o",t/"check"], check=True)
        subprocess.run([t/"check"],check=True)


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sa",type=Path,required=True)
    p.add_argument("--work-dir",type=Path,required=True)
    p.add_argument("--cc",default=os.getenv("CC","cc"))
    a=p.parse_args();check(a.sa,a.work_dir,a.cc)
