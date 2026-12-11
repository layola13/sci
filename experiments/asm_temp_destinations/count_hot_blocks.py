"""Diagnostic only: count actual normal compiler basic-block paths, never benchmark the instrumented file."""
from pathlib import Path
from collections import Counter,defaultdict
import re,json,csv,os,subprocess,hashlib
import argparse
p=argparse.ArgumentParser(description=__doc__)
for name in ('asm','native-archive','module-archive','out'):p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args();d=a.out.resolve();d.mkdir(exist_ok=False,parents=True);source=a.asm.resolve(strict=True);fixture=Path(__file__).resolve().parent/'ordinary_hot_path.c'
s=source.read_text().splitlines(keepends=True);heads=[(i,l.strip()[:-1])for i,l in enumerate(s[:-1])if l.strip().endswith(':')and s[i+1].strip()=='pushq %rbp']
leaders={}; metadata=[];exam=[];fn=0
for (b,name),(e,_) in zip(heads,heads[1:]):
 if not name.startswith('sla__'):continue
 lines=s[b:e];assert not any(re.search(r'-\d+\(%[re]sp\)',l) or l.strip().startswith('.cfi')for l in lines)
 last=max((i for i,l in enumerate(lines)if l.strip()in ('ret','retq')),default=-1)
 if last<0:continue
 assert not any(l.startswith('    ') and not l.strip().startswith(('.','#'))for l in lines[last+1:] if l.strip()),('unmodeled function tail',name)
 fn+=1;start=True
 for k,l in enumerate(lines[:last+1],b):
  t=l.strip()
  if t.endswith(':'):start=True;continue
  if not t or t.startswith(('.','#')):continue
  assert l.startswith('    '),(name,t[:50])
  if start:
   ix=len(metadata);leaders[k]=ix;info=Counter();slots=Counter();metadata.append((name,info,slots))
  h=t.split()[0];start=re.match(r'^(j\w+|loop\w*|callq?|retq?|syscall|ud2|int)\b',t)is not None;info['instructions']+=1
  if h in ('call','callq'):info['calls']+=1
  if h in ('pushq','popq') and t.split()[-1]in ('%rbx','%r12','%r13','%r14','%r15'):info['explicit-saved-gpr']+=1
  for m in re.finditer(r'(-\d+)\(%rbp\)',t):
   off=m[1];info['frame-references']+=1; op='L' if re.fullmatch(r'movq -\d+\(%rbp\), %[a-z0-9]+',t) else 'S' if re.fullmatch(r'movq %[a-z0-9]+, -\d+\(%rbp\)',t) else 'X';slots[off+':'+op]+=1
   info['frame-'+op]+=1
assert fn>0 and len(metadata)==len(leaders) and 0<len(metadata)<=65536
out=d/'instrumented.s'
with out.open('w')as f:
 for i,l in enumerate(s):
  if i in leaders:f.write(f'    pushfq\n    incq owned_block_count+{leaders[i]*8}(%rip)\n    popfq\n')
  f.write(l)
defhash=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
def run(*args):subprocess.run(list(map(str,args)),check=True)
obj=d/'count.o';pub=d/'exposed.o';bin=d/'count'
run('cc','-c',out,'-o',obj)
names=('sla__store_new','sla__view_parse','sla__view_classify','sla__view_exec','sa_vec_free','sa_vec_new')
run('objcopy',*('--globalize-symbol='+v for v in names),'--redefine-sym','main=__owned_application_entry',obj,pub)
run('cc','-std=c11','-O2','-Wall','-Wextra','-Werror','-no-pie','-Wl,--gc-sections,-z,noexecstack',fixture,pub,'-Wl,--start-group',a.native_archive.resolve(strict=True),a.module_archive.resolve(strict=True),'-Wl,--end-group','-lpthread','-lm','-ldl','-licuuc','-licudata','-o',bin)
raw=subprocess.check_output([bin],text=True);(d/'counts.txt').write_text(raw);assert 'PASS 16384' in raw
result={'input_asm_sha256':defhash(source),'fixture_sha256':defhash(fixture),'instrumented_functions':fn,'instrumented_basic_blocks':len(metadata),'diagnostic_only':True,'phases':{}}
for line in raw.splitlines():
 if not line.startswith('PHASE '):continue
 fields=line.split();mode=fields[1];hits={int(t.partition(':')[0]):int(t.partition(':')[2])for t in fields[2:]};tot=Counter();by=defaultdict(Counter);by_slot=defaultdict(Counter)
 for k,h in hits.items():
  name,metrics,slots=metadata[k]
  for m,v in metrics.items():tot[m]+=h*v;by[name][m]+=h*v
  for slot,v in slots.items():by_slot[name][slot]+=h*v
 rr={}
 for name,ct in by.items():rr[name]={'metrics':dict(ct),'slots':dict(by_slot[name])}
 result['phases'][mode]={'checked_replies':4096,'totals':dict(tot),'functions':rr}
 print(mode,'app insns/req',tot['instructions']/4096,'frame words',tot['frame-references']/4096,flush=True)
 for n in ('sla__siphash13_span','sla__view_eq_vec','sla__idx_probe_view__sret','sla__parse_i64_range__sret','sla__append_i64'):
  v=by.get(n,{});words=by_slot.get(n,{})
  print(n,'instructions',v.get('instructions',0)//4096,'frame moves',v.get('frame-references',0)//4096,'top_hash_pair',sum(ct for k,ct in words.items()if k.split(':')[0] in ('-56','-120'))/4096 if 'siphash' in n else '-', flush=True)
(d/'result.json').write_text(json.dumps(result,indent=2)+'\n');assert len(result['phases'])==4
