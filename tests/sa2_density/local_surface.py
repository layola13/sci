"""Quantify, do not assume, an opportunity for type/let elision on the fixed manifest."""
import json,re,argparse
from collections import Counter
from archive import ROOT,MAN
from metrics import LEX
def code(raw):
    # Use the frozen lexer to keep quotes and comment bodies out of the syntax census;
    # preserve physical lines for unit-of-counting across both block comments and strings.
    out=[]
    for m in LEX.finditer(raw):
        s=m.group()
        if s.startswith(('//','/*','"',"'")):s=''.join('\n' if ch=='\n' else ' ' for ch in s)
        out.append(s)
    return ''.join(out)
def census(raw):
    s=code(raw);c=Counter();ident=r'[A-Za-z_][A-Za-z_0-9]*'
    for line in s.splitlines():
        l=line.strip()
        if re.match(rf'(?:let\s+)?{ident}\s*:\s*[^=]+?\s*=(?!=)',l):c['annotated_local_spelling']+=1
        if re.match(rf'let\s+{ident}\s*=(?!=|>)',l):c['let_plain']+=1
        if re.match(rf'{ident}\s*=(?!=|>)',l):c['already_bare_lhs']+=1
        if re.search(r'\b(?:load|store)\s+.*\bas\s+\w+',l):c['operation_width_load_store_not_local_annotation']+=1
    return c
def run():
    rows=[];totals=Counter()
    for r in MAN['rows']:
        src=r['surface']['path'];c=census((ROOT/src).read_text());rows.append({'path':src,**c});totals.update(c)
    ks=('annotated_local_spelling','let_plain','already_bare_lhs','operation_width_load_store_not_local_annotation')
    return {'totals':{k:totals[k] for k in ks},'rows':rows}
if __name__=='__main__':
    print(json.dumps(run(),indent=2))
