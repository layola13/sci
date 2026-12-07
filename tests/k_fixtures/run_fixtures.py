#!/usr/bin/env python3
"""SEG-98 fixture driver. Usage: run_fixtures.py <scratch-out-dir>.

Runs the exact commands quoted in RESULT-SEG98.md for every K fixture and
prints a compact machine-readable summary. All scratch output stays outside
the repository.
"""
import json, os, pathlib, subprocess, sys

TREE = pathlib.Path('/media/vdb/cb-seg98-work/sci')
FIX = TREE / 'tests/k_fixtures'
SA = TREE / 'zig-out/bin/sa'
OUT = pathlib.Path(sys.argv[1]).resolve()
OUT.mkdir(parents=True, exist_ok=True)

env = dict(os.environ)
env.pop('SA_PLUGIN_DEV', None)
env['HOME'] = str(OUT / 'home')
env['TMPDIR'] = str(OUT / 'tmp')
env['SA_STD_DIR'] = str(TREE / 'sa_std')
for d in (env['HOME'], env['TMPDIR']):
    pathlib.Path(d).mkdir(parents=True, exist_ok=True)


def run(cmd, timeout=40):
    try:
        p = subprocess.run(cmd, cwd=TREE, env=env, capture_output=True, timeout=timeout)
        return {'rc': p.returncode, 'out': p.stdout.decode('utf-8', 'replace')[:2000],
                'err': p.stderr.decode('utf-8', 'replace')[:2000]}
    except subprocess.TimeoutExpired as e:
        return {'rc': 'TIMEOUT', 'out': (e.stdout or b'').decode('utf-8', 'replace')[:500],
                'err': (e.stderr or b'').decode('utf-8', 'replace')[:500]}


def exe(path, timeout=5):
    try:
        p = subprocess.run([str(path)], env=env, capture_output=True, timeout=timeout)
        return {'rc': p.returncode, 'out': p.stdout.decode('utf-8', 'replace')[:1000],
                'err': p.stderr.decode('utf-8', 'replace')[:300]}
    except subprocess.TimeoutExpired:
        return {'rc': 'TIMEOUT', 'out': '', 'err': ''}


report = {}
for src in sorted(FIX.glob('*.sa')):
    n = src.stem
    rec = {}
    rec['emit_cmd'] = [str(SA), 'build-asm', str(src), '-o', str(OUT / (n + '.s'))]
    rec['emit'] = run(rec['emit_cmd'])
    rec['asm_link_cmd'] = [str(SA), 'build-asm', '--asm-driver=zigcc', str(src), '-o', str(OUT / (n + '.asm.exe'))]
    rec['asm_link'] = run(rec['asm_link_cmd'])
    if rec['asm_link']['rc'] == 0:
        rec['asm_run'] = exe(OUT / (n + '.asm.exe'))
    rec['llvm_cmd'] = [str(SA), 'build-exe', '--no-incremental', str(src), '-o', str(OUT / (n + '.llvm.exe'))]
    rec['llvm_build'] = run(rec['llvm_cmd'], timeout=60)
    if rec['llvm_build']['rc'] == 0:
        rec['llvm_run'] = exe(OUT / (n + '.llvm.exe'))
    rec['json_asm_cmd'] = [str(SA), '--json', 'build-asm', str(src), '-o', str(OUT / (n + '.j.s'))]
    rec['json_asm'] = run(rec['json_asm_cmd'])
    rec['json_llvm_cmd'] = [str(SA), '--json', 'build-exe', '--no-incremental', str(src),
                            '-o', str(OUT / (n + '.j.exe'))]
    rec['json_llvm'] = run(rec['json_llvm_cmd'], timeout=60)
    report[n] = rec
    print(n, 'emit', rec['emit']['rc'], 'asm', (rec.get('asm_run') or {}).get('rc'),
          'llvm', (rec.get('llvm_run') or {}).get('rc'), flush=True)

(OUT / 'fixture-report.json').write_text(json.dumps(report, indent=2))
print('report:', OUT / 'fixture-report.json')
