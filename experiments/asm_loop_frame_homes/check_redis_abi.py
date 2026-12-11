"""Out-of-band witness only: never benchmark these wrapped objects."""
from pathlib import Path
import argparse, subprocess
p=argparse.ArgumentParser(description=__doc__)
for k in ('old-asm','new-asm','native-archive','module-archive','out'):p.add_argument('--'+k,type=Path,required=True)
a=p.parse_args(); d=a.out.resolve(); d.mkdir(parents=True,exist_ok=False)
sym='sla__idx_probe_view__sret';target='__owned_original_probe_body'
# Preserve the caller's r12/r13 and leave all six actual ABI inputs alone.
# At call time %rsp stays 16-aligned. RAX must be the *exact* input sret pointer.
wrap=f"""
.text
{sym}:
    pushq %r12
    pushq %r13
    subq $8, %rsp
    movq %rdi, (%rsp)
    movabsq $0x37ad905ef072a8b3, %r12
    movabsq $0x6cbafd1075e23849, %r13
    call {target}
    cmpq (%rsp), %rax
    jne __owned_probe_mismatch
    movabsq $0x37ad905ef072a8b3, %r11
    cmpq %r11, %r12
    jne __owned_probe_mismatch
    movabsq $0x6cbafd1075e23849, %r11
    cmpq %r11, %r13
    jne __owned_probe_mismatch
    incq measured_probe_returns(%rip)
    addq $8, %rsp
    popq %r13
    popq %r12
    ret
__owned_probe_mismatch:
    call abort
.section .note.GNU-stack,"",@progbits
"""
def run(*x): subprocess.run([str(k) for k in x],check=True)
for label,file in [('off',a.old_asm),('on',a.new_asm)]:
 s=file.read_text();needle='\n'+sym+':\n';assert s.count(needle)==1 and target not in s
 src=d/(label+'.s');src.write_text(s.replace(needle,'\n'+target+':\n')+wrap)
 obj=d/(label+'.o');public=d/(label+'-exposed.o');binary=d/label
 run('cc','-c',src,'-o',obj)
 names=('sla__store_new','sla__view_parse','sla__view_classify','sla__view_exec','sa_vec_free','sa_vec_new')
 run('objcopy',*('--globalize-symbol='+v for v in names),'--redefine-sym','main=__owned_application_entry',obj,public)
 run('cc','-std=c11','-O2','-Wall','-Wextra','-Werror','-no-pie','-Wl,--gc-sections,-z,noexecstack',Path(__file__).parent/'owned_probe.c',public,
     '-Wl,--start-group',a.native_archive.resolve(strict=True),a.module_archive.resolve(strict=True),'-Wl,--end-group','-lpthread','-lm','-ldl','-licuuc','-licudata','-o',binary)
 print(label,flush=True);run(binary)
