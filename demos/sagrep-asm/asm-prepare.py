"""Expand sagrep's pointer macros for the x86 SA text backend."""
from pathlib import Path
import re


source = Path('sagrep.sa')
macro = re.compile(r'^    EXPAND (AT_BYTE|SET_BYTE|OFFSET_PTR|DISTANCE) (.*)$', re.M)
counter = 0


def expand(match):
    global counter
    op, args = match.groups()
    operands = args.split(', ')
    counter += 1
    temp = f'asm_ptr_macro_{counter}'
    if op == 'AT_BYTE':
        out, base, offset = operands
        lines = [f'{temp} = ptr_add {base}, {offset}', f'{out} = load {temp}+0 as u8', f'!{temp}']
    elif op == 'SET_BYTE':
        base, offset, value = operands
        lines = [f'{temp} = ptr_add {base}, {offset}', f'store {temp}+0, {value} as u8', f'!{temp}']
    elif op == 'OFFSET_PTR':
        out, base, offset = operands
        lines = [f'{out} = ptr_add {base}, {offset}']
    else:
        out, end, base = operands
        lines = [f'{out} = sub {end}, {base}']
    return '\n'.join(f'    {line}' for line in lines)


source.write_text(macro.sub(expand, source.read_text()))
