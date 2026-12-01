# RESULT T3 — asm 路独立验收（不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
全流程单次墙钟计时；输出对预期 = 退出码 + stdout 字节逐项相等。
顺序：f64 剩余形态 → 字符串 → rosetta 整数类；T2 已做形态不重做。

| 语料 | 形态 | asm 编译 (ms) | 输出对预期 | 证据 |
| --- | --- | ---: | --- | --- |
| p1_arith | baseline | 57.880 | OK | rc=32 (exp 32) out=b'' (exp b'') |
| p2_if | baseline | 50.089 | OK | rc=11 (exp 11) out=b'' (exp b'') |
| p3_while | baseline | 69.175 | OK | rc=15 (exp 15) out=b'' (exp b'') |
| p4_call | baseline | 56.333 | OK | rc=42 (exp 42) out=b'' (exp b'') |
| p5_print | baseline | 54.694 | OK | rc=42 (exp 42) out=b'OK=42\n' (exp b'OK=42\n') |
| q1_arith | baseline | 76.415 | OK | rc=32 (exp 32) out=b'32\n' (exp b'32\n') |
| q2_while_sum | baseline | 60.137 | OK | rc=186 (exp 186) out=b'5050\n' (exp b'5050\n') |
| q3_call_if | baseline | 78.211 | OK | rc=11 (exp 11) out=b'42\n' (exp b'42\n') |
| std_test | std_test | 48.732 | OK | rc=3 (exp 3) out=b'3\n' (exp b'3\n') |
| t2_atomic_minmax | atomic-minmax | 49.547 | OK | rc=9 (exp 9) out=b'10,3,7,2,9,\n' (exp b'10,3,7,2,9,\n') |
| t2_atomics | atomics | 35.263 | OK | rc=99 (exp 99) out=b'10,10,15,12,8,9,10,7,1,99,0,99,\n' (exp b'10,10,15,12,8,9,10,7,1,99,0,99,\n') |
| t2_br_null | br_null | 47.064 | OK | rc=0 (exp 0) out=b'BN\n' (exp b'BN\n') |
| t2_call_indirect | call-indirect | 50.606 | OK | rc=83 (exp 83) out=b'42,41,\n' (exp b'42,41,\n') |
| t2_fallible | fallible-? | 41.384 | OK | rc=7 (exp 7) out=b'7\n' (exp b'7\n') |
| t2_float | f64-ops | 57.913 | OK | rc=9 (exp 9) out=b'5,1,1,1,1,3,6,\n' (exp b'5,1,1,1,1,3,6,\n') |
| t2_float_edges | float-edges | 65.029 | OK | rc=0 (exp 0) out=b'16777216,16777217,1,1,1,\n' (exp b'16777216,16777217,1,1,1,\n') |
| t2_int_ops | integer-ops | 67.326 | OK | rc=27 (exp 27) out=b'23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n' (exp b'23,18,36,4,12,9,3,6,2,5,10,-10,9,1,0,1,1,0,1,0,1,1,1,27\n') |
| t2_multi_func | multi-function | 58.563 | OK | rc=17 (exp 17) out=b'17\n' (exp b'17\n') |
| t2_nested_loop | nested-loop | 54.029 | OK | rc=60 (exp 60) out=b'60\n' (exp b'60\n') |
| t2_panic | panic | 57.797 | OK | rc=77 (exp 77) out=b'P' (exp b'P') |
| t2_pointer_casts | pointer-casts | 63.859 | OK | rc=14 (exp 14) out=b'8,5,0,-1,4294967295,1,1,\n' (exp b'8,5,0,-1,4294967295,1,1,\n') |
| t2_recursion | recursion | 53.857 | OK | rc=120 (exp 120) out=b'120\n' (exp b'120\n') |
| t2_shifts | right-shifts | 72.498 | OK | rc=36 (exp 36) out=b'25,-4,15,\n' (exp b'25,-4,15,\n') |
| t2_stack_array | stack-array | 71.083 | OK | rc=26 (exp 26) out=b'26\n' (exp b'26\n') |
| t2_width_types | i32-i64-unsigned | 42.605 | OK | rc=7 (exp 7) out=b'-1,4294967295,-1,255,-2,65535,-7,4294967296,\n' (exp b'-1,4294967295,-1,255,-2,65535,-7,4294967296,\n') |
| t3_bitcast_f32 | rosetta-int | 45.467 | OK | rc=0 (exp 0) out=b'402\n' (exp b'402\n') |
| t3_bitcast_int_widths | rosetta-int | 43.004 | OK | rc=0 (exp 0) out=b'343\n' (exp b'343\n') |
| t3_br_null_u64 | rosetta-int | 53.067 | OK | rc=0 (exp 0) out=b'359\n' (exp b'359\n') |
| t3_cstring_macro | rosetta-int | 51.316 | OK | rc=0 (exp 0) out=b'5\n' (exp b'5\n') |
| t3_fence | rosetta-int | 64.453 | OK | rc=0 (exp 0) out=b'363\n' (exp b'363\n') |
| t3_fpext | rosetta-int | 51.479 | OK | rc=0 (exp 0) out=b'345\n' (exp b'345\n') |
| t3_gt_i32 | rosetta-int | 53.355 | OK | rc=0 (exp 0) out=b'393\n' (exp b'393\n') |
| t3_gt_u64 | rosetta-int | 55.190 | OK | rc=0 (exp 0) out=b'389\n' (exp b'389\n') |
| t3_lshr_u32 | rosetta-int | 54.508 | OK | rc=0 (exp 0) out=b'347\n' (exp b'347\n') |
| t3_mem_u32_i32 | rosetta-int | 57.905 | OK | rc=0 (exp 0) out=b'378\n' (exp b'378\n') |
| t3_pow53_exact | rosetta-int | 55.177 | OK | rc=0 (exp 0) out=b'436\n' (exp b'436\n') |
| t3_pow53_plus1 | rosetta-int | 60.802 | OK | rc=0 (exp 0) out=b'437\n' (exp b'437\n') |
| t3_pow53_plus3 | rosetta-int | 64.157 | OK | rc=0 (exp 0) out=b'438\n' (exp b'438\n') |
| t3_rem_unsigned | rosetta-int | 61.093 | OK | rc=0 (exp 0) out=b'388\n' (exp b'388\n') |
| t3_sext | rosetta-int | 72.841 | OK | rc=0 (exp 0) out=b'339\n' (exp b'339\n') |
| t3_sext_i8 | rosetta-int | 57.840 | OK | rc=0 (exp 0) out=b'385\n' (exp b'385\n') |
| t3_shr_signedness | rosetta-int | 56.136 | OK | rc=0 (exp 0) out=b'390\n' (exp b'390\n') |
| t3_sitofp_f32 | rosetta-int | 46.083 | OK | rc=0 (exp 0) out=b'400\n' (exp b'400\n') |
| t3_string_bytes | rosetta-int | 59.022 | OK | rc=0 (exp 0) out=b'4\n' (exp b'4\n') |
| t3_take_field | rosetta-int | 56.258 | OK | rc=0 (exp 0) out=b'362\n' (exp b'362\n') |
| t3_trunc_64 | rosetta-int | 61.484 | OK | rc=0 (exp 0) out=b'397\n' (exp b'397\n') |
| t3_trunc_widths | rosetta-int | 55.188 | OK | rc=0 (exp 0) out=b'396\n' (exp b'396\n') |
| t3_u64_high_bits | rosetta-int | 58.676 | OK | rc=0 (exp 0) out=b'352\n' (exp b'352\n') |
| t3_u64_immediates | rosetta-int | 58.164 | OK | rc=0 (exp 0) out=b'344\n' (exp b'344\n') |
| t3_uitofp | rosetta-int | 70.337 | OK | rc=0 (exp 0) out=b'342\n' (exp b'342\n') |
| t3_uitofp_max | rosetta-int | 64.430 | OK | rc=0 (exp 0) out=b'441\n' (exp b'441\n') |
| t3_unsigned_cmp | rosetta-int | 46.437 | OK | rc=0 (exp 0) out=b'353\n' (exp b'353\n') |
| t3_zext_i16 | rosetta-int | 53.060 | OK | rc=0 (exp 0) out=b'384\n' (exp b'384\n') |
| t3_zext_i8 | rosetta-int | 99.848 | OK | rc=0 (exp 0) out=b'383\n' (exp b'383\n') |

本容器 T2 基线约 34–56 ms/语料（emit 4–7 ms、as/ld 各约 19 ms）；
明显回退视为缺陷。T2 全量结果见 RESULT_T2.md。

范围：rosetta 整数类 336–399、f64 340–380/400–446 全部通过；
字符串 15/311 已过。966/967 依赖 npm 宿主 extern（os_user_info、
ui_username、sa_js_value_release），不是 asm 发射形态缺口，未纳入。
