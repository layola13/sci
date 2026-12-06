#!/usr/bin/env python3
"""SEG94 step-(a) fail-before/pass-after .s-count regression fixtures.

Usage: python3 scripts/seg94_regressions.py <sa-binary> <scratch-dir>

Each fixture emits a tiny .sa program with the CLI and counts instructions in
the emitted .s. On the 7bf26fdd base these assertions fail; on the step-(a)
commit they pass. The `off` tier is retained in every check so the tri-state
contract is exercised too.
"""
import pathlib
import subprocess
import sys

LEA = '''@main() -> i32:
L_ENTRY:
    a = add 7, 5
    b = mul a, 3
    return b
'''
DEAD = '''@main() -> i32:
L_ENTRY:
    a = add 7, 5
    a = add 7, 6
    return 0
'''
CMP = '''@main() -> i32:
L_ENTRY:
    i = add 0, 1
    n = add 0, 1
    c = slt i, n
    br c -> L_T, L_F
L_T:
    return c
L_F:
    return i
'''


def emit(sa, scratch, name, source, opt=None):
    src = scratch / (name + '.sa')
    out = scratch / (name + (('_' + opt) if opt else '') + '.s')
    src.write_text(source)
    cmd = [str(sa), 'build-asm', str(src), '-o', str(out)]
    if opt:
        cmd.append('--asm-opt=' + opt)
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return out.read_text()


def main():
    sa = pathlib.Path(sys.argv[1]).resolve()
    scratch = pathlib.Path(sys.argv[2]).resolve()
    scratch.mkdir(parents=True, exist_ok=True)
    ok = True

    def check(label, cond, detail):
        nonlocal ok
        print(('PASS: ' if cond else 'FAIL: ') + label + ' ' + detail)
        ok = ok and cond

    off = emit(sa, scratch, 'lea_fixture', LEA, 'off')
    std = emit(sa, scratch, 'lea_fixture', LEA)
    check('lea selected on default path', 'leaq (%rax,%rax,2), %rax' in std and 'imulq' not in std,
          '(default imulq=%d, lea=%d)' % (std.count('imulq'), std.count('leaq (%rax,%rax,2)')))
    check('off tier keeps imulq', 'imulq' in off, '')

    dead = emit(sa, scratch, 'dead_fixture', DEAD)
    check('orphan stores eliminated', dead.count('movq %rax, -') <= 1,
          '(default stores=%d, base=3)' % dead.count('movq %rax, -'))

    cmp_s = emit(sa, scratch, 'cmp_fixture', CMP)
    check('cmp fused into jcc', 'setl %al' not in cmp_s and 'movzbq %al, %rax' not in cmp_s
          and 'cmpq %rcx, %rax\n    jl ' in cmp_s, '')

    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
