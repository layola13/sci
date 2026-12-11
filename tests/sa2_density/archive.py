"""Record and compare raw expanded bytes and complete named errors on every pinned SA2 input."""
import argparse, hashlib, json, subprocess
from pathlib import Path
from metrics import measure
HERE=Path(__file__).resolve().parent; ROOT=HERE.parents[1]; MAN=json.loads((HERE/'manifest.json').read_text())
def expand(ex,p,out):
    r=subprocess.run([str(ex),str(p),str(out)],cwd=ROOT,capture_output=True,timeout=15)
    if r.returncode:return {"rc":r.returncode,"diagnostic":r.stderr.decode().strip()}
    raw=out.read_bytes(); return {"sha256":hashlib.sha256(raw).hexdigest(),"expanded_lines":len(raw.splitlines())}
def baseline(ex,work):
    # The archived hand sources and old surfaces are immutable even after new fixtures ship.
    for row in MAN["rows"]:
        for key in ('hand','surface'):
            v=row[key]; assert hashlib.sha256((ROOT/v['path']).read_bytes()).hexdigest()==v['sha256'],v['path']
    legacy={p:expand(ex,ROOT/p,work/'out.sa') for p in MAN['legacy']}
    density={r['surface']['path']:expand(ex,ROOT/r['surface']['path'],work/'out.sa') for r in MAN['rows']}
    return {'base':MAN['base'],'legacy':legacy,'density':density}
if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('--expander',type=Path,required=True);a.add_argument('--work',type=Path,required=True);a.add_argument('--write-baseline',action='store_true');o=a.parse_args()
    o.work.mkdir(parents=True,exist_ok=True); got=baseline(o.expander.resolve(),o.work.resolve()); path=HERE/'baseline.json'
    if o.write_baseline:
        if path.exists(): raise SystemExit('refusing to overwrite frozen baseline')
        path.write_text(json.dumps(got,indent=2)+'\n')
    want=json.loads(path.read_text()); bad=[(sec,k,v,want[sec].get(k)) for sec in ('legacy','density') for k,v in got[sec].items() if want[sec].get(k)!=v]
    print('legacy',len(got['legacy']),'rejects',sum('rc' in v for v in got['legacy'].values()),'density',len(got['density']),'expanded lines',sum(v.get('expanded_lines',0) for v in got['density'].values()),'differences',len(bad))
    if bad:print(*bad,sep='\n');raise SystemExit(1)
