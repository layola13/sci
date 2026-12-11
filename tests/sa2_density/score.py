"""Deterministic, conservative rewrites across EVERY frozen row. Never remove a failing row."""
import argparse,hashlib,json,re
from pathlib import Path
from collections import Counter
from archive import HERE,ROOT,MAN,expand
from metrics import measure
ATOM=r"(?:[A-Za-z_][A-Za-z_0-9]*|-?[0-9]+)"
HEADER=re.compile(r"^@?(?:export )?[A-Za-z_][A-Za-z_0-9]*\([^()]*\)\s*->\s*([^ :\n]+):$")
def rewrite(raw,stage):
    lines=raw.splitlines(keepends=True); out=list(lines); reasons=Counter(); used=Counter()
    if stage=="tail":
        p=0
        while p<len(lines):
            s=lines[p].rstrip('\r\n'); h=HEADER.fullmatch(s)
            if not h:p+=1; continue
            q=p+1
            while q<len(lines):
                v=lines[q].rstrip('\r\n')
                if v and not v.startswith((' ','\t','//','L_')) and (HEADER.fullmatch(v) or v.startswith(('@','[','#','$','trait ','struct ','enum ','impl '))): break
                q+=1
            last=q-1
            while last>p and (not lines[last].strip() or lines[last].lstrip().startswith('//')):last-=1
            for i in range(p+1,q):
                v=lines[i].rstrip('\r\n')
                if not v.strip().startswith('return'):continue
                m=re.fullmatch('    return ('+ATOM+')',v)
                if h.group(1) in ('void','unit'):reasons['unit-return']+=1
                elif i!=last:reasons['not-body-tail']+=1
                elif not m:reasons['noncanonical-indent-or-nonatom']+=1
                else:out[i]=lines[i].replace('    return ','    ',1);used['terminal-atom']+=1
            p=q
        return ''.join(out),used,reasons
    if stage=='semicolon':
        # Archived source was already newline-terminated; do not fabricate gains by adding semicolons first.
        return raw,used,Counter({'newline-already-terminates-statement':len(lines)})
    if stage=='brace':
        out=[];i=0
        while i<len(lines):
            v=lines[i].rstrip('\r\n');h=HEADER.fullmatch(v);nl='\n' if lines[i].endswith('\n') else ''
            if h and h.group(1) not in ('void','unit') and i+2<len(lines) and lines[i+1].rstrip('\r\n')=='L_ENTRY:':
                m=re.fullmatch('    ('+ATOM+')',lines[i+2].rstrip('\r\n'))
                if m and m[1] not in ('return','continue','break'):
                    out.append(v+' '+m[1]+('\n' if lines[i+2].endswith('\n') else ''));used['single-line-function']+=1;i+=3;continue
            m=re.fullmatch(r'( *)if (.+) \{',v)
            if m and i+2<len(lines):
                ws,cond=m.groups(); ret=re.fullmatch(re.escape(ws+'    return ')+f'({ATOM})',lines[i+1].rstrip('\r\n'))
                close=lines[i+2].rstrip('\r\n')
                if ret and close==ws+'}':
                    out.append(ws+'if '+cond+' => return '+ret[1]+('\n' if lines[i+2].endswith('\n') else ''));used['one-arm']+=1;i+=3;continue
                if ret and close==ws+'} else {' and i+4<len(lines) and lines[i+4].rstrip('\r\n')==ws+'}':
                    alt=re.fullmatch(re.escape(ws+'    return ')+f'({ATOM})',lines[i+3].rstrip('\r\n'))
                    if alt:
                        out.append(ws+'if '+cond+' => return '+ret[1]+' else => return '+alt[1]+('\n' if lines[i+4].endswith('\n') else ''));used['two-arms']+=1;i+=5;continue
                reasons['compound-arm-or-noncanonical-indent']+=1
            elif h:reasons['function-not-single-canonical-atom']+=1
            out.append(lines[i]);i+=1
        return ''.join(out),used,reasons
    raise ValueError(stage)

def score(ex,work,stages):
    work.mkdir(parents=True,exist_ok=True); base=json.loads((HERE/'baseline.json').read_text())['density']; rows=[];failures=[]
    for i,row in enumerate(MAN['rows']):
        path=row['surface']['path']; raw=(ROOT/path).read_text(); results=[]
        for stage in stages:
            raw,used,why=rewrite(raw,stage); f=work/(str(i)+'-'+stage+'.sa2');f.write_text(raw)
            got=expand(ex,f,work/'out.sa')
            if got!=base[path]:failures.append([path,stage,got,base[path]])
            results.append({'stage':stage,**measure(raw),'expanded_lines':got.get('expanded_lines'),'rewrites':dict(used),'not_rewritten':dict(why)})
        rows.append({'path':path,'stages':results})
    totals={}
    for j,stage in enumerate(stages):
        totals[stage]={k:sum(r['stages'][j][k] for r in rows if r['stages'][j][k] is not None) for k in ('lines','tokens','expanded_lines')}
        totals[stage]['hits']=sum(sum(r['stages'][j]['rewrites'].values()) for r in rows);totals[stage]['changed_files']=sum(bool(r['stages'][j]['rewrites']) for r in rows)
    return {'totals':totals,'rows':rows,'failures':failures}
if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('--after',type=Path,required=True);a.add_argument('--work',type=Path,required=True);a.add_argument('--stages',default='tail,semicolon,brace');o=a.parse_args()
    r=score(o.after.resolve(),o.work.resolve(),o.stages.split(','));(o.work/'score.json').write_text(json.dumps(r,indent=2)+'\n');print(r['totals']);print('failures:',r['failures'][:2]);raise SystemExit(bool(r['failures']))
