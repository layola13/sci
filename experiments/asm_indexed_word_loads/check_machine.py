"""Build the isolated machine-state witnesses with the compiler's actual pass."""
import argparse,subprocess,sys,re
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--out',type=Path,required=True);p.add_argument('--zig',default='zig');a=p.parse_args()
here=Path(__file__).resolve().parent;repo=here.parents[1];d=a.out.resolve();d.mkdir(exist_ok=False,parents=True)
z=subprocess.run([a.zig,'test','-O','ReleaseSafe','--dep','pilot','-Mroot='+str(here/'machine_witness.zig'),'-Mpilot='+str(repo/'src/emit_x86/indexed_word_loads.zig'),'--cache-dir',str(d/'zig-cache')],capture_output=True,text=True)
log=z.stdout+z.stderr;(d/'zig.log').write_text(log)
if z.returncode!=0:raise SystemExit(log[-1400:])
parts=re.findall(r'\nBEGIN_OWNED_ASM\n(.*?)END_OWNED_ASM\n',log,re.S);assert len(parts)==2
f=d/'words.s';f.write_text('\n'.join(parts)+'\n.section .note.GNU-stack,"",@progbits\n')
exe=d/'words';subprocess.run(['cc','-std=c11','-O2','-Wall','-Wextra','-Werror',f,here/'ordinary_words.c','-o',exe],check=True);subprocess.run([exe],check=True)
