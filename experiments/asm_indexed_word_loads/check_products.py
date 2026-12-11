"""Anchor every changed .s instruction to one of the two compiler rules; inspect the actual linked G3 probe."""
from pathlib import Path
import argparse, hashlib, re, json, subprocess
p=argparse.ArgumentParser(description=__doc__)
for k in ('old-bin','new-bin','old-s','new-s','out'):p.add_argument('--'+k,type=Path,required=True)
p.add_argument('--target',help='one actual local symbol to check in linked ELF via nm/objdump')
a=p.parse_args()
def digest(x):return hashlib.sha256(x.read_bytes()).hexdigest()
def normalize(path):return path.read_text().splitlines()
old,new=normalize(a.old_s),normalize(a.new_s);i=j=0;sites=[];name='';block='';control=False
word=r'(-[0-9]+\(%rbp\))';first=re.compile('    movq '+word+', %rax')
def maybe(k):
 if k+8>len(old):return None
 m=first.fullmatch(old[k]);h=re.fullmatch(r'    shlq \$([123]), %rax',old[k+1]);b=first.fullmatch(old[k+3])
 if not (m and h and b) or old[k+2]!='    movq %rax, %r11':return None
 if old[k+4:k+8]!=['    movq %r11, %rcx','    addq %rcx, %rax','    movq %rax, %r11','    movq (%r11), %rax']:return None
 x,y,shift=m[1],b[1],int(h[1]);L=[f'    movq {x}, %rcx',f'    movq {y}, %rax',f'    movq (%rax,%rcx,{1<<shift}), %rax']
 R=[f'    movq {x}, %rcx',f'    shlq ${shift}, %rcx',f'    movq {y}, %rax','    addq %rcx, %rax','    movq %rax, %r11','    movq (%r11), %rax']
 for kind,end in (('scaled',L),('all_state',R)):
  if new[j:j+len(end)]==end:return kind,len(end)
 return None
while i<len(old) and j<len(new):
 if old[i]==new[j]:
  l=old[i]
  if l.endswith(':'):
   block=l[:-1];control=False
   if old[i+1:i+2]==['    pushq %rbp']:name=block
  elif re.match(r'^    (j\w+|ret|call|syscall)\b',l):control=True
  i+=1;j+=1;continue
 out=maybe(i);assert out,(name,i,j,old[i:i+2],new[j:j+2]);kind,n=out;sites.append(dict(function=name,label=block,unconditional_since_label=not control,kind=kind,removed=8-n));i+=8;j+=n
assert i==len(old)and j==len(new)and sites,'unsupported difference, no change, or truncated source'
from collections import Counter
z={'old_asm_sha256':digest(a.old_s),'new_asm_sha256':digest(a.new_s),'old_elf_sha256':digest(a.old_bin),'new_elf_sha256':digest(a.new_bin),'forms':dict(Counter(s['kind']for s in sites)),'changed_functions':len(set(s['function']for s in sites)),'total_sites':len(sites),'whole_assembly_else_unchanged':True}
def sections(path):
 raw=path.read_bytes();s={}
 for l in subprocess.check_output(['objdump','-h',str(path)],text=True).splitlines():
  f=l.split()
  if len(f)>=6 and f[0].isdigit() and f[1] in ('.text','.rodata','.data'):
   n,o=int(f[2],16),int(f[5],16);s[f[1]]={'bytes':n,'sha256':hashlib.sha256(raw[o:o+n]).hexdigest()}
 assert len(s)==3;return s
z['linked_sections']={'old':sections(a.old_bin),'new':sections(a.new_bin)}
if a.target:
 name=a.target;symbols=[l[:-1] for ix,l in enumerate(old[:-1])if l.endswith(':')and old[ix+1]=='    pushq %rbp'];nxt=symbols[symbols.index(name)+1];z['target_sites']=[v for v in sites if v['function']==name];z['target']={}
 for label,elf in [('old',a.old_bin),('new',a.new_bin)]:
  sy={t[-1]:int(t[0],16)for l in subprocess.check_output(['nm','-an',str(elf)],text=True).splitlines()if len(t:=l.split())==3 and t[1].lower()=='t' and t[-1] in (name,nxt)}
  s,e=sy[name],sy[nxt];lines=subprocess.check_output(['objdump','-d','--no-show-raw-insn','--start-address='+str(s),'--stop-address='+str(e),str(elf)],text=True).splitlines();ins=[q for q in lines if re.match(r'^\s*[0-9a-f]+:\s+\S',q)]
  z['target'][label]={'start':hex(s),'bytes':e-s,'instructions':len(ins),'frame_memory':sum('(%rbp)' in q and 'lea' not in q for q in ins),'scaled_operands':sum(bool(re.search(r'\(%\w+,%\w+,[248]\)',q))for q in ins),'returns':sum(bool(re.search(r'\bret\s*$',q))for q in ins),'calls':sum(bool(re.search(r'\bcall\s',q))for q in ins)}
 assert z['target']['old']['instructions']-z['target']['new']['instructions']==sum(s['removed'] for s in z['target_sites'])
a.out.write_text(json.dumps(z,indent=2)+'\n');print({k:z[k]for k in ['total_sites','changed_functions','forms']},z.get('target'),z.get('target_sites'))
