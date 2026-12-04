#!/usr/bin/env python3
"""Generate the DEF-BUILDEXE-MEM push-chain shape at an arbitrary push count.

Template is taken verbatim from
tests/test_regression_def_buildexe_mem_push1000.sa (Kit's DEF-BUILDEXE-MEM
regression).  For N=1000 this script reproduces that file exactly; larger N
stretches the same single-function unrolled chain.

Usage: gen_push_shape.py N > pushN.sa
"""

import sys

HEADER = """
[MACRO] SLA_ARRAY_FILL_U8 %array_ptr, %value, %length
    call @sa_mem_set(&%array_ptr, %value, %length)
[END_MACRO]
@import "sa_std/vec.sa"
@const SLA_FNPTR_VT___push_n = vtable { call = @sla____push_n }
@const SLA_FNPTR_VT_main = vtable { call = @main }
@sla____push_n(&v: ptr):
L_ENTRY:
""".lstrip("\n")


def push_block(k):
    t = 9 * k
    l = 3 * k
    return f"""    tmp_{t} = {k % 256}
    tmp_{t+1} = tmp_{t} as u8
    tmp_{t+2} = load v+Vec_len as u64
    tmp_{t+3} = load v+Vec_cap as u64
    tmp_{t+4} = ult tmp_{t+2}, tmp_{t+3}
    br tmp_{t+4} -> L_VPUSH_FAST_{l}, L_VPUSH_CALL_{l+1}

L_VPUSH_FAST_{l}:
    !tmp_{t+4}
    tmp_{t+5} = load v+Vec_ptr as ptr
    tmp_{t+6} = mul tmp_{t+2}, 1
    tmp_{t+7} = ptr_add tmp_{t+5}, tmp_{t+6}
    store tmp_{t+7}+0, tmp_{t+1} as u8
    tmp_{t+8} = add tmp_{t+2}, 1
    store v+Vec_len, tmp_{t+8} as u64
    !tmp_{t+8}
    !tmp_{t+7}
    !tmp_{t+6}
    !tmp_{t+5}
    !tmp_{t+2}
    !tmp_{t+3}
    jmp L_VPUSH_DONE_{l+2}

L_VPUSH_CALL_{l+1}:
    !tmp_{t+4}
    !tmp_{t+2}
    !tmp_{t+3}
    EXPAND VEC_PUSH v, tmp_{t+1}, 1
L_VPUSH_DONE_{l+2}:
    !tmp_{t+1}
"""


def tail(n):
    t = 9 * n
    l = 3 * n
    return f"""    !v
    return

@main() -> i32:
L_ENTRY:
    EXPAND VEC_NEW tmp_{t}
    v = tmp_{t}
    tmp_{t+1} = ptr_add v, 0
    call @sla____push_n(&tmp_{t+1})
    !tmp_{t+1}
    tmp_{t+2} = load v+Vec_len as u64
    tmp_{t+3} = {n}
    tmp_{t+4} = ne tmp_{t+2}, tmp_{t+3}
    !tmp_{t+2}
    !tmp_{t+3}
    br tmp_{t+4} -> L_THEN_{l}, L_ELSE_{l+1}

L_THEN_{l}:
    !tmp_{t+4}
    tmp_{t+5} = 1
    tmp_{t+6} = 32
    tmp_{t+7} = shl tmp_{t+5}, tmp_{t+6}
    tmp_{t+8} = ashr tmp_{t+7}, tmp_{t+6}
    !tmp_{t+5}
    !tmp_{t+7}
    !tmp_{t+6}
    EXPAND VEC_FREE v
    return tmp_{t+8}

L_ELSE_{l+1}:
    !tmp_{t+4}
    jmp L_MERGE_{l+2}

L_MERGE_{l+2}:
    tmp_{t+10} = 0
    tmp_{t+11} = 32
    tmp_{t+12} = shl tmp_{t+10}, tmp_{t+11}
    tmp_{t+13} = ashr tmp_{t+12}, tmp_{t+11}
    !tmp_{t+10}
    !tmp_{t+12}
    !tmp_{t+11}
    EXPAND VEC_FREE v
    return tmp_{t+13}

"""


def main():
    n = int(sys.argv[1])
    if n < 1:
        raise SystemExit("N must be >= 1")
    sys.stdout.write(HEADER)
    for k in range(n):
        sys.stdout.write(push_block(k))
    sys.stdout.write(tail(n))


if __name__ == "__main__":
    main()
