#!/usr/bin/env python3
"""Evaluate the actual embedded JS policy chunk, not an independently ported model."""
import json,os,subprocess
from pathlib import Path
root=Path(__file__).resolve().parents[2]
chunk='\n'.join(s.lstrip()[2:] for s in (root/'src/emit_js/runtime_policy.zig').read_text().splitlines() if s.lstrip().startswith(chr(92)*2))
env={k:v for k,v in os.environ.items() if not (k.startswith('SA_POLICY_') or k=='SA_AUDIT_FILE')}
for name,extra,read,net,exitcode in [
 ('missing',{},False,False,0),
 ('restricted',{'SA_POLICY_JSON':'{"permissions":{"fs":{"mode":"allow"},"net":{"mode":"deny"}}}'},True,False,0),
 ('trusted',{'SA_POLICY_ALLOW_ALL':'1'},True,True,0),
 ('conflict',{'SA_POLICY_ALLOW_ALL':'1','SA_POLICY_JSON':'{"permissions":{}}'},False,False,2),
]:
 script=chunk+'\nif (__sa_policy_fs("owned.txt",false)!=='+json.dumps(read)+' || __sa_policy_net("127.0.0.1",1234)!=='+json.dumps(net)+') process.exit(1);'
 r=subprocess.run(['node','-e',script],env=env|extra,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 if r.returncode!=exitcode: raise SystemExit(f'{name} expected rc {exitcode}, got {r.returncode}: '+r.stderr.decode())
 print('PASS emitted JS gate '+name)
