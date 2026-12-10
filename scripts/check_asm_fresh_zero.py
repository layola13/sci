#!/usr/bin/env python3
"""Compare actual, in-bounds owned-object initialization through the hosted compiler.
No forced allocation failures; verify the existing null-failure path structurally.
"""
import argparse
import os
from pathlib import Path
import platform
import re
import subprocess
import tempfile

CASES = {
    "normal": ("", "p = alloc 32\n z = 0\n c = z as u64\n store p+0, c as u64\n store p+8, c as u64\n store p+16, c as u64\n store p+24, 7 as u64\n return p"),
    "odd": ("", "p = alloc 153\n store p+0, 0 as u64\n store p+152, 0 as u8\n return p"),
    "paint_call": ("", "p = alloc 32\n call @owned_check_and_paint(p)\n store p+8, 0 as u64\n return p"),
    "branch_case": ("flag: u64", "p = alloc 32\n br flag -> paint, merge\npaint:\n call @owned_check_and_paint(p)\n jmp merge\nmerge:\n store p+8, 0 as u64\n return p"),
    "opaque": ("", "p = call @owned_nonzero(32)\n store p+8, 0 as u64\n return p"),
    "existing": ("&p: ptr", "store p+8, 0 as u64\n return p"),
    "after_write": ("", "p = alloc 32\n store p+8, 51 as u64\n store p+8, 0 as u64\n return p"),
    "dynamic": ("n: u64", "p = alloc n\n store p+8, 0 as u64\n return p"),
}
C = r"""#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
extern uint8_t *normal(void),*odd(void),*paint_call(void),*branch_case(uint64_t),*opaque(void),*existing(uint8_t*),*after_write(void),*dynamic(uint64_t);
uint8_t* owned_nonzero(uint64_t n){uint8_t*p=malloc(n);if(!p)exit(30);memset(p,0x59,n);return p;}
void owned_check_and_paint(uint8_t*p){for(int i=0;i<32;i++)if(p[i])exit(31);memset(p,0x59,32);}
static unsigned checks;
static void expect(uint8_t*p,size_t n,unsigned style){
 if(!p)exit(40);
 for(size_t i=0;i<n;i++){
  unsigned char w=0;if(style==1 && i==24)w=7;
  if(style==2 && !(i>=8&&i<16))w=0x59;
  if(p[i]!=w)exit(41);checks++;
 }
 free(p);
}
int main(void){
 for(int i=0;i<64;i++){
  expect(normal(),32,1);expect(odd(),153,0);expect(paint_call(),32,2);
  expect(branch_case(0),32,0);expect(branch_case(1),32,2);expect(opaque(),32,2);
  uint8_t*p=owned_nonzero(32);if(existing(p)!=p)return 42;expect(p,32,2);
  expect(after_write(),32,0);expect(dynamic(32),32,0);
 }
 printf("PASS %u owned bytes: fresh, reused/prefilled, opaque, read/write call, branches and odd-sized allocation\n",checks);
 return 0;
}
"""


def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--sa",type=Path,required=True)
    p.add_argument("--work-dir",type=Path,required=True);p.add_argument("--cc",default=os.getenv("CC","cc"));a=p.parse_args()
    if (platform.system(),platform.machine())!=("Linux","x86_64"):raise SystemExit("requires hosted Linux x86-64")
    a.work_dir.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=a.work_dir,prefix="owned-fresh-") as tmp:
        d=Path(tmp);src=d/"owned.sa"
        src.write_text("@extern owned_nonzero(n: u64) -> ptr\n@extern owned_check_and_paint(&p: ptr) -> void\n" + "\n".join(f"@export {n}({args}) -> ptr:\nentry:\n {body}\n"for n,(args,body)in CASES.items()))
        (d/"oracle.c").write_text(C);asm=d/"owned.s"
        subprocess.run([a.sa.resolve(strict=True),"build-asm",src,"--lib","--asm-hosted-module","-o",asm],check=True)
        s=asm.read_text()
        for name in CASES:
            start=s.index("\n"+name+":\n")+1
            nextfun=re.search(r'^[\w.$]+:\n    pushq %rbp\n',s[start+len(name)+2:],re.M)
            end=start+len(name)+2+nextfun.start() if nextfun else len(s)
            fun=s[start:end]
            checked="call calloc\n    testq %rax, %rax\n    jnz 9f\n    call abort\n9:"
            if fun.count(checked)!=int(name not in ("opaque","existing")):
                raise RuntimeError("expected original checked allocator in "+name)
            if name in ("normal","odd") and re.search(r'^    mov[bwlq] \$0, (?:\d+)?\(%r(?:10|11|ax)\)$',fun,re.M):
                raise RuntimeError("fresh-object ordinary zero stores still present in "+name)
        exe=d/"oracle";subprocess.run([a.cc,"-std=c11","-O2","-no-pie",d/"oracle.c",asm,"-o",exe],check=True)
        subprocess.run([exe],check=True)

if __name__=="__main__":main()
