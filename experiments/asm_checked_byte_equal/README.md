# Experimental checked scalar byte comparison (Linux x86-64 hosted ASM)

Default **off**, diagnostic opt-in only. An earlier product-body crossover at
`fa56b15b` motivated this experiment. The intent is to retain the loop index
and the loaded left byte in caller-saved registers rather than repeatedly
round-tripping them through the stack. This is not an application change,
a general register allocator, or a claim of improved server performance.

* Enable for the compiler process only: `SCI_ASM_CHECKED_BYTE_EQUAL=1 sa-slim build-asm INPUT.sa --asm-driver=hosted -o OUT`. Leave the variable unset for old ASM; the service process does not use this compiler option.
* Only one complete lowered leaf pattern is accepted, independent of function
  name and compiler-generated label numbers. Recognition requires the complete
  instruction/operand sequence and a bijection of 16 labels and their edges.
  Different widths, checks, exits and additional effects decline. Fallback is
  literally the original bytes. Other replay/streaming optimizations are not
  combined. The observed production activation was only Redis
  `sla__view_eq_vec` and `sla__view__view_eq_vec`, not slanginx.
* Both operands retain separate length checks. The loop issues two single-byte
  reads in original order when both checks succeed. No prefetch, wider load,
  descriptor hoisting, or extra read at the tail. Same unsigned wrapped index
  arithmetic, normal mismatch/empty returns and terminal Linux status paths.
  This experiment is not a license to omit bounds checks in other loops.

## Focused validation

Run the named recognition test with the project's pinned Zig:
`zig test src/emit_x86/checked_byte_equal.zig -lc`.
It treats changed memory widths, a changed bound, increment, label or extra
effect as different programs. For the product check, compile the *same* frozen
SA with the existing hosted SDK and module archive, off and on. Check off
assembly equals the known whole-file baseline. For G3 Redis its SHA-256 is
`784b3605867ddd744384df702ef8e358822302a0677141cd60185a7d4b3ca573`;
opt-in is `489c79b3be780b36e1dcdaeaa69c6f11eed0fb9ead4ba13c0e1501715f754d04`.
For frozen slanginx both sides emit
`6c1eddcf0febbe510799ea4c433f86b1ef8fe75bc59224c3b71f4356021e76bd`.

Replay the direct-call experiment with `python3 -B key_cost.py --work NEW_DIR
--raw REDIS_OFF.s --candidate REDIS_ON.s --llvm DIR_WITH_FOUR_LLVM_OBJECTS
--sdk libsa_std.a --modules libsa_std_asm_modules.a` from this directory.
The harness checks the object and library identities, asserts that exposing the
real function leaves every executable section unchanged, and verifies every
comparison result across 32 ordinary valid offsets/keys, 11 lengths, and six
shapes including aliased backing. Numbers are CPU ns per direct call, not
end-to-end throughput or latency. Linux CPU 1 is used for this experiment.

For project-level checks use `scripts/check_slaredis_hosted_resp.py` in both
serving modes (1/2/default carrier × 1/4 clients), then
`scripts/check_slaredis_hosted_aof.py` in both modes on normal durable data.
The slanginx independent regression is
`scripts/check_slanginx_hosted_http.py` for real 32-byte replies and exact
access logs on persistent and fresh connections. The candidate passed these
controls, but promoting it would additionally require stable matched service
throughput and full-reply p99 against the same-source LLVM product.
