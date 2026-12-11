"""Real .sa2 driver acceptance; the native raw emitter is only used after verified expansion."""
import argparse,json,re,shutil,subprocess
from pathlib import Path
from pairs import CASES,NEG,F,invoke,ok
def check(sa,wd):
    wd.mkdir(parents=True,exist_ok=True);out={}
    for n,rc in CASES.items():
        f=wd/(n+'.sa2');shutil.copyfile(F/(n+'.sa2'),f);exe=wd/(n+'.elf')
        ok([sa,'check',f],wd);ok([sa,'build',f,'--no-incremental','--release-fast','-o',exe],wd)
        r=invoke([exe],wd);assert (r.returncode,r.stdout,r.stderr)==(rc,b'',b''),n;out[n]={'direct_check':True,'direct_build_exit':rc}
    for n,(err,line) in NEG.items():
        f=wd/(n+'.sa2');shutil.copyfile(F/(n+'.reject.sa2'),f);r=invoke([sa,'check',f],wd)
        msg=r.stderr.decode().strip();assert (r.returncode==1 and msg.startswith('error: line '+str(line)+':') and msg.endswith('('+err+')')),(n,msg)
        out[n]={'direct_error':err,'line':line}
    return out
if __name__=='__main__':
    a=argparse.ArgumentParser()
    for s in ('sa','work'):a.add_argument('--'+s,type=Path,required=True)
    o=a.parse_args();print(json.dumps(check(o.sa.resolve(),o.work.resolve()),indent=2))
