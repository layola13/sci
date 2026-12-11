"""Explicit e0b50865 spelling is an independent byte oracle; check rejects by exact name+line."""
import argparse,json,re,subprocess
from pathlib import Path
H=Path(__file__).resolve().parent; F=H/'fixtures'
CASES={"tail":42,"semi":5,"brace":17,"identity":42}
NEG={"brace.interface":("DensityInterfaceRequired",1),"tail.interface":("DensityInterfaceRequired",2),"brace.body":("DensityCompactFunction",1),"brace.arm":("DensityCompactBranch",3),"brace.location":("DensityTailUnknown",3),"semi.inline":("DensitySemicolonBoundary",3),"semi.brace":("DensitySemicolonBoundary",3),"tail.nonfinal":("DensityTailNotFinal",3),"tail.unit":("DensityTailUnit",3),"tail.unknown":("DensityTailUnknown",3)}
def invoke(argv,where):
    return subprocess.run([str(x) for x in argv],cwd=where,capture_output=True,timeout=90)
def ok(argv,where):
    r=invoke(argv,where)
    if r.returncode:raise RuntimeError((argv[1:],r.stderr.decode(errors='replace')[:300]))
    return r
def go(old,new,work,sa=None):
    work.mkdir(parents=True,exist_ok=True);result={}
    for n,rc in CASES.items():
        src=F/(n+'.sa2');expl=F/(n+'.explicit.sa2');left=work/(n+'.old.sa');right=work/(n+'.new.sa')
        ok([old,expl,left],work);ok([new,src,right],work)
        if left.read_bytes()!=right.read_bytes():raise ValueError(n+" changed expanded bytes")
        result[n]={"same_bytes":True}
        if sa:
            for label,x in (("explicit",left),("new",right)):
                ok([sa,"check",x],work); asm=work/(n+label+'.s');obj=asm.with_suffix('.o');elf=asm.with_suffix('.elf')
                ok([sa,"build-asm",x,'-o',asm],work);ok(["as","--64","-o",obj,asm],work);ok(["ld","-o",elf,obj],work)
                r=invoke([elf],work);assert (r.returncode,r.stdout,r.stderr)==(rc,b'',b''),(n,label,r.returncode); result[n][label+"_asm_exit"]=rc
    for n,(name,line) in NEG.items():
        r=invoke([new,F/(n+'.reject.sa2'),work/'reject.sa'],work)
        msg=r.stderr.decode().strip()
        if not (r.returncode==1 and msg.startswith(f"error: line {line}:") and msg.endswith('('+name+')')): raise ValueError((n,msg))
        result[n]={'error':name,'line':line}
    return result
if __name__=="__main__":
    a=argparse.ArgumentParser()
    for n in ('before','after','work'): a.add_argument('--'+n,required=True,type=Path)
    a.add_argument('--sa',type=Path);o=a.parse_args()
    print(json.dumps(go(o.before.resolve(),o.after.resolve(),o.work.resolve(),o.sa.resolve() if o.sa else None),indent=2))
