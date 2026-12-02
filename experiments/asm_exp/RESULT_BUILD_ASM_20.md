# RESULT 项 4 — `sa build-asm` 20 个 rosetta 端到端

口径：产品化 CLI `sa build-asm` 发 .s → `as --64` → `ld -static`（项 3 链接形态），与 T2–T5 已验收的独立发射器输出逐字节比对，再比对可执行文件 rc/stdout。不测 LLVM。

SA_BIN=/home/ctyun/sa_all/asm-exp-work/sci/.zig-cache/o/927abdd527dfa225a2bec71b8a524d61/sa；golden=/tmp/asm_emit_t5。

| 语料 | 判定 | CLI emit (ms) | 独立发射器 (ms) | .s 字节一致 | rc | stdout |
| --- | --- | ---: | ---: | --- | ---: | --- |
| demos/rosetta/01_hello_world/main.sa | OK | 408.574 | 9.499 | True | 0 | hello, saasm |
| demos/rosetta/02_mutability/main.sa | OK | 601.304 | 8.403 | True | 0 | 20 |
| demos/rosetta/03_if_else/main.sa | OK | 291.852 | 11.306 | True | 0 | 20 |
| demos/rosetta/04_loop/main.sa | OK | 302.034 | 72.703 | True | 0 | [0,0,0,0] |
| demos/rosetta/100_full_app/main.sa | OK | 299.174 | 5.765 | True | 0 | 12 |
| demos/rosetta/103_labeled_break/main.sa | OK | 220.850 | 182.822 | True | 0 | 12 |
| demos/rosetta/106_cell_interior_mut/main.sa | OK | 569.662 | 16.514 | True | 0 | 30 |
| demos/rosetta/107_refcell_dynamic_borrow/main.sa | OK | 492.977 | 9.912 | True | 0 | 7
9 |
| demos/rosetta/108_atomic_spin_lock/main.sa | OK | 476.878 | 13.776 | True | 0 | 1 |
| demos/rosetta/109_atomic_fetch_add/main.sa | OK | 527.207 | 75.923 | True | 0 | 13 |
| demos/rosetta/111_extern_c_abi/main.sa | OK | 501.735 | 7.830 | True | 0 | 23 |
| demos/rosetta/112_raw_pointer_arithmetic/main.sa | OK | 316.865 | 81.582 | True | 0 | 3 |
| demos/rosetta/113_union_ffi_types/main.sa | OK | 297.583 | 10.071 | True | 0 | 36 |
| demos/rosetta/115_opaque_pointers/main.sa | OK | 708.173 | 6.442 | True | 0 | 0 |
| demos/rosetta/117_inline_assembly/main.sa | OK | 481.330 | 22.548 | True | 0 | 7 |
| demos/rosetta/118_global_mutable_state/main.sa | OK | 576.458 | 11.645 | True | 0 | 5 |
| demos/rosetta/119_simd_intrinsics/main.sa | OK | 514.132 | 10.136 | True | 0 | 4 |
| demos/rosetta/11_tuples/main.sa | OK | 522.733 | 79.162 | True | 0 | (3, 4) |
| demos/rosetta/120_volatile_memory_access/main.sa | OK | 486.847 | 9.352 | True | 0 | 5 |
| demos/rosetta/121_rwlock_reader_writer/main.sa | OK | 305.858 | 16.087 | True | 0 | 3 |

**计数**：{'OK': 20}

**CLI emit 墙钟**：min 220.850 / avg 445.111 / max 708.173 ms（20 个）

**独立发射器基线**：avg 33.074 ms；CLI/基线 ≈ 13.46×
