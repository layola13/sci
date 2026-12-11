"""Out-of-band witness only: never benchmark these wrapped objects."""
from pathlib import Path
import argparse, re, subprocess
p=argparse.ArgumentParser(description=__doc__)
for k in ('old-asm','new-asm','native-archive','module-archive','out'):p.add_argument('--'+k,type=Path,required=True)
p.add_argument("--count-frame-moves",action="store_true",help="Count actual explicit frame words in the one original product probe; never time this witness.")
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
baseline_trace=None; baseline_labels=None
for label,file in [('off',a.old_asm),('on',a.new_asm)]:
 s=file.read_text();needle='\n'+sym+':\n';assert s.count(needle)==1 and target not in s
 if a.count_frame_moves:
  # RBP-relative, full-word compiler-generated MOV only. The instrument saves
  # FLAGS and has zero net stack movement before the real instruction.
  span=re.search(r'(?ms)^'+re.escape(sym)+r':\n(.*?)(?=^[\w.$]+:\n    pushq %rbp\n)',s);assert span
  block=span[1];assert '(%rsp)' not in block
  labels=[z[:-1] for z in block.splitlines() if z.endswith(':')];assert len(labels)<256 and len(labels)==len(set(labels))
  if baseline_labels is None: baseline_labels=labels
  else: assert labels==baseline_labels
  slot_by_name={k:i for i,k in enumerate(labels)}
  emitted=[]
  for line in block.splitlines(keepends=True):
   if line.rstrip().endswith(':'):
    k=slot_by_name[line.rstrip()[:-1]];emitted.extend([line,f'    pushfq\n    incq measured_frame_blocks+{8*k}(%rip)\n    popfq\n']);continue
   m=re.fullmatch(r'    movq (-[0-9]+\(%rbp\)), (%[a-z0-9]+)\n',line)
   w=re.fullmatch(r'    movq (%[a-z0-9]+), (-[0-9]+\(%rbp\))\n',line)
   if '(%rbp)' in line: assert (m is None)!=(w is None),line
   if m or w:
    category='loads' if m else 'stores'
    emitted.append(f'    pushfq\n    incq measured_frame_{category}(%rip)\n    popfq\n')
    if (m and m[2] in ('%r12','%r13')) or (w and w[1] in ('%r12','%r13')):
     subset='restores' if m else 'saves'
     emitted.append(f'    pushfq\n    incq measured_home_{subset}(%rip)\n    popfq\n')
   emitted.append(line)
  s=s[:span.start(1)]+''.join(emitted)+s[span.end(1):]
 src=d/(label+'.s');src.write_text(s.replace(needle,'\n'+target+':\n')+wrap)
 obj=d/(label+'.o');public=d/(label+'-exposed.o');binary=d/label
 run('cc','-c',src,'-o',obj)
 names=('sla__store_new','sla__view_parse','sla__view_classify','sla__view_exec','sa_vec_free','sa_vec_new')
 run('objcopy',*('--globalize-symbol='+v for v in names),'--redefine-sym','main=__owned_application_entry',obj,public)
 run('cc',*(['-DCOUNT_FRAME_MOVES=1'] if a.count_frame_moves else []),'-std=c11','-O2','-Wall','-Wextra','-Werror','-no-pie','-Wl,--gc-sections,-z,noexecstack',Path(__file__).parent/'owned_probe.c',public,
     '-Wl,--start-group',a.native_archive.resolve(strict=True),a.module_archive.resolve(strict=True),'-Wl,--end-group','-lpthread','-lm','-ldl','-licuuc','-licudata','-o',binary)
 print(label,flush=True)
 out=subprocess.check_output([str(binary)],text=True);print(out,end='')
 if a.count_frame_moves:
  trace=next(v for v in out.splitlines() if v.startswith('control-block-hits:'))
  if baseline_trace is None: baseline_trace=trace
  else: assert trace==baseline_trace,'different actual CFG path counts: not a matched diagnostic'
