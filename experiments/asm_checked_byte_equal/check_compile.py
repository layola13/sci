"""Matched hosted driver+link budgets on frozen SA, not SLA frontend or cold-cache builds. Linux."""
import argparse,csv,datetime,hashlib,os,shutil,time
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for k in ['cli','redis-sa','nginx-sa','reference-products','out']:p.add_argument('--'+k,required=True,type=Path)
a=p.parse_args();d=a.out.resolve();d.mkdir(exist_ok=False,parents=True);cli=a.cli.resolve(strict=True);ref=a.reference_products.resolve(strict=True)
sha=lambda f:hashlib.sha256(f.read_bytes()).hexdigest()
sources={'redis':a.redis_sa.resolve(strict=True),'nginx':a.nginx_sa.resolve(strict=True)}
with (d/'rows.csv').open('w',newline='')as fp:
 keys='app round order option output_state utc load1 wall_s maxrss_kib assembly_sha256 emitted_bytes input_sha256 compiler_sha256'.split();w=csv.DictWriter(fp,fieldnames=keys);w.writeheader()
 for rnd,order in enumerate([('off','on'),('on','off')],1):
  for app in (('redis','nginx') if rnd==1 else ('nginx','redis')):
   for j,feat in enumerate(order,1):
    work=d/f'{rnd}-{app}-{j}';work.mkdir()
    for st in ('empty_output','immediate_rebuild'):
     dst=work/'app';log=work/(st+'.log');utc=datetime.datetime.now(datetime.timezone.utc).isoformat();load=os.getloadavg()[0];before=time.monotonic();pid=os.fork()
     if not pid:
      try:
       with log.open('wb')as f:os.dup2(f.fileno(),1);os.dup2(f.fileno(),2)
       env=dict(os.environ);env.pop('SCI_ASM_CHECKED_BYTE_EQUAL',None)
       if feat=='on':env['SCI_ASM_CHECKED_BYTE_EQUAL']='1'
       os.execve(str(cli),[str(cli),'build-asm',str(sources[app]),'--asm-driver=hosted','-o',str(dst)],env)
      finally:os._exit(127)
     _,status,acct=os.wait4(pid,0);dt=time.monotonic()-before
     if not os.WIFEXITED(status) or os.WEXITSTATUS(status):raise RuntimeError(f'failed {app} {feat} {st}: {log.read_text()[-200:]}')
     asm=work/'app.s';digest=sha(asm);assert digest==sha(ref/app/(feat+'.s')) and dst.stat().st_size>0
     w.writerow(dict(app=app,round=rnd,order=j,option=feat,output_state=st,utc=utc,load1=load,wall_s=dt,maxrss_kib=acct.ru_maxrss,assembly_sha256=digest,emitted_bytes=asm.stat().st_size,input_sha256=sha(sources[app]),compiler_sha256=sha(cli)));fp.flush()
print('PASS matched off/on exact emitted bytes in all 16 runs; no OS or SDK cache flush')
