"""Paired before/after ASM source-to-ELF on exactly the same inputs. Linux x86-64."""
import argparse,hashlib,json,math,os,platform,statistics,subprocess,time
from pathlib import Path
HERE=Path(__file__).resolve().parent; ROOT=HERE.parents[1]
def run(cmd,wd):
    p=subprocess.run(list(map(str,cmd)),cwd=wd,capture_output=True,timeout=90)
    if p.returncode: raise RuntimeError((cmd[0],p.returncode,p.stderr.decode()[:700]))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def summary(pairs):
    ratios=sorted(y/x for x,y in pairs);n=len(ratios)
    # Exact distribution-free two-sided sign/order-statistic interval for the population median.
    k=0
    for j in range(1,n//2+1):
        if sum(math.comb(n,i) for i in range(j))/2**n<=.025:k=j
    ci=(ratios[k-1],ratios[n-k]) if k else (0,None)
    return dict(n=n,median_ms={stage:round(statistics.median(p[i] for p in pairs),4) for i,stage in enumerate(('before','after'))},
                median_paired_after_over_before=round(statistics.median(ratios),5),
                ci95=[round(x,5) if x is not None else None for x in ci],practical_bound_after_over_before=1.10,
                clears_10pct_upper=bool(ci[1] is not None and ci[1]<=1.10),samples_ms=pairs)
def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for n in ('before','after','sa-before','sa-after','work'):ap.add_argument('--'+n,type=Path,required=True)
    ap.add_argument('--pairs',type=int,default=32);o=ap.parse_args()
    if o.pairs<8 or o.pairs%2:ap.error("even pair count >= 8")
    wd=o.work.resolve();wd.mkdir(parents=True,exist_ok=True)
    if any(wd.iterdir()):ap.error("fresh work directory required")
    tools=[(o.before.resolve(),o.sa_before.resolve()),(o.after.resolve(),o.sa_after.resolve())]; names=['before','after']
    report={'platform':platform.machine(),'affinity':sorted(os.sched_getaffinity(0)),'load_before':os.getloadavg(),
            'tools':{names[i]:[sha(p) for p in xs] for i,xs in enumerate(tools)},'stages':{}}
    for label,source,expected in [('branch',ROOT/'experiments/sa2/examples/if_else_return.sa2',11),('loop',ROOT/'experiments/sa2/examples/for_sum.sa2',15),('hashmap_expand_only',ROOT/'experiments/sa2/util/hashmap.util.s12.sa2',None)]:
        samples=[]
        for i in range(-2,o.pairs):
            vals=[None,None];digests=[None,None]
            for arm in ((0,1) if i%2==0 else (1,0)):
                ex,sa=tools[arm];case=wd/f'{label}-{i}-{arm}';case.mkdir()
                src=case/'in.sa2';src.write_bytes(source.read_bytes());flat=case/'out.sa';assembly=case/'out.s';obj=case/'out.o';exe=case/'out.elf'
                start=time.perf_counter_ns()
                run([ex,src,flat],case)
                if expected is not None:
                    run([sa,'check',flat],case);run([sa,'build-asm',flat,'-o',assembly],case)
                    run(['as','--64','-o',obj,assembly],case);run(['ld','-o',exe,obj],case)
                vals[arm]=round((time.perf_counter_ns()-start)/1e6,5)
                if expected is not None:
                    p=subprocess.run([exe],cwd=case,capture_output=True,timeout=15)
                    assert (p.returncode,p.stdout,p.stderr)==(expected,b'',b''),(label,arm,p.returncode)
                digests[arm]=[sha(flat),sha(exe) if expected is not None else None]
            if digests[0]!=digests[1]:raise ValueError((label,i,'different expanded SA or ELF'))
            if i>=0:samples.append(vals)
        report['stages'][label]={'source':str(source.relative_to(ROOT)),'source_sha256':sha(source),
                'source_lines':len(source.read_bytes().splitlines()),'expected_exit':expected,**summary(samples)}
    report['load_after']=os.getloadavg();(wd/'timing.json').write_text(json.dumps(report,indent=2)+'\n')
    for k,v in report['stages'].items():print(k,v['median_ms'],v['median_paired_after_over_before'],v['ci95'],v['clears_10pct_upper'])
if __name__=='__main__':main()
