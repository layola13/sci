# RESULT T5 — 真实语料全扫（asm 路独立验收，不测 LLVM）

口径：`asm_emit`(zig 0.17.1, ReleaseFast) → `as --64` → `ld -static`，
单文件全流程单次墙钟计时（串行执行，避免并发污染计时）；
PASS = 编译链路三段全通；HOST = ld undefined reference（宿主符号 / 库模块缺 `main` 入口）；
GAP/GAP_ASM/GAP_LD = 发射器缺口；BLOCK_E* = GAPS_T4 E 节硬阻塞。
链接成功后另以 2s timeout 试运行，仅记录 run_rc，不参与 PASS 判定（真实语料无预期输出）。

## 分类计数

| 集合 | 总数 | PASS | HOST | GAP | GAP_ASM | GAP_LD | BLOCK_E1 | BLOCK_E2 | BLOCK_E3 | BLOCK_E5 | BLOCK_E6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| sa_std | 285 | 0 | 285 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| rosetta | 1276 | 813 | 463 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| tests | 693 | 17 | 676 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| **合计** | **2254** | **830** | **1424** | **0** | **0** | **0** | **0** | **0** | **0** | **0** | **0** |

HOST 细分（ld undefined reference）：`entry-only` = 库模块仅缺 `main` 入口；
`host-symbol` = 仅宿主/运行时符号；`mixed` = 两者兼有。

| HOST 子类 | 数量 |
| --- | ---: |
| entry-only | 1078 |
| host-symbol | 167 |
| mixed | 179 |

## 逐行结果

### sa_std（285）

| 文件 | 分类 | asm 编译 (ms) | 失败阶段 | 证据 | 特征 |
| --- | --- | ---: | --- | --- | --- |
| sa_std/alloc/growvec.sa | HOST | 12.543 | ld | undefined: main,mmap,sa_mem_copy,munmap,sa_mem_free | - |
| sa_std/alloc/prelude.sa | HOST | 10.873 | ld | undefined: main | - |
| sa_std/alloc/string.sa | HOST | 14.521 | ld | undefined: main | - |
| sa_std/alloc/vec.sa | HOST | 18.753 | ld | undefined: main,sa_mem_set,sa_mem_copy,sa_mem_free,sa_mem_realloc,sa_mem_copy_nonoverlapping | - |
| sa_std/any.sa | HOST | 11.579 | ld | undefined: main | - |
| sa_std/array.sa | HOST | 12.804 | ld | undefined: main | - |
| sa_std/ascii.sa | HOST | 12.596 | ld | undefined: main | - |
| sa_std/binary_heap.sa | HOST | 11.358 | ld | undefined: main | - |
| sa_std/borrow.sa | HOST | 13.606 | ld | undefined: main | - |
| sa_std/btree_map.sa | HOST | 12.424 | ld | undefined: main | - |
| sa_std/btree_set.sa | HOST | 12.766 | ld | undefined: main | - |
| sa_std/char.sa | HOST | 10.876 | ld | undefined: main | - |
| sa_std/cmp.sa | HOST | 14.231 | ld | undefined: main | - |
| sa_std/collections/binary_heap.sa | HOST | 12.518 | ld | undefined: main | - |
| sa_std/collections/btree/btree_map.sa | HOST | 19.265 | ld | undefined: main,sa_mem_copy,sa_mem_set,sa_vec_with_capacity,sa_vec_push | - |
| sa_std/collections/btree/btree_set.sa | HOST | 15.707 | ld | undefined: main,sa_btree_map_new,sa_btree_map_free,sa_btree_map_len,sa_btree_map_is_empty,sa_btree_map_contains_key... | - |
| sa_std/collections/btree_map.sa | HOST | 10.830 | ld | undefined: main | - |
| sa_std/collections/btree_set.sa | HOST | 10.447 | ld | undefined: main | - |
| sa_std/collections/deque/vec_deque.sa | HOST | 23.597 | ld | undefined: main,sa_mem_set | - |
| sa_std/collections/growvec/growvec.sa | HOST | 12.352 | ld | undefined: main | - |
| sa_std/collections/hashmap/hashmap.sa | HOST | 20.344 | ld | undefined: main,sa_mem_set,sa_vec_with_capacity,sa_vec_push | - |
| sa_std/collections/hashmap.sa | HOST | 14.081 | ld | undefined: main | - |
| sa_std/collections/hashset/hashset.sa | HOST | 16.985 | ld | undefined: main,sa_map_new,sa_map_with_capacity,sa_map_reserve,sa_map_try_reserve,sa_map_shrink_to... | - |
| sa_std/collections/hashset.sa | HOST | 11.909 | ld | undefined: main | - |
| sa_std/collections/heap/binary_heap.sa | HOST | 20.499 | ld | undefined: main,sa_mem_set,sa_mem_copy | - |
| sa_std/collections/linked_list.sa | HOST | 18.983 | ld | undefined: main,sa_vec_with_capacity,sa_vec_push | - |
| sa_std/collections/prelude.sa | HOST | 11.444 | ld | undefined: main | - |
| sa_std/collections/vec/vec.sa | HOST | 17.808 | ld | undefined: main | E3-dyn-stack |
| sa_std/collections/vec/vec_runtime_macros.sa | HOST | 11.799 | ld | undefined: main | - |
| sa_std/collections/vec_deque.sa | HOST | 13.855 | ld | undefined: main | - |
| sa_std/convert.sa | HOST | 11.332 | ld | undefined: main | - |
| sa_std/core/arc.sa | HOST | 11.843 | ld | undefined: main | - |
| sa_std/core/ascii.sa | HOST | 15.973 | ld | undefined: main | - |
| sa_std/core/bit.sa | HOST | 10.818 | ld | undefined: main | - |
| sa_std/core/box.sa | HOST | 13.877 | ld | undefined: main | - |
| sa_std/core/cell/arc.sa | HOST | 14.447 | ld | undefined: main | - |
| sa_std/core/cell/cell.sa | HOST | 11.326 | ld | undefined: main | - |
| sa_std/core/cell/rc.sa | HOST | 10.988 | ld | undefined: main | - |
| sa_std/core/cell/refcell.sa | HOST | 13.274 | ld | undefined: main | - |
| sa_std/core/cell/weak.sa | HOST | 14.452 | ld | undefined: main | - |
| sa_std/core/cell.sa | HOST | 14.896 | ld | undefined: main | - |
| sa_std/core/cleanup.sa | HOST | 17.876 | ld | undefined: main | - |
| sa_std/core/control/control.sa | HOST | 12.869 | ld | undefined: main | - |
| sa_std/core/control.sa | HOST | 11.295 | ld | undefined: main | - |
| sa_std/core/derive/derive.sa | HOST | 14.235 | ld | undefined: main | - |
| sa_std/core/derive/dispatch.sa | HOST | 13.111 | ld | undefined: main | - |
| sa_std/core/derive.sa | HOST | 11.041 | ld | undefined: main | - |
| sa_std/core/dispatch.sa | HOST | 14.738 | ld | undefined: main | - |
| sa_std/core/error/error.sa | HOST | 14.055 | ld | undefined: main | - |
| sa_std/core/future/future.sa | HOST | 17.174 | ld | undefined: main | - |
| sa_std/core/future/task.sa | HOST | 13.391 | ld | undefined: main | - |
| sa_std/core/future/waker.sa | HOST | 12.650 | ld | undefined: main | - |
| sa_std/core/future.sa | HOST | 12.067 | ld | undefined: main | - |
| sa_std/core/hash/hasher.sa | HOST | 12.524 | ld | undefined: main | - |
| sa_std/core/hash/probe.sa | HOST | 14.180 | ld | undefined: main | - |
| sa_std/core/hash.sa | HOST | 12.135 | ld | undefined: main | - |
| sa_std/core/iter/iter.sa | HOST | 12.594 | ld | undefined: main | - |
| sa_std/core/iter/loop.sa | HOST | 12.249 | ld | undefined: main | - |
| sa_std/core/iter.sa | HOST | 10.478 | ld | undefined: main | - |
| sa_std/core/loop.sa | HOST | 10.544 | ld | undefined: main | - |
| sa_std/core/marker/marker.sa | HOST | 13.519 | ld | undefined: main | - |
| sa_std/core/marker/phantom_data.sa | HOST | 13.733 | ld | undefined: main | - |
| sa_std/core/marker/prelude.sa | HOST | 11.895 | ld | undefined: main | - |
| sa_std/core/mem.sa | HOST | 11.461 | ld | undefined: main | - |
| sa_std/core/memory/box.sa | HOST | 10.774 | ld | undefined: main | - |
| sa_std/core/memory/cleanup.sa | HOST | 16.100 | ld | undefined: main | - |
| sa_std/core/memory/manually_drop.sa | HOST | 13.097 | ld | undefined: main | - |
| sa_std/core/memory/mem.sa | HOST | 10.907 | ld | undefined: main | - |
| sa_std/core/memory/prelude.sa | HOST | 11.079 | ld | undefined: main | - |
| sa_std/core/memory/raw.sa | HOST | 11.776 | ld | undefined: main,memcpy,realloc | - |
| sa_std/core/num/bit.sa | HOST | 11.612 | ld | undefined: main | - |
| sa_std/core/num/math.sa | HOST | 13.528 | ld | undefined: main | - |
| sa_std/core/num/nonzero.sa | HOST | 13.181 | ld | undefined: main | - |
| sa_std/core/num/num.sa | HOST | 17.330 | ld | undefined: main | - |
| sa_std/core/num/prelude.sa | HOST | 12.580 | ld | undefined: main | - |
| sa_std/core/option/option.sa | HOST | 11.957 | ld | undefined: main | - |
| sa_std/core/option.sa | HOST | 10.635 | ld | undefined: main | - |
| sa_std/core/panic/panic.sa | HOST | 10.401 | ld | undefined: main | - |
| sa_std/core/panic.sa | HOST | 10.946 | ld | undefined: main | - |
| sa_std/core/prelude.sa | HOST | 15.396 | ld | undefined: main | - |
| sa_std/core/ptr/ptr.sa | HOST | 13.351 | ld | undefined: main | - |
| sa_std/core/rc.sa | HOST | 11.399 | ld | undefined: main | - |
| sa_std/core/refcell.sa | HOST | 13.500 | ld | undefined: main | - |
| sa_std/core/result/result.sa | HOST | 10.991 | ld | undefined: main | - |
| sa_std/core/result.sa | HOST | 10.620 | ld | undefined: main | - |
| sa_std/core/rust_core.sa | HOST | 11.553 | ld | undefined: main | - |
| sa_std/core/sa_core.sa | HOST | 10.962 | ld | undefined: main | - |
| sa_std/core/slice/slice.sa | HOST | 12.449 | ld | undefined: main | - |
| sa_std/core/slice/sort.sa | HOST | 14.635 | ld | undefined: main,sa_mem_copy | E3-dyn-stack |
| sa_std/core/slice.sa | HOST | 10.806 | ld | undefined: main | - |
| sa_std/core/task.sa | HOST | 9.961 | ld | undefined: main | - |
| sa_std/core/trait_object.sa | HOST | 11.105 | ld | undefined: main | - |
| sa_std/core/types/any.sa | HOST | 10.422 | ld | undefined: main | E3-dyn-stack |
| sa_std/core/types/array.sa | HOST | 11.313 | ld | undefined: main | - |
| sa_std/core/types/ascii.sa | HOST | 13.686 | ld | undefined: main | - |
| sa_std/core/types/borrow.sa | HOST | 12.375 | ld | undefined: main | - |
| sa_std/core/types/char.sa | HOST | 13.268 | ld | undefined: main | - |
| sa_std/core/types/cmp.sa | HOST | 14.256 | ld | undefined: main | - |
| sa_std/core/types/convert.sa | HOST | 11.552 | ld | undefined: main | - |
| sa_std/core/types/cow.sa | HOST | 12.018 | ld | undefined: main | - |
| sa_std/core/types/default.sa | HOST | 11.247 | ld | undefined: main | - |
| sa_std/core/types/ops.sa | HOST | 11.896 | ld | undefined: main | - |
| sa_std/core/types/pin.sa | HOST | 13.059 | ld | undefined: main | - |
| sa_std/core/types/trait_object.sa | HOST | 10.686 | ld | undefined: main | - |
| sa_std/core/waker.sa | HOST | 10.489 | ld | undefined: main | - |
| sa_std/core/weak.sa | HOST | 13.843 | ld | undefined: main | - |
| sa_std/cow.sa | HOST | 12.364 | ld | undefined: main | - |
| sa_std/crypto/prelude.sa | HOST | 12.361 | ld | undefined: main | - |
| sa_std/cstring.sa | HOST | 11.953 | ld | undefined: main | - |
| sa_std/db/prelude.sa | HOST | 14.874 | ld | undefined: main | - |
| sa_std/db/storage/plugin_sqlite.sa | HOST | 11.884 | ld | undefined: main | - |
| sa_std/default.sa | HOST | 13.685 | ld | undefined: main | - |
| sa_std/dtls.sa | HOST | 17.111 | ld | undefined: main | - |
| sa_std/duration.sa | HOST | 12.175 | ld | undefined: main | - |
| sa_std/encoding/json.sa | HOST | 10.737 | ld | undefined: main | - |
| sa_std/encoding/prelude.sa | HOST | 13.505 | ld | undefined: main | - |
| sa_std/env.sa | HOST | 10.195 | ld | undefined: main | - |
| sa_std/error.sa | HOST | 19.262 | ld | undefined: main | - |
| sa_std/ffi/cstring.sa | HOST | 12.346 | ld | undefined: main | - |
| sa_std/ffi/prelude.sa | HOST | 14.446 | ld | undefined: main | - |
| sa_std/ffi.sa | HOST | 13.397 | ld | undefined: main | E3-dyn-stack |
| sa_std/fmt/debug/prelude.sa | HOST | 11.931 | ld | undefined: main | - |
| sa_std/fmt/display/prelude.sa | HOST | 10.594 | ld | undefined: main | - |
| sa_std/fmt/format/format.sa | HOST | 11.428 | ld | undefined: main | - |
| sa_std/fmt/format/prelude.sa | HOST | 11.333 | ld | undefined: main | - |
| sa_std/fmt/format/string_format.sa | HOST | 11.569 | ld | undefined: main | - |
| sa_std/fmt/prelude.sa | HOST | 10.838 | ld | undefined: main | - |
| sa_std/fmt.sa | HOST | 13.207 | ld | undefined: main | - |
| sa_std/fs.sa | HOST | 16.093 | ld | undefined: main | - |
| sa_std/future.sa | HOST | 12.279 | ld | undefined: main | - |
| sa_std/growvec.sa | HOST | 11.726 | ld | undefined: main | - |
| sa_std/hash.sa | HOST | 12.121 | ld | undefined: main | - |
| sa_std/hashmap.sa | HOST | 14.548 | ld | undefined: main | - |
| sa_std/hashset.sa | HOST | 17.794 | ld | undefined: main | - |
| sa_std/http/client/plugin_http_async.sa | HOST | 14.716 | ld | undefined: main | - |
| sa_std/http/http2.sa | HOST | 14.065 | ld | undefined: main | - |
| sa_std/http/prelude.sa | HOST | 14.302 | ld | undefined: main | - |
| sa_std/http/server/plugin_http_server.sa | HOST | 12.807 | ld | undefined: main | - |
| sa_std/http2.sa | HOST | 21.079 | ld | undefined: main | - |
| sa_std/instant.sa | HOST | 10.396 | ld | undefined: main | - |
| sa_std/io/buf_reader.sa | HOST | 11.922 | ld | undefined: main | - |
| sa_std/io/buf_writer.sa | HOST | 12.099 | ld | undefined: main | - |
| sa_std/io/buffer/buf_reader.sa | HOST | 15.463 | ld | undefined: main | - |
| sa_std/io/buffer/buf_writer.sa | HOST | 12.058 | ld | undefined: main | - |
| sa_std/io/buffer/bufio.sa | HOST | 10.418 | ld | undefined: main | - |
| sa_std/io/buffer/cursor.sa | HOST | 12.509 | ld | undefined: main | - |
| sa_std/io/buffer/prelude.sa | HOST | 12.260 | ld | undefined: main | - |
| sa_std/io/bufio.sa | HOST | 11.382 | ld | undefined: main | - |
| sa_std/io/file/fs.sa | HOST | 12.600 | ld | undefined: main | - |
| sa_std/io/file/path.sa | HOST | 13.495 | ld | undefined: main | - |
| sa_std/io/file/prelude.sa | HOST | 15.014 | ld | undefined: main | - |
| sa_std/io/handle.sa | HOST | 13.577 | ld | undefined: main | - |
| sa_std/io/prelude.sa | HOST | 13.027 | ld | undefined: main | - |
| sa_std/io/print/prelude.sa | HOST | 13.009 | ld | undefined: main | - |
| sa_std/io/print/print.sa | HOST | 12.151 | ld | undefined: main | - |
| sa_std/io/print.sa | HOST | 13.846 | ld | undefined: main | - |
| sa_std/io/stdin/prelude.sa | HOST | 12.899 | ld | undefined: main | - |
| sa_std/io/stdin/stdin.sa | HOST | 11.306 | ld | undefined: main | - |
| sa_std/io/stdout/prelude.sa | HOST | 28.064 | ld | undefined: main | - |
| sa_std/io/stdout/stdout.sa | HOST | 12.465 | ld | undefined: main | - |
| sa_std/io.sa | HOST | 11.885 | ld | undefined: main | - |
| sa_std/iter.sa | HOST | 11.693 | ld | undefined: main | - |
| sa_std/join_handle.sa | HOST | 14.410 | ld | undefined: main | - |
| sa_std/libsa_async.sa | HOST | 12.817 | ld | undefined: main | - |
| sa_std/m_async.sa | HOST | 11.078 | ld | undefined: main | - |
| sa_std/manually_drop.sa | HOST | 11.465 | ld | undefined: main | - |
| sa_std/marker/phantom_data.sa | HOST | 14.103 | ld | undefined: main | - |
| sa_std/marker/prelude.sa | HOST | 11.530 | ld | undefined: main | - |
| sa_std/marker.sa | HOST | 12.598 | ld | undefined: main | - |
| sa_std/math.sa | HOST | 10.662 | ld | undefined: main | - |
| sa_std/mem/manually_drop.sa | HOST | 12.153 | ld | undefined: main | - |
| sa_std/mem/prelude.sa | HOST | 11.162 | ld | undefined: main | - |
| sa_std/mem.sa | HOST | 12.303 | ld | undefined: main | - |
| sa_std/net/dtls.sa | HOST | 12.024 | ld | undefined: main | - |
| sa_std/net/netx.sa | HOST | 15.635 | ld | undefined: main | E3-dyn-stack |
| sa_std/net/prelude.sa | HOST | 11.891 | ld | undefined: main | - |
| sa_std/net/quic.sa | HOST | 13.499 | ld | undefined: main | - |
| sa_std/net/socket/net.sa | HOST | 13.607 | ld | undefined: main | E3-dyn-stack |
| sa_std/net/tls_client.sa | HOST | 10.853 | ld | undefined: main | - |
| sa_std/net/tls_server.sa | HOST | 11.743 | ld | undefined: main | - |
| sa_std/net/ws_client.sa | HOST | 11.088 | ld | undefined: main | - |
| sa_std/net.sa | HOST | 11.709 | ld | undefined: main | - |
| sa_std/netx.sa | HOST | 10.842 | ld | undefined: main | - |
| sa_std/nonzero.sa | HOST | 12.379 | ld | undefined: main | - |
| sa_std/num/nonzero.sa | HOST | 12.104 | ld | undefined: main | - |
| sa_std/num/prelude.sa | HOST | 12.359 | ld | undefined: main | - |
| sa_std/num.sa | HOST | 14.035 | ld | undefined: main | - |
| sa_std/ops.sa | HOST | 11.684 | ld | undefined: main | - |
| sa_std/option.sa | HOST | 13.424 | ld | undefined: main | - |
| sa_std/os/env.sa | HOST | 11.497 | ld | undefined: main | - |
| sa_std/os/fd.sa | HOST | 12.282 | ld | undefined: main | - |
| sa_std/os/prelude.sa | HOST | 11.921 | ld | undefined: main | - |
| sa_std/os/process.sa | HOST | 14.840 | ld | undefined: main | E3-dyn-stack |
| sa_std/os/term.sa | HOST | 14.928 | ld | undefined: main | - |
| sa_std/os/unix_ffi.sa | HOST | 12.870 | ld | undefined: main | - |
| sa_std/panic.sa | HOST | 19.034 | ld | undefined: main | - |
| sa_std/path.sa | HOST | 12.611 | ld | undefined: main | - |
| sa_std/phantom_data.sa | HOST | 11.741 | ld | undefined: main | - |
| sa_std/pin.sa | HOST | 11.391 | ld | undefined: main | - |
| sa_std/plugin_async.sa | HOST | 11.622 | ld | undefined: main | - |
| sa_std/plugin_http_async.sa | HOST | 14.288 | ld | undefined: main | - |
| sa_std/plugin_http_server.sa | HOST | 14.622 | ld | undefined: main | - |
| sa_std/plugin_sqlite.sa | HOST | 12.368 | ld | undefined: main | - |
| sa_std/prelude.sa | HOST | 12.910 | ld | undefined: main | - |
| sa_std/process.sa | HOST | 18.249 | ld | undefined: main | - |
| sa_std/ptr.sa | HOST | 11.724 | ld | undefined: main | - |
| sa_std/quic.sa | HOST | 13.735 | ld | undefined: main | - |
| sa_std/result.sa | HOST | 11.772 | ld | undefined: main | - |
| sa_std/rust_core.sa | HOST | 10.940 | ld | undefined: main | - |
| sa_std/sort.sa | HOST | 24.800 | ld | undefined: main | - |
| sa_std/string/builder/str_from_const.sa | HOST | 11.287 | ld | undefined: main | - |
| sa_std/string/builder/string_format.sa | HOST | 13.862 | ld | undefined: main | - |
| sa_std/string/string/cstring.sa | HOST | 14.544 | ld | undefined: main | - |
| sa_std/string/string/string.sa | HOST | 15.001 | ld | undefined: main | - |
| sa_std/string/ts/ts_string.sa | HOST | 20.538 | ld | undefined: main,sa_string_index_of,ts_arr_push_word,sa_str_trim_ascii_end_len,sa_str_trim_ascii_start_index,sa_fmt_i64_into... | - |
| sa_std/string/ts/ts_unicode.sa | HOST | 11.787 | ld | undefined: main | - |
| sa_std/string/utf8/ascii.sa | HOST | 11.002 | ld | undefined: main | - |
| sa_std/string/utf8/char.sa | HOST | 12.703 | ld | undefined: main | - |
| sa_std/string.sa | HOST | 16.962 | ld | undefined: main | - |
| sa_std/string_format.sa | HOST | 12.400 | ld | undefined: main | - |
| sa_std/sync/atomic/atomic.sa | HOST | 15.771 | ld | undefined: main | - |
| sa_std/sync/atomic.sa | HOST | 10.734 | ld | undefined: main | - |
| sa_std/sync/barrier.sa | HOST | 12.402 | ld | undefined: main,sa_time_sleep_ns | - |
| sa_std/sync/condvar.sa | HOST | 13.646 | ld | undefined: main,sa_time_sleep_ns,__mutex_lock_spin,sa_time_instant_ns | - |
| sa_std/sync/mpsc.sa | HOST | 15.749 | ld | undefined: main,sa_time_instant_ns,sa_time_sleep_ns | - |
| sa_std/sync/mpsc_list.sa | HOST | 12.864 | ld | undefined: main,sa_linked_list_try_pop_front,sa_time_instant_ns,sa_time_sleep_ns | - |
| sa_std/sync/mutex/mutex.sa | HOST | 13.345 | ld | undefined: main,sa_time_sleep_ns,sa_time_instant_ns | - |
| sa_std/sync/mutex.sa | HOST | 16.214 | ld | undefined: main | - |
| sa_std/sync/once/once.sa | HOST | 11.955 | ld | undefined: main,sa_time_sleep_ns | - |
| sa_std/sync/once.sa | HOST | 14.229 | ld | undefined: main | - |
| sa_std/sync/poison.sa | HOST | 17.484 | ld | undefined: main | - |
| sa_std/sync/prelude.sa | HOST | 12.787 | ld | undefined: main | - |
| sa_std/sync/rwlock/rwlock.sa | HOST | 15.207 | ld | undefined: main,sa_time_sleep_ns | - |
| sa_std/sync/rwlock.sa | HOST | 12.404 | ld | undefined: main | - |
| sa_std/task/future.sa | HOST | 12.734 | ld | undefined: main | - |
| sa_std/task/join/join_handle.sa | HOST | 14.147 | ld | undefined: main | - |
| sa_std/task/libsa_async.sa | HOST | 14.050 | ld | undefined: main | - |
| sa_std/task/m_async.sa | HOST | 10.425 | ld | undefined: main | - |
| sa_std/task/plugin_async.sa | HOST | 11.840 | ld | undefined: main | - |
| sa_std/task/prelude.sa | HOST | 16.230 | ld | undefined: main | - |
| sa_std/task/spawn/thread.sa | HOST | 19.975 | ld | undefined: main | - |
| sa_std/task/spawn/thread_local.sa | HOST | 12.813 | ld | undefined: main | - |
| sa_std/task/task.sa | HOST | 10.629 | ld | undefined: main | - |
| sa_std/task.sa | HOST | 13.164 | ld | undefined: main | - |
| sa_std/term.sa | HOST | 12.814 | ld | undefined: main | - |
| sa_std/testing/mock_io.sa | HOST | 16.024 | ld | undefined: main | - |
| sa_std/testing/prelude.sa | HOST | 10.664 | ld | undefined: main | - |
| sa_std/text/prelude.sa | HOST | 14.059 | ld | undefined: main | - |
| sa_std/text/regex.sa | HOST | 14.450 | ld | undefined: main | - |
| sa_std/thread/join_handle.sa | HOST | 13.218 | ld | undefined: main | - |
| sa_std/thread/prelude.sa | HOST | 13.495 | ld | undefined: main | - |
| sa_std/thread.sa | HOST | 14.087 | ld | undefined: main | - |
| sa_std/thread_local.sa | HOST | 13.394 | ld | undefined: main | - |
| sa_std/time/duration.sa | HOST | 14.423 | ld | undefined: main | - |
| sa_std/time/instant.sa | HOST | 13.751 | ld | undefined: main | - |
| sa_std/time/prelude.sa | HOST | 11.754 | ld | undefined: main | - |
| sa_std/time/time.sa | HOST | 13.452 | ld | undefined: main | - |
| sa_std/time.sa | HOST | 17.402 | ld | undefined: main | - |
| sa_std/tls_client.sa | HOST | 15.013 | ld | undefined: main | - |
| sa_std/tls_server.sa | HOST | 13.094 | ld | undefined: main | - |
| sa_std/tree_sitter/prelude.sa | HOST | 13.017 | ld | undefined: main | - |
| sa_std/tree_sitter/ts_array.sa | HOST | 18.723 | ld | undefined: main | - |
| sa_std/tree_sitter/ts_host.sa | HOST | 17.049 | ld | undefined: main,sa_host_is_bun | - |
| sa_std/tree_sitter/ts_jsval.sa | HOST | 19.451 | ld | undefined: main,ts_str_equals | - |
| sa_std/tree_sitter/ts_jsx.sa | HOST | 10.925 | ld | undefined: main | - |
| sa_std/tree_sitter/ts_math.sa | HOST | 14.392 | ld | undefined: main | - |
| sa_std/tree_sitter/ts_num.sa | HOST | 14.863 | ld | undefined: main | - |
| sa_std/tree_sitter/ts_object.sa | HOST | 13.618 | ld | undefined: main,ts_str_equals | - |
| sa_std/tree_sitter/ts_promise.sa | HOST | 11.895 | ld | undefined: main | - |
| sa_std/tree_sitter/ts_string.sa | HOST | 18.205 | ld | undefined: main,sa_string_index_of,ts_arr_push_word,sa_str_trim_ascii_end_len,sa_str_trim_ascii_start_index,sa_fmt_i64_into... | - |
| sa_std/tree_sitter/ts_unicode.sa | HOST | 12.524 | ld | undefined: main,sa_unicode_normalize | - |
| sa_std/ts_array.sa | HOST | 11.786 | ld | undefined: main | - |
| sa_std/ts_host.sa | HOST | 11.076 | ld | undefined: main | - |
| sa_std/ts_jsval.sa | HOST | 14.043 | ld | undefined: main | - |
| sa_std/ts_jsx.sa | HOST | 15.228 | ld | undefined: main | - |
| sa_std/ts_math.sa | HOST | 13.356 | ld | undefined: main | - |
| sa_std/ts_num.sa | HOST | 13.028 | ld | undefined: main | - |
| sa_std/ts_object.sa | HOST | 18.180 | ld | undefined: main | - |
| sa_std/ts_promise.sa | HOST | 13.537 | ld | undefined: main | - |
| sa_std/ts_string.sa | HOST | 13.830 | ld | undefined: main | - |
| sa_std/ts_unicode.sa | HOST | 14.628 | ld | undefined: main | - |
| sa_std/vec.sa | HOST | 15.407 | ld | undefined: main | - |
| sa_std/vec_deque.sa | HOST | 16.665 | ld | undefined: main | - |
| sa_std/vec_runtime_macros.sa | HOST | 12.537 | ld | undefined: main | - |
| sa_std/ws_client.sa | HOST | 12.131 | ld | undefined: main | - |

### rosetta（1276）

| 文件 | 分类 | asm 编译 (ms) | 失败阶段 | 证据 | 特征 |
| --- | --- | ---: | --- | --- | --- |
| demos/rosetta/01_hello_world/main.sa | PASS | 10.656 | link-ok | run_rc=0 | - |
| demos/rosetta/02_mutability/main.sa | PASS | 12.476 | link-ok | run_rc=0 | - |
| demos/rosetta/03_if_else/main.sa | PASS | 12.296 | link-ok | run_rc=0 | - |
| demos/rosetta/04_loop/main.sa | PASS | 12.521 | link-ok | run_rc=0 | - |
| demos/rosetta/05_struct/main.sa | PASS | 16.822 | link-ok | run_rc=1 | - |
| demos/rosetta/06_enum_and_match/main.sa | PASS | 13.243 | link-ok | run_rc=106 | - |
| demos/rosetta/07_trait_vtable/main.sa | PASS | 12.843 | link-ok | run_rc=-11 | - |
| demos/rosetta/08_closures/main.sa | PASS | 12.128 | link-ok | run_rc=1 | - |
| demos/rosetta/09_async_await/main.sa | PASS | 12.245 | link-ok | run_rc=1 | - |
| demos/rosetta/100_full_app/main.sa | PASS | 13.211 | link-ok | run_rc=0 | - |
| demos/rosetta/101_custom_drop/main.sa | PASS | 11.855 | link-ok | run_rc=1 | - |
| demos/rosetta/102_raii_guard/main.sa | PASS | 12.208 | link-ok | run_rc=1 | - |
| demos/rosetta/103_labeled_break/main.sa | PASS | 14.568 | link-ok | run_rc=0 | - |
| demos/rosetta/104_if_let_chains/main.sa | PASS | 11.678 | link-ok | run_rc=1 | - |
| demos/rosetta/105_let_else/main.sa | PASS | 15.451 | link-ok | run_rc=1 | - |
| demos/rosetta/106_cell_interior_mut/main.sa | PASS | 10.968 | link-ok | run_rc=0 | - |
| demos/rosetta/107_refcell_dynamic_borrow/main.sa | PASS | 12.610 | link-ok | run_rc=0 | - |
| demos/rosetta/108_atomic_spin_lock/main.sa | PASS | 15.659 | link-ok | run_rc=0 | - |
| demos/rosetta/109_atomic_fetch_add/main.sa | PASS | 11.601 | link-ok | run_rc=0 | - |
| demos/rosetta/10_generics_monomorph/main.sa | PASS | 12.322 | link-ok | run_rc=1 | - |
| demos/rosetta/110_trait_super_vtable/main.sa | PASS | 12.843 | link-ok | run_rc=-11 | - |
| demos/rosetta/111_extern_c_abi/main.sa | PASS | 11.932 | link-ok | run_rc=0 | - |
| demos/rosetta/112_raw_pointer_arithmetic/main.sa | PASS | 13.351 | link-ok | run_rc=0 | - |
| demos/rosetta/113_union_ffi_types/main.sa | PASS | 13.397 | link-ok | run_rc=0 | - |
| demos/rosetta/114_callback_from_c/main.sa | PASS | 10.932 | link-ok | run_rc=-11 | - |
| demos/rosetta/115_opaque_pointers/main.sa | PASS | 11.591 | link-ok | run_rc=0 | - |
| demos/rosetta/116_va_list_variadic/main.sa | PASS | 12.703 | link-ok | run_rc=-11 | - |
| demos/rosetta/117_inline_assembly/main.sa | PASS | 11.529 | link-ok | run_rc=0 | - |
| demos/rosetta/118_global_mutable_state/main.sa | PASS | 14.173 | link-ok | run_rc=0 | - |
| demos/rosetta/119_simd_intrinsics/main.sa | PASS | 14.262 | link-ok | run_rc=0 | - |
| demos/rosetta/11_tuples/main.sa | PASS | 12.919 | link-ok | run_rc=0 | - |
| demos/rosetta/120_volatile_memory_access/main.sa | PASS | 10.551 | link-ok | run_rc=0 | - |
| demos/rosetta/121_rwlock_reader_writer/main.sa | PASS | 10.951 | link-ok | run_rc=0 | - |
| demos/rosetta/122_condvar_wait_notify/main.sa | PASS | 11.416 | link-ok | run_rc=0 | - |
| demos/rosetta/123_barrier_sync/main.sa | PASS | 12.584 | link-ok | run_rc=0 | - |
| demos/rosetta/124_thread_local_storage/main.sa | PASS | 13.769 | link-ok | run_rc=0 | - |
| demos/rosetta/125_once_cell_lazy/main.sa | PASS | 15.232 | link-ok | run_rc=0 | - |
| demos/rosetta/126_mpmc_channel/main.sa | PASS | 12.876 | link-ok | run_rc=1 | - |
| demos/rosetta/127_hazard_pointers/main.sa | PASS | 14.295 | link-ok | run_rc=0 | - |
| demos/rosetta/128_rcu_read_copy_update/main.sa | PASS | 12.869 | link-ok | run_rc=0 | - |
| demos/rosetta/129_seqlock_optimistic/main.sa | PASS | 13.595 | link-ok | run_rc=0 | - |
| demos/rosetta/12_destructuring/main.sa | PASS | 13.565 | link-ok | run_rc=0 | - |
| demos/rosetta/130_park_unpark_thread/main.sa | PASS | 12.910 | link-ok | run_rc=0 | - |
| demos/rosetta/131_waker_vtable_mechanics/main.sa | PASS | 12.590 | link-ok | run_rc=-11 | - |
| demos/rosetta/132_pinning_and_unpin/main.sa | PASS | 10.446 | link-ok | run_rc=1 | - |
| demos/rosetta/133_select_macro_race/main.sa | PASS | 11.917 | link-ok | run_rc=-11 | - |
| demos/rosetta/134_join_all_futures/main.sa | PASS | 14.794 | link-ok | run_rc=-11 | - |
| demos/rosetta/135_async_streams/main.sa | PASS | 14.805 | link-ok | run_rc=-11 | - |
| demos/rosetta/136_executor_task_queue/main.sa | PASS | 15.813 | link-ok | run_rc=-11 | - |
| demos/rosetta/137_io_uring_submission/main.sa | PASS | 16.917 | link-ok | run_rc=0 | - |
| demos/rosetta/138_epoll_kqueue_event/main.sa | PASS | 11.749 | link-ok | run_rc=0 | - |
| demos/rosetta/139_cancellation_safety/main.sa | PASS | 11.690 | link-ok | run_rc=0 | - |
| demos/rosetta/13_array_sum/main.sa | PASS | 12.792 | link-ok | run_rc=0 | - |
| demos/rosetta/140_yield_now_suspend/main.sa | PASS | 13.848 | link-ok | run_rc=-11 | - |
| demos/rosetta/141_dynamically_sized_types/main.sa | PASS | 11.505 | link-ok | run_rc=1 | - |
| demos/rosetta/142_zero_sized_types/main.sa | PASS | 12.651 | link-ok | run_rc=0 | - |
| demos/rosetta/143_never_type_diverge/main.sa | PASS | 21.749 | link-ok | run_rc=0 | - |
| demos/rosetta/144_phantom_data_marker/main.sa | PASS | 11.817 | link-ok | run_rc=0 | - |
| demos/rosetta/145_opaque_type_alias/main.sa | PASS | 13.607 | link-ok | run_rc=0 | - |
| demos/rosetta/146_never_type_fallback/main.sa | PASS | 11.449 | link-ok | run_rc=7 | - |
| demos/rosetta/147_custom_dst_pointers/main.sa | PASS | 14.068 | link-ok | run_rc=1 | - |
| demos/rosetta/148_transparent_repr/main.sa | PASS | 11.539 | link-ok | run_rc=0 | - |
| demos/rosetta/149_packed_repr/main.sa | PASS | 20.993 | link-ok | run_rc=0 | - |
| demos/rosetta/14_slice_window/main.sa | PASS | 13.084 | link-ok | run_rc=1 | - |
| demos/rosetta/150_c_repr_alignment/main.sa | PASS | 11.292 | link-ok | run_rc=0 | - |
| demos/rosetta/151_global_alloc_trait/main.sa | PASS | 13.095 | link-ok | run_rc=0 | - |
| demos/rosetta/152_memory_layout_struct/main.sa | PASS | 11.938 | link-ok | run_rc=0 | - |
| demos/rosetta/153_box_into_raw/main.sa | PASS | 12.203 | link-ok | run_rc=1 | - |
| demos/rosetta/154_box_from_raw/main.sa | PASS | 12.751 | link-ok | run_rc=1 | - |
| demos/rosetta/155_arena_allocator_bump/main.sa | PASS | 10.526 | link-ok | run_rc=0 | - |
| demos/rosetta/156_slab_allocator_freelist/main.sa | PASS | 15.626 | link-ok | run_rc=0 | - |
| demos/rosetta/157_aligned_alloc_simd/main.sa | PASS | 13.427 | link-ok | run_rc=0 | - |
| demos/rosetta/158_custom_dst_alloc/main.sa | PASS | 15.414 | link-ok | run_rc=1 | - |
| demos/rosetta/159_mem_forget_leak/main.sa | PASS | 15.460 | link-ok | run_rc=0 | - |
| demos/rosetta/15_string_bytes/main.sa | PASS | 13.623 | link-ok | run_rc=0 | - |
| demos/rosetta/160_manually_drop_union/main.sa | PASS | 11.346 | link-ok | run_rc=0 | - |
| demos/rosetta/161_generic_associated_types/main.sa | PASS | 12.925 | link-ok | run_rc=1 | - |
| demos/rosetta/162_auto_traits_send_sync/main.sa | PASS | 13.151 | link-ok | run_rc=0 | - |
| demos/rosetta/163_object_safety_rules/main.sa | PASS | 12.103 | link-ok | run_rc=0 | - |
| demos/rosetta/164_trait_upcasting/main.sa | PASS | 12.848 | link-ok | run_rc=-11 | - |
| demos/rosetta/165_blanket_impl_resolution/main.sa | PASS | 10.442 | link-ok | run_rc=0 | - |
| demos/rosetta/166_specialization_fallback/main.sa | PASS | 12.716 | link-ok | run_rc=1 | - |
| demos/rosetta/167_const_generics_expansion/main.sa | PASS | 14.658 | link-ok | run_rc=0 | - |
| demos/rosetta/168_type_alias_impl_trait/main.sa | PASS | 12.018 | link-ok | run_rc=0 | - |
| demos/rosetta/169_negative_impls/main.sa | PASS | 15.947 | link-ok | run_rc=0 | - |
| demos/rosetta/16_methods/main.sa | PASS | 13.539 | link-ok | run_rc=1 | - |
| demos/rosetta/170_marker_traits/main.sa | PASS | 14.502 | link-ok | run_rc=0 | - |
| demos/rosetta/171_anyhow_dynamic_error/main.sa | PASS | 12.060 | link-ok | run_rc=-11 | - |
| demos/rosetta/172_eyre_color_eyre/main.sa | PASS | 14.296 | link-ok | run_rc=0 | - |
| demos/rosetta/173_catch_unwind_panic/main.sa | PASS | 11.080 | link-ok | run_rc=0 | - |
| demos/rosetta/174_backtrace_capture/main.sa | PASS | 10.188 | link-ok | run_rc=1 | - |
| demos/rosetta/175_thiserror_macro_derive/main.sa | PASS | 13.654 | link-ok | run_rc=1 | - |
| demos/rosetta/176_result_flattening/main.sa | PASS | 16.347 | link-ok | run_rc=48 | - |
| demos/rosetta/177_unwrap_unwrap_err/main.sa | PASS | 13.108 | link-ok | run_rc=1 | - |
| demos/rosetta/178_panic_hook_override/main.sa | PASS | 11.877 | link-ok | run_rc=1 | - |
| demos/rosetta/179_assert_macro_expansion/main.sa | PASS | 14.374 | link-ok | run_rc=0 | - |
| demos/rosetta/17_associated_fn/main.sa | PASS | 10.502 | link-ok | run_rc=1 | - |
| demos/rosetta/180_try_trait_v2/main.sa | PASS | 11.586 | link-ok | run_rc=48 | - |
| demos/rosetta/181_file_descriptor_raii/main.sa | HOST | 12.669 | ld | undefined: fd_open,fd_read,fd_close | - |
| demos/rosetta/182_mmap_memory_mapping/main.sa | HOST | 13.466 | ld | undefined: mmap,fd_open,munmap,fd_close | - |
| demos/rosetta/183_signal_handling_setup/main.sa | HOST | 11.605 | ld | undefined: signal | - |
| demos/rosetta/184_pthread_spawn_join/main.sa | HOST | 12.135 | ld | undefined: pthread_spawn,sa_pthread_join,pthread_drop | - |
| demos/rosetta/185_dynamic_lib_dlopen/main.sa | HOST | 13.983 | ld | undefined: dlopen,dlsym,dlclose | - |
| demos/rosetta/186_sqlite_c_api_binding/main.sa | HOST | 14.581 | ld | undefined: sqlite3_prepare,sqlite3_step,sqlite3_finalize | - |
| demos/rosetta/187_opengl_context_swap/main.sa | PASS | 13.517 | link-ok | run_rc=1 | - |
| demos/rosetta/188_websocket_frame_parse/main.sa | PASS | 13.179 | link-ok | run_rc=-11 | - |
| demos/rosetta/189_protobuf_varint_decode/main.sa | PASS | 14.840 | link-ok | run_rc=0 | - |
| demos/rosetta/18_option_map/main.sa | PASS | 13.835 | link-ok | run_rc=0 | - |
| demos/rosetta/190_base64_encode_simd/main.sa | PASS | 14.349 | link-ok | run_rc=1 | - |
| demos/rosetta/191_macro_rules_ast_emit/main.sa | PASS | 15.771 | link-ok | run_rc=1 | - |
| demos/rosetta/192_proc_macro_derive_ast/main.sa | PASS | 17.032 | link-ok | run_rc=1 | - |
| demos/rosetta/193_attribute_macro_rewrite/main.sa | PASS | 15.341 | link-ok | run_rc=1 | - |
| demos/rosetta/194_cfg_conditional_compilation/main.sa | PASS | 16.086 | link-ok | run_rc=0 | - |
| demos/rosetta/195_build_script_codegen/main.sa | PASS | 15.790 | link-ok | run_rc=0 | - |
| demos/rosetta/196_lto_link_time_opt/main.sa | PASS | 12.576 | link-ok | run_rc=0 | - |
| demos/rosetta/197_profile_guided_opt/main.sa | PASS | 11.448 | link-ok | run_rc=0 | - |
| demos/rosetta/198_control_flow_guard_cfi/main.sa | PASS | 10.908 | link-ok | run_rc=1 | - |
| demos/rosetta/199_address_sanitizer_asan/main.sa | PASS | 14.142 | link-ok | run_rc=0 | - |
| demos/rosetta/19_result_question/main.sa | PASS | 11.594 | link-ok | run_rc=56 | - |
| demos/rosetta/200_sa_asm_quine/main.sa | PASS | 11.740 | link-ok | run_rc=0 | - |
| demos/rosetta/201_pkg_manifest_basic/main.sa | HOST | 14.417 | ld | undefined: entry_value | - |
| demos/rosetta/201_pkg_manifest_basic/pkg/manifest.sa | HOST | 12.068 | ld | undefined: main,meta_value | - |
| demos/rosetta/201_pkg_manifest_basic/src/entry.sa | HOST | 11.359 | ld | undefined: main,manifest_value | - |
| demos/rosetta/201_pkg_manifest_basic/src/meta.sa | HOST | 17.880 | ld | undefined: main | - |
| demos/rosetta/202_pkg_dependencies_local/main.sa | HOST | 14.866 | ld | undefined: lib_value | - |
| demos/rosetta/202_pkg_dependencies_local/pkg/local_dep.sa | HOST | 11.010 | ld | undefined: main | - |
| demos/rosetta/202_pkg_dependencies_local/src/lib.sa | HOST | 11.620 | ld | undefined: main,local_dep_value | - |
| demos/rosetta/203_pkg_dependencies_git/main.sa | HOST | 13.100 | ld | undefined: lib_value | - |
| demos/rosetta/203_pkg_dependencies_git/src/lib.sa | HOST | 21.507 | ld | undefined: main,git_dep_value | - |
| demos/rosetta/203_pkg_dependencies_git/vendor/git_dep.sa | HOST | 13.669 | ld | undefined: main | - |
| demos/rosetta/204_pkg_dependencies_registry/main.sa | HOST | 16.412 | ld | undefined: lib_value | - |
| demos/rosetta/204_pkg_dependencies_registry/registry/codec.sa | HOST | 11.212 | ld | undefined: main | - |
| demos/rosetta/204_pkg_dependencies_registry/src/lib.sa | HOST | 16.203 | ld | undefined: main,codec_value | - |
| demos/rosetta/205_pkg_cyclic_dependency_reject/main.sa | HOST | 12.457 | ld | undefined: pkg_a_value | - |
| demos/rosetta/205_pkg_cyclic_dependency_reject/pkg_a/main.sa | HOST | 11.834 | ld | undefined: main | - |
| demos/rosetta/205_pkg_cyclic_dependency_reject/pkg_b/main.sa | HOST | 11.371 | ld | undefined: main | - |
| demos/rosetta/206_pkg_version_resolution/main.sa | HOST | 12.397 | ld | undefined: resolved_value | - |
| demos/rosetta/206_pkg_version_resolution/resolver/index.sa | HOST | 11.132 | ld | undefined: main,v123_package_offset,v140_package_offset | - |
| demos/rosetta/206_pkg_version_resolution/versions/v1_2_3/index.sa | HOST | 12.524 | ld | undefined: main,v123_leaf_offset | - |
| demos/rosetta/206_pkg_version_resolution/versions/v1_2_3/leaf.sa | HOST | 13.793 | ld | undefined: main | - |
| demos/rosetta/206_pkg_version_resolution/versions/v1_4_0/index.sa | HOST | 14.918 | ld | undefined: main,v140_leaf_offset | - |
| demos/rosetta/206_pkg_version_resolution/versions/v1_4_0/leaf.sa | HOST | 16.095 | ld | undefined: main | - |
| demos/rosetta/207_pkg_multiple_versions_conflict/main.sa | HOST | 15.807 | ld | undefined: resolver_value | - |
| demos/rosetta/207_pkg_multiple_versions_conflict/packages/v1_0_0/index.sa | HOST | 14.341 | ld | undefined: main,dep_value | - |
| demos/rosetta/207_pkg_multiple_versions_conflict/packages/v1_0_0/leaf.sa | HOST | 12.660 | ld | undefined: main | - |
| demos/rosetta/207_pkg_multiple_versions_conflict/packages/v2_0_0/index.sa | HOST | 14.363 | ld | undefined: main,dep_value | - |
| demos/rosetta/207_pkg_multiple_versions_conflict/packages/v2_0_0/leaf.sa | HOST | 11.917 | ld | undefined: main | - |
| demos/rosetta/207_pkg_multiple_versions_conflict/resolver/index.sa | HOST | 11.671 | ld | undefined: main,v1_package_value,v2_package_value | - |
| demos/rosetta/208_pkg_dev_dependencies/dev/helpers/index.sa | HOST | 11.375 | ld | undefined: main | - |
| demos/rosetta/208_pkg_dev_dependencies/dev/tests/index.sa | HOST | 10.974 | ld | undefined: main,dev_helper_value | - |
| demos/rosetta/208_pkg_dev_dependencies/main.sa | HOST | 11.460 | ld | undefined: src_package_value | - |
| demos/rosetta/208_pkg_dev_dependencies/src/helpers/index.sa | HOST | 11.927 | ld | undefined: main | - |
| demos/rosetta/208_pkg_dev_dependencies/src/index.sa | HOST | 11.896 | ld | undefined: main,src_helper_value | - |
| demos/rosetta/209_pkg_build_dependencies/build/generated/index.sa | HOST | 32.775 | ld | undefined: main | - |
| demos/rosetta/209_pkg_build_dependencies/main.sa | HOST | 23.917 | ld | undefined: src_package_value | - |
| demos/rosetta/209_pkg_build_dependencies/src/helpers/index.sa | HOST | 12.683 | ld | undefined: main | - |
| demos/rosetta/209_pkg_build_dependencies/src/index.sa | HOST | 18.762 | ld | undefined: main,src_helper_value,generated_artifact_offset | - |
| demos/rosetta/20_boxed_value/main.sa | PASS | 10.644 | link-ok | run_rc=0 | - |
| demos/rosetta/210_pkg_workspace_root/main.sa | HOST | 11.170 | ld | undefined: workspace_total | - |
| demos/rosetta/210_pkg_workspace_root/workspace/index.sa | HOST | 13.103 | ld | undefined: main,alpha_package_value,beta_package_value | - |
| demos/rosetta/210_pkg_workspace_root/workspace/members/alpha/helpers/index.sa | HOST | 12.362 | ld | undefined: main | - |
| demos/rosetta/210_pkg_workspace_root/workspace/members/alpha/index.sa | HOST | 11.931 | ld | undefined: main,alpha_helper_value | - |
| demos/rosetta/210_pkg_workspace_root/workspace/members/beta/helpers/index.sa | HOST | 14.724 | ld | undefined: main | - |
| demos/rosetta/210_pkg_workspace_root/workspace/members/beta/index.sa | HOST | 14.209 | ld | undefined: main,beta_helper_value | - |
| demos/rosetta/211_pkg_workspace_inheritance/main.sa | HOST | 12.210 | ld | undefined: workspace_total | - |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/index.sa | HOST | 12.743 | ld | undefined: main,workspace_base_value,shared_config_value,app_package_value,tool_package_value | - |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/members/app/helpers/index.sa | HOST | 11.378 | ld | undefined: main | - |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/members/app/index.sa | HOST | 12.909 | ld | undefined: main,app_helper_value | - |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/members/tool/helpers/index.sa | HOST | 12.212 | ld | undefined: main | - |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/members/tool/index.sa | HOST | 13.122 | ld | undefined: main,tool_helper_value | - |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/shared/index.sa | HOST | 13.044 | ld | undefined: main | - |
| demos/rosetta/212_pkg_feature_flags/main.sa | HOST | 12.701 | ld | undefined: src_package_value | - |
| demos/rosetta/212_pkg_feature_flags/src/flags/helpers/index.sa | HOST | 11.283 | ld | undefined: main | - |
| demos/rosetta/212_pkg_feature_flags/src/flags/index.sa | HOST | 11.300 | ld | undefined: main,flags_helper_value | - |
| demos/rosetta/212_pkg_feature_flags/src/index.sa | HOST | 12.873 | ld | undefined: main,flags_package_value | - |
| demos/rosetta/213_pkg_default_features/main.sa | HOST | 12.151 | ld | undefined: src_package_value | - |
| demos/rosetta/213_pkg_default_features/src/defaults/helpers/index.sa | HOST | 14.371 | ld | undefined: main | - |
| demos/rosetta/213_pkg_default_features/src/defaults/index.sa | HOST | 12.689 | ld | undefined: main,defaults_helper_value | - |
| demos/rosetta/213_pkg_default_features/src/index.sa | HOST | 11.185 | ld | undefined: main,defaults_package_value | - |
| demos/rosetta/214_pkg_target_specific_deps/main.sa | HOST | 28.103 | ld | undefined: src_package_value | - |
| demos/rosetta/214_pkg_target_specific_deps/src/index.sa | HOST | 16.164 | ld | undefined: main,targets_package_value | - |
| demos/rosetta/214_pkg_target_specific_deps/src/targets/helpers/index.sa | HOST | 18.893 | ld | undefined: main,native_target_value,portable_target_value | - |
| demos/rosetta/214_pkg_target_specific_deps/src/targets/helpers/native.sa | HOST | 15.156 | ld | undefined: main | - |
| demos/rosetta/214_pkg_target_specific_deps/src/targets/helpers/portable.sa | HOST | 11.754 | ld | undefined: main | - |
| demos/rosetta/214_pkg_target_specific_deps/src/targets/index.sa | HOST | 15.664 | ld | undefined: main,targets_helper_value | - |
| demos/rosetta/215_pkg_patch_override/main.sa | HOST | 14.033 | ld | undefined: src_package_value | - |
| demos/rosetta/215_pkg_patch_override/src/index.sa | HOST | 14.097 | ld | undefined: main,patches_package_value | - |
| demos/rosetta/215_pkg_patch_override/src/patches/helpers/index.sa | HOST | 16.301 | ld | undefined: main,override_patch_value | - |
| demos/rosetta/215_pkg_patch_override/src/patches/helpers/override.sa | HOST | 11.311 | ld | undefined: main,upstream_patch_value | - |
| demos/rosetta/215_pkg_patch_override/src/patches/helpers/upstream.sa | HOST | 13.711 | ld | undefined: main | - |
| demos/rosetta/215_pkg_patch_override/src/patches/index.sa | HOST | 13.475 | ld | undefined: main,patches_helper_value | - |
| demos/rosetta/216_pkg_profile_release/main.sa | HOST | 10.828 | ld | undefined: src_package_value | - |
| demos/rosetta/216_pkg_profile_release/src/index.sa | HOST | 10.610 | ld | undefined: main,release_package_value | - |
| demos/rosetta/216_pkg_profile_release/src/profiles/release/helpers/index.sa | HOST | 10.991 | ld | undefined: main | - |
| demos/rosetta/216_pkg_profile_release/src/profiles/release/index.sa | HOST | 14.454 | ld | undefined: main,release_helper_value | - |
| demos/rosetta/217_pkg_profile_debug/main.sa | HOST | 14.135 | ld | undefined: src_package_value | - |
| demos/rosetta/217_pkg_profile_debug/src/index.sa | HOST | 13.774 | ld | undefined: main,debug_package_value | - |
| demos/rosetta/217_pkg_profile_debug/src/profiles/debug/helpers/index.sa | HOST | 17.630 | ld | undefined: main | - |
| demos/rosetta/217_pkg_profile_debug/src/profiles/debug/index.sa | HOST | 24.792 | ld | undefined: main,debug_helper_value | - |
| demos/rosetta/218_pkg_metadata_custom/main.sa | HOST | 18.350 | ld | undefined: src_package_value | - |
| demos/rosetta/218_pkg_metadata_custom/src/index.sa | HOST | 28.064 | ld | undefined: main,metadata_package_value | - |
| demos/rosetta/218_pkg_metadata_custom/src/metadata/helpers/index.sa | HOST | 29.437 | ld | undefined: main | - |
| demos/rosetta/218_pkg_metadata_custom/src/metadata/index.sa | HOST | 15.394 | ld | undefined: main,metadata_helper_value | - |
| demos/rosetta/219_pkg_bin_multiple/bin/alpha/helpers/index.sa | HOST | 21.458 | ld | undefined: main | - |
| demos/rosetta/219_pkg_bin_multiple/bin/alpha/index.sa | HOST | 14.005 | ld | undefined: main,alpha_impl_value | - |
| demos/rosetta/219_pkg_bin_multiple/bin/beta/helpers/index.sa | HOST | 15.236 | ld | undefined: main | - |
| demos/rosetta/219_pkg_bin_multiple/bin/beta/index.sa | HOST | 20.683 | ld | undefined: main,beta_impl_value | - |
| demos/rosetta/219_pkg_bin_multiple/bin/index.sa | HOST | 17.521 | ld | undefined: main,alpha_total_value,beta_total_value | - |
| demos/rosetta/219_pkg_bin_multiple/main.sa | HOST | 12.372 | ld | undefined: bins_total | - |
| demos/rosetta/21_while_loop/main.sa | PASS | 10.298 | link-ok | run_rc=0 | - |
| demos/rosetta/220_pkg_lib_dynamic/host/helpers/index.sa | HOST | 13.597 | ld | undefined: main | - |
| demos/rosetta/220_pkg_lib_dynamic/host/index.sa | HOST | 14.071 | ld | undefined: main,sa_library_dynamic_value,host_wrapper_bonus | - |
| demos/rosetta/220_pkg_lib_dynamic/lib/impl/helpers/index.sa | HOST | 12.842 | ld | undefined: main | - |
| demos/rosetta/220_pkg_lib_dynamic/lib/impl/index.sa | HOST | 11.454 | ld | undefined: main | - |
| demos/rosetta/220_pkg_lib_dynamic/lib/index.sa | HOST | 12.531 | ld | undefined: main,library_impl_value | - |
| demos/rosetta/220_pkg_lib_dynamic/main.sa | HOST | 12.543 | ld | undefined: host_total_value | - |
| demos/rosetta/221_mod_relative_import/chain/deeper/seed.sa | HOST | 16.212 | ld | undefined: main | - |
| demos/rosetta/221_mod_relative_import/chain/step.sa | HOST | 14.019 | ld | undefined: main,seed_value | - |
| demos/rosetta/221_mod_relative_import/helper.sa | HOST | 15.782 | ld | undefined: main,step_value | - |
| demos/rosetta/221_mod_relative_import/main.sa | HOST | 11.680 | ld | undefined: helper_value | - |
| demos/rosetta/222_mod_absolute_import/main.sa | HOST | 14.996 | ld | undefined: shared_root_value | - |
| demos/rosetta/222_mod_absolute_import/shared/root/codec/index.sa | HOST | 12.978 | ld | undefined: main,shared_root_leaf | - |
| demos/rosetta/222_mod_absolute_import/shared/root/codec/leaf.sa | HOST | 13.768 | ld | undefined: main | - |
| demos/rosetta/222_mod_absolute_import/shared/root/index.sa | HOST | 12.404 | ld | undefined: main,shared_root_codec | - |
| demos/rosetta/223_mod_visibility_private/internal/bridge.sa | HOST | 16.670 | ld | undefined: main,private_seed | - |
| demos/rosetta/223_mod_visibility_private/internal/detail/seed.sa | HOST | 19.254 | ld | undefined: main | - |
| demos/rosetta/223_mod_visibility_private/main.sa | HOST | 17.807 | ld | undefined: public_value | - |
| demos/rosetta/223_mod_visibility_private/public/index.sa | HOST | 15.158 | ld | undefined: main,internal_value | - |
| demos/rosetta/224_mod_reexport_pub_use/bridge/deep/seed.sa | HOST | 12.382 | ld | undefined: main | - |
| demos/rosetta/224_mod_reexport_pub_use/bridge/deep/value.sa | HOST | 13.198 | ld | undefined: main,deep_seed | - |
| demos/rosetta/224_mod_reexport_pub_use/bridge/index.sa | HOST | 13.729 | ld | undefined: main,deep_value | - |
| demos/rosetta/224_mod_reexport_pub_use/main.sa | HOST | 20.954 | ld | undefined: bridge_value | - |
| demos/rosetta/225_mod_namespace_prefix/main.sa | HOST | 15.165 | ld | undefined: ns_prefix_value | - |
| demos/rosetta/225_mod_namespace_prefix/ns/prefix/alpha.sa | HOST | 15.524 | ld | undefined: main | - |
| demos/rosetta/225_mod_namespace_prefix/ns/prefix/beta.sa | HOST | 10.915 | ld | undefined: main | - |
| demos/rosetta/225_mod_namespace_prefix/ns/prefix/index.sa | HOST | 13.460 | ld | undefined: main,ns_prefix_alpha,ns_prefix_beta | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/alpha/index.sa | HOST | 12.154 | ld | undefined: main | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/beta/index.sa | HOST | 13.306 | ld | undefined: main | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/a/detail/seed.sa | HOST | 17.826 | ld | undefined: main | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/a.sa | HOST | 12.531 | ld | undefined: main,cycle_a_seed | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/b/detail/seed.sa | HOST | 10.399 | ld | undefined: main | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/b.sa | HOST | 16.257 | ld | undefined: main,cycle_b_seed | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/index.sa | HOST | 12.819 | ld | undefined: main,cycle_a_value | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/gamma/index.sa | HOST | 16.004 | ld | undefined: main | - |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/index.sa | HOST | 10.154 | ld | undefined: main,cycle_core_value | - |
| demos/rosetta/226_mod_cyclic_import_detect/main.sa | HOST | 16.171 | ld | undefined: cycle_value | - |
| demos/rosetta/227_mod_shadowing_prevention/main.sa | HOST | 12.374 | ld | undefined: shadow_registry_value | - |
| demos/rosetta/227_mod_shadowing_prevention/shadow/left/detail/seed.sa | HOST | 10.755 | ld | undefined: main | - |
| demos/rosetta/227_mod_shadowing_prevention/shadow/left/index.sa | HOST | 15.341 | ld | undefined: main,left_seed_value | - |
| demos/rosetta/227_mod_shadowing_prevention/shadow/registry/index.sa | HOST | 13.464 | ld | undefined: main,left_value,right_value | - |
| demos/rosetta/227_mod_shadowing_prevention/shadow/right/detail/seed.sa | HOST | 14.548 | ld | undefined: main | - |
| demos/rosetta/227_mod_shadowing_prevention/shadow/right/index.sa | HOST | 12.845 | ld | undefined: main,right_seed_value | - |
| demos/rosetta/228_mod_iface_separation/impl/contract.sa | HOST | 13.920 | ld | undefined: main | - |
| demos/rosetta/228_mod_iface_separation/main.sa | HOST | 13.098 | ld | undefined: contract_score | - |
| demos/rosetta/229_mod_layout_injection/bridge/record.sa | HOST | 11.961 | ld | undefined: main | - |
| demos/rosetta/229_mod_layout_injection/main.sa | HOST | 13.535 | ld | undefined: record_mix | - |
| demos/rosetta/22_break_continue/main.sa | PASS | 14.681 | link-ok | run_rc=0 | - |
| demos/rosetta/230_mod_std_prelude/main.sa | HOST | 17.032 | ld | undefined: prelude_value | - |
| demos/rosetta/230_mod_std_prelude/prelude/core/seed.sa | HOST | 14.033 | ld | undefined: main | - |
| demos/rosetta/230_mod_std_prelude/prelude/index.sa | HOST | 10.938 | ld | undefined: main,prelude_seed | - |
| demos/rosetta/231_mod_directory_module/main.sa | HOST | 14.665 | ld | undefined: directory_value | - |
| demos/rosetta/231_mod_directory_module/module/index.sa | HOST | 14.060 | ld | undefined: main,module_tree_value | - |
| demos/rosetta/231_mod_directory_module/module/leaf.sa | HOST | 13.787 | ld | undefined: main | - |
| demos/rosetta/231_mod_directory_module/module/tree/index.sa | HOST | 12.456 | ld | undefined: main,module_leaf_value | - |
| demos/rosetta/231_mod_directory_module/module/tree/leaf.sa | HOST | 13.248 | ld | undefined: main | - |
| demos/rosetta/232_mod_conditional_import/main.sa | HOST | 12.290 | ld | undefined: selected_value | - |
| demos/rosetta/232_mod_conditional_import/profiles/index.sa | HOST | 14.752 | ld | undefined: main,native_value | - |
| demos/rosetta/232_mod_conditional_import/profiles/native/detail/seed.sa | HOST | 11.494 | ld | undefined: main | - |
| demos/rosetta/232_mod_conditional_import/profiles/native/index.sa | HOST | 13.515 | ld | undefined: main,native_seed | - |
| demos/rosetta/232_mod_conditional_import/profiles/portable/detail/seed.sa | HOST | 12.305 | ld | undefined: main | - |
| demos/rosetta/232_mod_conditional_import/profiles/portable/index.sa | HOST | 14.600 | ld | undefined: main,portable_seed | - |
| demos/rosetta/233_mod_alias_import/alias/deep/index.sa | HOST | 13.376 | ld | undefined: main,alias_seed | - |
| demos/rosetta/233_mod_alias_import/alias/deep/seed.sa | HOST | 12.826 | ld | undefined: main | - |
| demos/rosetta/233_mod_alias_import/alias/index.sa | HOST | 11.189 | ld | undefined: main,alias_deep_value | - |
| demos/rosetta/233_mod_alias_import/main.sa | HOST | 12.239 | ld | undefined: alias_value | - |
| demos/rosetta/234_mod_unused_import_lint/lint/index.sa | HOST | 13.143 | ld | undefined: main,lint_used_value | - |
| demos/rosetta/234_mod_unused_import_lint/lint/unused/detail/seed.sa | HOST | 11.642 | ld | undefined: main | - |
| demos/rosetta/234_mod_unused_import_lint/lint/unused/index.sa | HOST | 11.327 | ld | undefined: main,lint_unused_seed | - |
| demos/rosetta/234_mod_unused_import_lint/lint/used/detail/seed.sa | HOST | 12.545 | ld | undefined: main | - |
| demos/rosetta/234_mod_unused_import_lint/lint/used/index.sa | HOST | 15.582 | ld | undefined: main,lint_used_seed | - |
| demos/rosetta/234_mod_unused_import_lint/main.sa | HOST | 15.256 | ld | undefined: lint_value | - |
| demos/rosetta/235_mod_transitive_dependency/dep/index.sa | HOST | 13.773 | ld | undefined: main,dep_mid_value | - |
| demos/rosetta/235_mod_transitive_dependency/dep/leaf.sa | HOST | 12.951 | ld | undefined: main | - |
| demos/rosetta/235_mod_transitive_dependency/dep/mid.sa | HOST | 10.870 | ld | undefined: main,dep_leaf_value | - |
| demos/rosetta/235_mod_transitive_dependency/leaf.sa | HOST | 11.122 | ld | undefined: main | - |
| demos/rosetta/235_mod_transitive_dependency/main.sa | HOST | 13.515 | ld | undefined: transitive_value | - |
| demos/rosetta/235_mod_transitive_dependency/mid.sa | HOST | 11.341 | ld | undefined: main,leaf_value | - |
| demos/rosetta/236_mod_extern_block_grouping/ffi/group/bridge.sa | HOST | 14.397 | ld | undefined: main,ffi_seed | - |
| demos/rosetta/236_mod_extern_block_grouping/ffi/group/core/seed.sa | HOST | 11.522 | ld | undefined: main | - |
| demos/rosetta/236_mod_extern_block_grouping/ffi/group/index.sa | HOST | 12.755 | ld | undefined: main,ffi_probe,ffi_reset | - |
| demos/rosetta/236_mod_extern_block_grouping/main.sa | HOST | 11.717 | ld | undefined: ffi_group_value | - |
| demos/rosetta/237_mod_inline_submodule/main.sa | HOST | 13.456 | ld | undefined: submodule_value | - |
| demos/rosetta/237_mod_inline_submodule/submodule/index.sa | HOST | 11.938 | ld | undefined: main,inline_value | - |
| demos/rosetta/237_mod_inline_submodule/submodule/inline/deep/seed.sa | HOST | 11.950 | ld | undefined: main | - |
| demos/rosetta/237_mod_inline_submodule/submodule/inline/index.sa | HOST | 10.726 | ld | undefined: main,inline_seed | - |
| demos/rosetta/238_mod_path_resolution_order/main.sa | HOST | 15.207 | ld | undefined: path_value | - |
| demos/rosetta/238_mod_path_resolution_order/paths/first/deep/seed.sa | HOST | 14.022 | ld | undefined: main | - |
| demos/rosetta/238_mod_path_resolution_order/paths/first/index.sa | HOST | 12.404 | ld | undefined: main,first_seed | - |
| demos/rosetta/238_mod_path_resolution_order/paths/index.sa | HOST | 15.686 | ld | undefined: main,first_path_value,second_path_value | - |
| demos/rosetta/238_mod_path_resolution_order/paths/second/deep/seed.sa | HOST | 13.230 | ld | undefined: main | - |
| demos/rosetta/238_mod_path_resolution_order/paths/second/index.sa | HOST | 13.377 | ld | undefined: main,second_seed | - |
| demos/rosetta/239_mod_version_suffix_isolation/main.sa | HOST | 16.151 | ld | undefined: versioned_value | - |
| demos/rosetta/239_mod_version_suffix_isolation/versions/index.sa | HOST | 13.742 | ld | undefined: main,v1_value,v2_value | - |
| demos/rosetta/239_mod_version_suffix_isolation/versions/v1/index.sa | HOST | 14.271 | ld | undefined: main,v1_seed | - |
| demos/rosetta/239_mod_version_suffix_isolation/versions/v1/seed.sa | HOST | 10.281 | ld | undefined: main | - |
| demos/rosetta/239_mod_version_suffix_isolation/versions/v2/index.sa | HOST | 10.399 | ld | undefined: main,v2_seed | - |
| demos/rosetta/239_mod_version_suffix_isolation/versions/v2/seed.sa | HOST | 10.727 | ld | undefined: main | - |
| demos/rosetta/23_nested_loops/main.sa | PASS | 14.229 | link-ok | run_rc=0 | - |
| demos/rosetta/240_mod_entry_point_override/entry/default/detail/seed.sa | HOST | 12.318 | ld | undefined: main | - |
| demos/rosetta/240_mod_entry_point_override/entry/default/index.sa | HOST | 14.285 | ld | undefined: main,default_seed | - |
| demos/rosetta/240_mod_entry_point_override/entry/index.sa | HOST | 13.458 | ld | undefined: main,override_entry_value | - |
| demos/rosetta/240_mod_entry_point_override/entry/override/detail/seed.sa | HOST | 12.024 | ld | undefined: main | - |
| demos/rosetta/240_mod_entry_point_override/entry/override/index.sa | HOST | 11.723 | ld | undefined: main,override_seed | - |
| demos/rosetta/240_mod_entry_point_override/main.sa | HOST | 15.333 | ld | undefined: entry_value | - |
| demos/rosetta/241_contract_layout_stability/bridge/point_bridge.sa | HOST | 11.505 | ld | undefined: main | - |
| demos/rosetta/241_contract_layout_stability/consumer/point_consumer.sa | HOST | 13.487 | ld | undefined: main,point_bridge_value | - |
| demos/rosetta/241_contract_layout_stability/main.sa | HOST | 12.617 | ld | undefined: point_consumer_value | - |
| demos/rosetta/242_contract_opaque_struct/bridge/opaque_bridge.sa | HOST | 14.144 | ld | undefined: main | - |
| demos/rosetta/242_contract_opaque_struct/consumer/opaque_consumer.sa | HOST | 11.023 | ld | undefined: main,opaque_bridge_value | - |
| demos/rosetta/242_contract_opaque_struct/main.sa | HOST | 10.399 | ld | undefined: opaque_consumer_value | - |
| demos/rosetta/243_contract_sig_mismatch_link/bridge/link_target.sa | HOST | 13.215 | ld | undefined: main | - |
| demos/rosetta/243_contract_sig_mismatch_link/consumer/broken_consumer.sa | HOST | 12.854 | ld | undefined: main,link_target | - |
| demos/rosetta/243_contract_sig_mismatch_link/main.sa | HOST | 11.634 | ld | undefined: broken_consumer_value | - |
| demos/rosetta/244_contract_vtable_export/bridge/button_vtable.sa | HOST | 12.234 | ld | undefined: main | - |
| demos/rosetta/244_contract_vtable_export/consumer/vtable_consumer.sa | HOST | 13.465 | ld | undefined: main,BUTTON_VT | - |
| demos/rosetta/244_contract_vtable_export/main.sa | HOST | 11.408 | ld | undefined: vtable_consumer_value | - |
| demos/rosetta/245_contract_generic_monomorph_share/consumer/generic_consumer.sa | HOST | 10.577 | ld | undefined: main,shared_value | - |
| demos/rosetta/245_contract_generic_monomorph_share/impl/generic_impl.sa | HOST | 16.715 | ld | undefined: main | - |
| demos/rosetta/245_contract_generic_monomorph_share/main.sa | HOST | 14.023 | ld | undefined: generic_consumer_value | - |
| demos/rosetta/246_contract_semver_minor_update/consumer/minor_consumer.sa | HOST | 12.320 | ld | undefined: main,minor_value,minor_extension | - |
| demos/rosetta/246_contract_semver_minor_update/impl/minor_impl.sa | HOST | 10.711 | ld | undefined: main | - |
| demos/rosetta/246_contract_semver_minor_update/main.sa | HOST | 11.528 | ld | undefined: minor_consumer_value | - |
| demos/rosetta/247_contract_semver_major_break/bridge/major_break_impl.sa | HOST | 11.586 | ld | undefined: main | - |
| demos/rosetta/247_contract_semver_major_break/consumer/major_consumer.sa | HOST | 10.900 | ld | undefined: main,major_value | - |
| demos/rosetta/247_contract_semver_major_break/main.sa | HOST | 13.397 | ld | undefined: major_consumer_value | - |
| demos/rosetta/248_contract_ffi_boundary_trust/bridge/boundary.sa | HOST | 13.226 | ld | undefined: main | - |
| demos/rosetta/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa | HOST | 11.612 | ld | undefined: main,boundary | - |
| demos/rosetta/248_contract_ffi_boundary_trust/main.sa | HOST | 17.289 | ld | undefined: boundary_consumer_value | - |
| demos/rosetta/249_contract_macro_export/bridge/macro_bridge.sa | HOST | 12.849 | ld | undefined: main | - |
| demos/rosetta/249_contract_macro_export/consumer/macro_consumer.sa | HOST | 12.596 | ld | undefined: main,macro_value | - |
| demos/rosetta/249_contract_macro_export/macros/store.sa | HOST | 11.055 | ld | undefined: main | - |
| demos/rosetta/249_contract_macro_export/main.sa | HOST | 13.453 | ld | undefined: macro_consumer_value | - |
| demos/rosetta/24_factorial/main.sa | PASS | 20.937 | link-ok | run_rc=0 | - |
| demos/rosetta/250_contract_const_export/consumer/const_consumer.sa | HOST | 13.292 | ld | undefined: main,const_value | - |
| demos/rosetta/250_contract_const_export/impl/const_impl.sa | HOST | 13.932 | ld | undefined: main | - |
| demos/rosetta/250_contract_const_export/main.sa | HOST | 19.833 | ld | undefined: const_consumer_value | - |
| demos/rosetta/251_contract_resource_ownership/bridge/ownership_bridge.sa | HOST | 13.637 | ld | undefined: main | - |
| demos/rosetta/251_contract_resource_ownership/consumer/ownership_consumer.sa | HOST | 15.906 | ld | undefined: main,take_ownership | - |
| demos/rosetta/251_contract_resource_ownership/main.sa | HOST | 12.926 | ld | undefined: ownership_consumer_value | - |
| demos/rosetta/252_contract_error_code_mapping/bridge/error_map.sa | HOST | 12.087 | ld | undefined: main | - |
| demos/rosetta/252_contract_error_code_mapping/consumer/error_consumer.sa | HOST | 13.239 | ld | undefined: main,map_error | - |
| demos/rosetta/252_contract_error_code_mapping/main.sa | HOST | 16.742 | ld | undefined: error_consumer_value | - |
| demos/rosetta/253_contract_callback_registration/bridge/callback_vtable.sa | HOST | 14.430 | ld | undefined: main | - |
| demos/rosetta/253_contract_callback_registration/consumer/callback_consumer.sa | HOST | 15.224 | ld | undefined: main,CALLBACK_VT,register | - |
| demos/rosetta/253_contract_callback_registration/main.sa | HOST | 19.169 | ld | undefined: callback_consumer_value | - |
| demos/rosetta/254_contract_plugin_system/consumer/plugin_consumer.sa | HOST | 14.693 | ld | undefined: main,plugin_dispatch | - |
| demos/rosetta/254_contract_plugin_system/host/plugin_host.sa | HOST | 12.408 | ld | undefined: main | - |
| demos/rosetta/254_contract_plugin_system/impl/plugin_impl.sa | HOST | 12.285 | ld | undefined: main | - |
| demos/rosetta/254_contract_plugin_system/main.sa | HOST | 16.511 | ld | undefined: plugin_consumer_value | - |
| demos/rosetta/255_contract_memory_allocator_swap/bridge/allocator_bridge.sa | HOST | 11.039 | ld | undefined: main | - |
| demos/rosetta/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa | HOST | 11.959 | ld | undefined: main,allocator_swap | - |
| demos/rosetta/255_contract_memory_allocator_swap/main.sa | HOST | 13.726 | ld | undefined: allocator_consumer_value | - |
| demos/rosetta/256_contract_panic_handler_propagate/consumer/panic_consumer.sa | HOST | 11.266 | ld | undefined: main,panic_hook | - |
| demos/rosetta/256_contract_panic_handler_propagate/host/panic_handler.sa | HOST | 12.968 | ld | undefined: main | - |
| demos/rosetta/256_contract_panic_handler_propagate/main.sa | HOST | 13.405 | ld | undefined: panic_consumer_value | - |
| demos/rosetta/257_contract_log_facade/bridge/log_bridge.sa | HOST | 12.226 | ld | undefined: main | - |
| demos/rosetta/257_contract_log_facade/consumer/log_consumer.sa | HOST | 15.326 | ld | undefined: main,log_emit | - |
| demos/rosetta/257_contract_log_facade/main.sa | HOST | 13.411 | ld | undefined: log_consumer_value | - |
| demos/rosetta/258_contract_thread_local_isolation/bridge/tls_bridge.sa | HOST | 14.821 | ld | undefined: main | - |
| demos/rosetta/258_contract_thread_local_isolation/consumer/tls_consumer.sa | HOST | 15.275 | ld | undefined: main,tls_write | - |
| demos/rosetta/258_contract_thread_local_isolation/main.sa | HOST | 11.676 | ld | undefined: tls_consumer_value | - |
| demos/rosetta/259_contract_static_init_order/bridge/init_bridge.sa | HOST | 10.933 | ld | undefined: main | - |
| demos/rosetta/259_contract_static_init_order/consumer/init_consumer.sa | HOST | 11.640 | ld | undefined: main,init_first,init_second | - |
| demos/rosetta/259_contract_static_init_order/main.sa | HOST | 11.321 | ld | undefined: init_consumer_value | - |
| demos/rosetta/25_fibonacci/main.sa | PASS | 12.319 | link-ok | run_rc=0 | - |
| demos/rosetta/260_contract_deprecated_warning/bridge/deprecated_bridge.sa | HOST | 11.297 | ld | undefined: main | - |
| demos/rosetta/260_contract_deprecated_warning/consumer/deprecated_consumer.sa | HOST | 12.668 | ld | undefined: main,legacy_value | - |
| demos/rosetta/260_contract_deprecated_warning/main.sa | HOST | 14.401 | ld | undefined: deprecated_consumer_value | - |
| demos/rosetta/261_build_rs_codegen_saasm/generated/codegen.sa | HOST | 14.452 | ld | undefined: main | - |
| demos/rosetta/261_build_rs_codegen_saasm/main.sa | HOST | 12.290 | ld | undefined: codegen_value | - |
| demos/rosetta/262_build_bindgen_c_header/generated/bindings.sa | HOST | 14.258 | ld | undefined: main | - |
| demos/rosetta/262_build_bindgen_c_header/main.sa | HOST | 13.196 | ld | undefined: bindgen_value | - |
| demos/rosetta/263_build_asset_bundling/generated/asset_bundle.sa | HOST | 12.228 | ld | undefined: main | - |
| demos/rosetta/263_build_asset_bundling/main.sa | HOST | 14.833 | ld | undefined: asset_bundle_value | - |
| demos/rosetta/264_build_env_var_injection/generated/env_profile.sa | HOST | 11.014 | ld | undefined: main | - |
| demos/rosetta/264_build_env_var_injection/main.sa | HOST | 15.159 | ld | undefined: env_profile_value | - |
| demos/rosetta/265_build_custom_linker_script/generated/link_plan.sa | HOST | 12.829 | ld | undefined: main | - |
| demos/rosetta/265_build_custom_linker_script/main.sa | HOST | 10.839 | ld | undefined: link_plan_value | - |
| demos/rosetta/266_build_pre_compile_hook/generated/precompile.sa | HOST | 11.446 | ld | undefined: main | - |
| demos/rosetta/266_build_pre_compile_hook/main.sa | HOST | 14.805 | ld | undefined: precompile_value | - |
| demos/rosetta/267_build_post_compile_hook/generated/postcompile.sa | HOST | 15.632 | ld | undefined: main | - |
| demos/rosetta/267_build_post_compile_hook/main.sa | HOST | 12.282 | ld | undefined: postcompile_value | - |
| demos/rosetta/268_build_cross_compile_wasm/generated/wasm/profile.sa | HOST | 12.238 | ld | undefined: main | - |
| demos/rosetta/268_build_cross_compile_wasm/main.sa | HOST | 12.648 | ld | undefined: wasm_profile_value,wasm_profile_count | - |
| demos/rosetta/269_build_cross_compile_windows/generated/windows/profile.sa | HOST | 14.641 | ld | undefined: main | - |
| demos/rosetta/269_build_cross_compile_windows/main.sa | HOST | 12.845 | ld | undefined: windows_profile_value,windows_profile_count | - |
| demos/rosetta/26_reference_return/main.sa | PASS | 22.210 | link-ok | run_rc=1 | - |
| demos/rosetta/270_build_sysroot_custom/generated/sysroot/layout.sa | HOST | 12.480 | ld | undefined: main | - |
| demos/rosetta/270_build_sysroot_custom/main.sa | HOST | 12.347 | ld | undefined: sysroot_layout_value,sysroot_layout_count | - |
| demos/rosetta/271_build_optimization_passes/generated/optimizations/passes.sa | HOST | 12.502 | ld | undefined: main | - |
| demos/rosetta/271_build_optimization_passes/main.sa | HOST | 12.508 | ld | undefined: optimization_passes_value,optimization_passes_count | - |
| demos/rosetta/272_build_sanitizer_flags/generated/sanitizer/flags.sa | HOST | 14.354 | ld | undefined: main | - |
| demos/rosetta/272_build_sanitizer_flags/main.sa | HOST | 14.678 | ld | undefined: sanitizer_flags_value,sanitizer_flags_count | - |
| demos/rosetta/273_build_test_harness/generated/harness/index.sa | HOST | 14.443 | ld | undefined: main | - |
| demos/rosetta/273_build_test_harness/main.sa | HOST | 12.552 | ld | undefined: harness_index_value,harness_index_count | - |
| demos/rosetta/274_build_benchmark_runner/generated/bench/runner.sa | HOST | 11.974 | ld | undefined: main | - |
| demos/rosetta/274_build_benchmark_runner/main.sa | HOST | 13.722 | ld | undefined: benchmark_runner_value,benchmark_runner_count | - |
| demos/rosetta/275_build_doc_generator/generated/docs/index.sa | HOST | 11.283 | ld | undefined: main | - |
| demos/rosetta/275_build_doc_generator/main.sa | HOST | 13.349 | ld | undefined: doc_index_value,doc_index_count | - |
| demos/rosetta/276_build_incremental_caching/generated/cache/state.sa | HOST | 15.072 | ld | undefined: main | - |
| demos/rosetta/276_build_incremental_caching/main.sa | HOST | 14.310 | ld | undefined: cache_state_value,cache_state_count | - |
| demos/rosetta/277_build_parallel_compilation/generated/parallel/schedule.sa | HOST | 13.498 | ld | undefined: main | - |
| demos/rosetta/277_build_parallel_compilation/main.sa | HOST | 14.941 | ld | undefined: parallel_schedule_value,parallel_schedule_count | - |
| demos/rosetta/278_build_reproducible_builds/generated/repro/build.sa | HOST | 16.918 | ld | undefined: main | - |
| demos/rosetta/278_build_reproducible_builds/main.sa | HOST | 13.773 | ld | undefined: repro_build_value,repro_build_count | - |
| demos/rosetta/279_build_artifact_caching_remote/generated/remote/cache.sa | HOST | 14.937 | ld | undefined: main | - |
| demos/rosetta/279_build_artifact_caching_remote/main.sa | HOST | 16.247 | ld | undefined: remote_cache_value,remote_cache_count | - |
| demos/rosetta/27_move_semantics/main.sa | PASS | 15.374 | link-ok | run_rc=1 | - |
| demos/rosetta/280_build_ci_cd_integration/generated/ci/pipeline.sa | HOST | 12.867 | ld | undefined: main | - |
| demos/rosetta/280_build_ci_cd_integration/main.sa | HOST | 15.121 | ld | undefined: ci_pipeline_value,ci_pipeline_count | - |
| demos/rosetta/281_ffi_link_system_libc/bridge/libc_gate.sa | HOST | 13.356 | ld | undefined: main | - |
| demos/rosetta/281_ffi_link_system_libc/main.sa | HOST | 13.903 | ld | undefined: libc_probe_gate | - |
| demos/rosetta/282_ffi_link_static_c_lib/bridge/static_gate.sa | HOST | 16.698 | ld | undefined: main | - |
| demos/rosetta/282_ffi_link_static_c_lib/main.sa | HOST | 14.153 | ld | undefined: static_probe_gate | - |
| demos/rosetta/283_ffi_link_dynamic_c_lib/bridge/dynamic_gate.sa | HOST | 13.886 | ld | undefined: main | - |
| demos/rosetta/283_ffi_link_dynamic_c_lib/main.sa | HOST | 14.309 | ld | undefined: dynamic_probe_gate | - |
| demos/rosetta/284_ffi_pkg_config_integration/bridge/pkg_config_gate.sa | HOST | 17.928 | ld | undefined: main | - |
| demos/rosetta/284_ffi_pkg_config_integration/main.sa | HOST | 13.471 | ld | undefined: pkg_config_probe_gate | - |
| demos/rosetta/285_ffi_objective_c_framework/bridge/objc_gate.sa | HOST | 13.105 | ld | undefined: main | - |
| demos/rosetta/285_ffi_objective_c_framework/main.sa | HOST | 14.575 | ld | undefined: objc_framework_gate | - |
| demos/rosetta/286_ffi_rust_staticlib_integration/bridge/rust_static_gate.sa | HOST | 15.331 | ld | undefined: main | - |
| demos/rosetta/286_ffi_rust_staticlib_integration/main.sa | HOST | 14.737 | ld | undefined: rust_staticlib_gate | - |
| demos/rosetta/287_ffi_zig_export_integration/guest/zig_export.sa | HOST | 13.111 | ld | undefined: main | - |
| demos/rosetta/287_ffi_zig_export_integration/main.sa | HOST | 14.777 | ld | undefined: zig_entry | - |
| demos/rosetta/288_ffi_cxx_name_mangling/bridge/cxx_gate.sa | HOST | 11.238 | ld | undefined: main | - |
| demos/rosetta/288_ffi_cxx_name_mangling/main.sa | HOST | 12.330 | ld | undefined: cxx_name_gate | - |
| demos/rosetta/289_ffi_opaque_handle_passing/bridge/handle_gate.sa | HOST | 11.355 | ld | undefined: main | - |
| demos/rosetta/289_ffi_opaque_handle_passing/main.sa | HOST | 15.847 | ld | undefined: handle_gate | - |
| demos/rosetta/28_borrow_chains/main.sa | PASS | 12.800 | link-ok | run_rc=1 | - |
| demos/rosetta/290_ffi_callback_thunk/bridge/callback_thunk.sa | HOST | 17.575 | ld | undefined: main | - |
| demos/rosetta/290_ffi_callback_thunk/main.sa | HOST | 18.042 | ld | undefined: CALLBACK_VT,callback_thunk | - |
| demos/rosetta/291_eco_wasm_host_imports/guest/guest_entry.sa | HOST | 13.540 | ld | undefined: main | - |
| demos/rosetta/291_eco_wasm_host_imports/main.sa | HOST | 11.386 | ld | undefined: wasm_guest_entry | - |
| demos/rosetta/292_eco_wasm_memory_export/guest/memory_export.sa | HOST | 12.671 | ld | undefined: main | - |
| demos/rosetta/292_eco_wasm_memory_export/main.sa | HOST | 12.950 | ld | undefined: wasm_memory_export | - |
| demos/rosetta/293_eco_embedded_no_os/guest/startup.sa | HOST | 13.485 | ld | undefined: main | - |
| demos/rosetta/293_eco_embedded_no_os/main.sa | HOST | 12.549 | ld | undefined: embedded_start | - |
| demos/rosetta/294_eco_os_kernel_module/kernel/module.sa | HOST | 10.928 | ld | undefined: main | - |
| demos/rosetta/294_eco_os_kernel_module/main.sa | HOST | 13.531 | ld | undefined: kernel_module_entry | - |
| demos/rosetta/295_eco_bpf_ebpf_bytecode/guest/program.sa | HOST | 11.090 | ld | undefined: main | - |
| demos/rosetta/295_eco_bpf_ebpf_bytecode/main.sa | HOST | 13.733 | ld | undefined: ebpf_guest_entry | - |
| demos/rosetta/296_eco_gpu_ptx_shader/guest/shader.sa | HOST | 12.385 | ld | undefined: main | - |
| demos/rosetta/296_eco_gpu_ptx_shader/main.sa | HOST | 11.568 | ld | undefined: gpu_shader_entry | - |
| demos/rosetta/297_eco_game_engine_ecs/engine/world.sa | HOST | 14.216 | ld | undefined: main | - |
| demos/rosetta/297_eco_game_engine_ecs/main.sa | HOST | 19.247 | ld | undefined: engine_scene_step | - |
| demos/rosetta/298_eco_cryptography_simd/crypto/hash.sa | HOST | 14.852 | ld | undefined: main | - |
| demos/rosetta/298_eco_cryptography_simd/main.sa | HOST | 11.426 | ld | undefined: crypto_hash_entry | - |
| demos/rosetta/299_eco_language_server_protocol/lsp/server.sa | HOST | 13.320 | ld | undefined: main | - |
| demos/rosetta/299_eco_language_server_protocol/main.sa | HOST | 12.953 | ld | undefined: lsp_server_entry | - |
| demos/rosetta/29_const_data/main.sa | PASS | 15.185 | link-ok | run_rc=0 | - |
| demos/rosetta/300_eco_sa_lang_registry_publish/main.sa | HOST | 11.617 | ld | undefined: registry_publish_entry | - |
| demos/rosetta/300_eco_sa_lang_registry_publish/registry/publish.sa | HOST | 15.107 | ld | undefined: main | - |
| demos/rosetta/301_http_client_saasm/main.sa | HOST | 20.155 | ld | undefined: sa_http_client_new,sa_http_client_req_new,sa_http_client_req_add_header,sa_http_client_req_set_body,sa_http_client_req_send,sa_http_client_resp_status... | E3-dyn-stack |
| demos/rosetta/302_http_server_saasm/main.sa | HOST | 17.258 | ld | undefined: sa_http_server_new,sa_http_server_start,sa_http_server_accept,sa_http_server_req_get_path,sa_http_server_req_get_header,sa_http_server_req_get_body... | - |
| demos/rosetta/303_match_guard_macro/main.sa | PASS | 12.391 | link-ok | run_rc=0 | - |
| demos/rosetta/304_while_let_macro/main.sa | PASS | 15.517 | link-ok | run_rc=0 | - |
| demos/rosetta/305_range_pattern_macro/main.sa | PASS | 16.428 | link-ok | run_rc=0 | - |
| demos/rosetta/306_or_pattern_macro/main.sa | PASS | 13.706 | link-ok | run_rc=1 | - |
| demos/rosetta/307_at_binding_macro/main.sa | PASS | 13.092 | link-ok | run_rc=0 | - |
| demos/rosetta/308_rest_pattern_macro/main.sa | PASS | 18.094 | link-ok | run_rc=1 | - |
| demos/rosetta/309_try_block_macro/main.sa | PASS | 12.018 | link-ok | run_rc=0 | - |
| demos/rosetta/30_manual_guard_branch/main.sa | PASS | 12.345 | link-ok | run_rc=1 | - |
| demos/rosetta/310_generator_yield_macro/main.sa | PASS | 12.828 | link-ok | run_rc=0 | - |
| demos/rosetta/311_cstring_literal_macro/main.sa | PASS | 10.856 | link-ok | run_rc=0 | - |
| demos/rosetta/312_dbg_macro/main.sa | PASS | 10.553 | link-ok | run_rc=0 | - |
| demos/rosetta/313_matches_macro/main.sa | PASS | 14.951 | link-ok | run_rc=1 | - |
| demos/rosetta/314_tail_call_become/main.sa | PASS | 11.610 | link-ok | run_rc=0 | - |
| demos/rosetta/315_async_closure_macro/main.sa | PASS | 12.949 | link-ok | run_rc=0 | - |
| demos/rosetta/316_select_with_patterns/main.sa | PASS | 12.969 | link-ok | run_rc=0 | - |
| demos/rosetta/317_for_each_iter_macro/main.sa | PASS | 12.534 | link-ok | run_rc=0 | - |
| demos/rosetta/318_vec_literal_macro/main.sa | PASS | 12.289 | link-ok | run_rc=0 | - |
| demos/rosetta/319_default_trait_macro/main.sa | PASS | 17.540 | link-ok | run_rc=1 | - |
| demos/rosetta/31_trait_static_dispatch/main.sa | PASS | 13.790 | link-ok | run_rc=1 | - |
| demos/rosetta/320_from_into_conversion/main.sa | PASS | 12.209 | link-ok | run_rc=0 | - |
| demos/rosetta/321_operator_overload_macro/main.sa | PASS | 12.233 | link-ok | run_rc=0 | - |
| demos/rosetta/322_deref_coercion_macro/main.sa | PASS | 16.645 | link-ok | run_rc=1 | - |
| demos/rosetta/323_index_trait_macro/main.sa | PASS | 13.700 | link-ok | run_rc=0 | - |
| demos/rosetta/324_drop_guard_macro/main.sa | PASS | 12.114 | link-ok | run_rc=0 | - |
| demos/rosetta/325_loop_break_value_macro/main.sa | PASS | 13.654 | link-ok | run_rc=0 | - |
| demos/rosetta/326_lazy_static_macro/main.sa | PASS | 36.030 | link-ok | run_rc=0 | - |
| demos/rosetta/327_thread_local_macro/main.sa | PASS | 16.459 | link-ok | run_rc=0 | - |
| demos/rosetta/328_cfg_runtime_macro/main.sa | PASS | 16.770 | link-ok | run_rc=0 | - |
| demos/rosetta/329_assert_with_message/main.sa | PASS | 14.747 | link-ok | run_rc=0 | - |
| demos/rosetta/32_trait_object_vector/main.sa | PASS | 14.086 | link-ok | run_rc=1 | - |
| demos/rosetta/330_closure_with_state_macro/main.sa | PASS | 12.813 | link-ok | run_rc=0 | - |
| demos/rosetta/331_rc_shared_ownership/main.sa | PASS | 12.811 | link-ok | run_rc=1 | - |
| demos/rosetta/332_cell_interior_mutability/main.sa | PASS | 11.902 | link-ok | run_rc=0 | - |
| demos/rosetta/333_weak_cyclic_reference/main.sa | PASS | 11.843 | link-ok | run_rc=1 | - |
| demos/rosetta/334_indirect_import_shadow/main.sa | HOST | 12.888 | ld | undefined: sa_mem_set | - |
| demos/rosetta/335_ts_slice_inverted_bounds/main.sa | HOST | 16.176 | ld | undefined: ts_str_slice | - |
| demos/rosetta/336_ts_trunc_u64_to_i32/main.sa | PASS | 11.724 | link-ok | run_rc=0 | - |
| demos/rosetta/337_u64_add_wrap64/main.sa | PASS | 11.360 | link-ok | run_rc=0 | - |
| demos/rosetta/338_zext_i32_to_i64/main.sa | PASS | 12.437 | link-ok | run_rc=0 | - |
| demos/rosetta/339_sext_i32_to_i64/main.sa | PASS | 16.491 | link-ok | run_rc=0 | - |
| demos/rosetta/33_iterator_map/main.sa | PASS | 11.837 | link-ok | run_rc=0 | - |
| demos/rosetta/340_sitofp_fptosi_roundtrip/main.sa | PASS | 10.206 | link-ok | run_rc=0 | - |
| demos/rosetta/341_fptosi_truncates_toward_zero/main.sa | PASS | 13.737 | link-ok | run_rc=0 | - |
| demos/rosetta/342_uitofp_large_u64_roundtrip/main.sa | PASS | 15.602 | link-ok | run_rc=0 | - |
| demos/rosetta/343_bitcast_i32_u32/main.sa | PASS | 15.568 | link-ok | run_rc=0 | - |
| demos/rosetta/344_bitcast_u64_i64/main.sa | PASS | 12.365 | link-ok | run_rc=0 | - |
| demos/rosetta/345_fptrunc_f32_rounding/main.sa | PASS | 11.106 | link-ok | run_rc=0 | - |
| demos/rosetta/346_lshr_u64_high_bit/main.sa | PASS | 11.211 | link-ok | run_rc=0 | - |
| demos/rosetta/347_lshr_u32_to_max/main.sa | PASS | 11.886 | link-ok | run_rc=0 | - |
| demos/rosetta/348_udiv_u32_to_max/main.sa | PASS | 14.990 | link-ok | run_rc=0 | - |
| demos/rosetta/349_ashr_i64_arithmetic/main.sa | PASS | 12.707 | link-ok | run_rc=0 | - |
| demos/rosetta/34_iterator_filter/main.sa | PASS | 15.445 | link-ok | run_rc=0 | - |
| demos/rosetta/350_shl_i64_large_shift/main.sa | PASS | 13.597 | link-ok | run_rc=0 | - |
| demos/rosetta/351_divmod_family/main.sa | PASS | 11.474 | link-ok | run_rc=0 | - |
| demos/rosetta/352_band_u64_high_bits/main.sa | PASS | 10.811 | link-ok | run_rc=0 | - |
| demos/rosetta/353_ult_ugt_u64/main.sa | PASS | 11.165 | link-ok | run_rc=0 | - |
| demos/rosetta/354_neg_not_i32/main.sa | PASS | 11.868 | link-ok | run_rc=0 | - |
| demos/rosetta/355_and_or_xor_i32/main.sa | PASS | 14.150 | link-ok | run_rc=0 | - |
| demos/rosetta/356_br_null_ptr/main.sa | PASS | 10.527 | link-ok | run_rc=0 | - |
| demos/rosetta/357_br_null_nonnull/main.sa | PASS | 10.630 | link-ok | run_rc=0 | - |
| demos/rosetta/358_br_null_computed_zero/main.sa | PASS | 11.628 | link-ok | run_rc=0 | - |
| demos/rosetta/359_br_null_u64max/main.sa | PASS | 12.229 | link-ok | run_rc=0 | - |
| demos/rosetta/35_iterator_fold/main.sa | PASS | 11.791 | link-ok | run_rc=1 | - |
| demos/rosetta/360_br_null_i32_zero/main.sa | PASS | 11.056 | link-ok | run_rc=0 | - |
| demos/rosetta/361_take_basic/main.sa | PASS | 12.134 | link-ok | run_rc=0 | - |
| demos/rosetta/362_take_field/main.sa | PASS | 11.808 | link-ok | run_rc=0 | - |
| demos/rosetta/363_fence_noop/main.sa | PASS | 10.612 | link-ok | run_rc=0 | - |
| demos/rosetta/364_br_null_loaded/main.sa | PASS | 11.587 | link-ok | run_rc=0 | - |
| demos/rosetta/365_br_null_chain/main.sa | PASS | 11.393 | link-ok | run_rc=0 | - |
| demos/rosetta/366_try_unpack_const/main.sa | PASS | 14.373 | link-ok | run_rc=0 | - |
| demos/rosetta/367_try_params_arith/main.sa | PASS | 14.709 | link-ok | run_rc=0 | - |
| demos/rosetta/368_try_chained/main.sa | PASS | 11.891 | link-ok | run_rc=0 | - |
| demos/rosetta/369_try_nested_fallible/main.sa | PASS | 17.806 | link-ok | run_rc=0 | - |
| demos/rosetta/36_tuple_struct/main.sa | PASS | 12.970 | link-ok | run_rc=0 | - |
| demos/rosetta/370_try_u64_payload/main.sa | PASS | 12.826 | link-ok | run_rc=0 | - |
| demos/rosetta/371_try_in_loop/main.sa | PASS | 15.663 | link-ok | run_rc=0 | - |
| demos/rosetta/372_try_br_null_combo/main.sa | PASS | 14.260 | link-ok | run_rc=0 | - |
| demos/rosetta/373_try_mem_roundtrip/main.sa | PASS | 12.765 | link-ok | run_rc=0 | - |
| demos/rosetta/374_try_f64_payload/main.sa | PASS | 12.396 | link-ok | run_rc=0 | - |
| demos/rosetta/375_try_branchy_returns/main.sa | PASS | 10.824 | link-ok | run_rc=0 | - |
| demos/rosetta/376_mem_i8_u8/main.sa | PASS | 11.824 | link-ok | run_rc=0 | - |
| demos/rosetta/377_mem_i16_u16/main.sa | PASS | 11.068 | link-ok | run_rc=0 | - |
| demos/rosetta/378_mem_u32_i32/main.sa | PASS | 12.669 | link-ok | run_rc=0 | - |
| demos/rosetta/379_mem_f32_roundtrip/main.sa | PASS | 12.111 | link-ok | run_rc=1 | - |
| demos/rosetta/37_newtype/main.sa | PASS | 12.587 | link-ok | run_rc=0 | - |
| demos/rosetta/380_mem_f64_roundtrip/main.sa | PASS | 9.959 | link-ok | run_rc=0 | - |
| demos/rosetta/381_mem_ptr_roundtrip/main.sa | PASS | 15.659 | link-ok | run_rc=0 | - |
| demos/rosetta/382_mem_i1_roundtrip/main.sa | PASS | 19.579 | link-ok | run_rc=0 | - |
| demos/rosetta/383_zext_i8_load/main.sa | PASS | 13.332 | link-ok | run_rc=0 | - |
| demos/rosetta/384_zext_i16_load/main.sa | PASS | 12.398 | link-ok | run_rc=0 | - |
| demos/rosetta/385_sext_i8_load/main.sa | PASS | 15.558 | link-ok | run_rc=0 | - |
| demos/rosetta/386_div_u64max_by_one/main.sa | PASS | 12.557 | link-ok | run_rc=0 | - |
| demos/rosetta/387_div_i64_neg/main.sa | PASS | 11.174 | link-ok | run_rc=0 | - |
| demos/rosetta/388_rem_u64max_loaded/main.sa | PASS | 12.185 | link-ok | run_rc=0 | - |
| demos/rosetta/389_gt_u64_loaded/main.sa | PASS | 13.159 | link-ok | run_rc=0 | - |
| demos/rosetta/38_generic_struct_i32/main.sa | PASS | 12.874 | link-ok | run_rc=0 | - |
| demos/rosetta/390_shr_signed_unsigned/main.sa | PASS | 11.402 | link-ok | run_rc=0 | - |
| demos/rosetta/391_div_i32_small/main.sa | PASS | 13.388 | link-ok | run_rc=0 | - |
| demos/rosetta/392_rem_i32_neg/main.sa | PASS | 11.644 | link-ok | run_rc=0 | - |
| demos/rosetta/393_gt_i32_signed/main.sa | PASS | 11.428 | link-ok | run_rc=0 | - |
| demos/rosetta/394_div_and_chain/main.sa | PASS | 10.338 | link-ok | run_rc=0 | - |
| demos/rosetta/395_div_mixed_sign/main.sa | PASS | 11.101 | link-ok | run_rc=0 | - |
| demos/rosetta/396_trunc_narrow_family/main.sa | PASS | 12.238 | link-ok | run_rc=0 | - |
| demos/rosetta/397_trunc_i64_u64/main.sa | PASS | 13.486 | link-ok | run_rc=0 | - |
| demos/rosetta/398_bitcast_i64_ptr/main.sa | PASS | 12.297 | link-ok | run_rc=0 | - |
| demos/rosetta/399_zext_narrow_targets/main.sa | PASS | 14.224 | link-ok | run_rc=0 | - |
| demos/rosetta/39_generic_enum_i32/main.sa | PASS | 11.598 | link-ok | run_rc=0 | - |
| demos/rosetta/400_sitofp_f32_bits/main.sa | PASS | 12.076 | link-ok | run_rc=0 | - |
| demos/rosetta/401_fptosi_narrow/main.sa | PASS | 12.898 | link-ok | run_rc=0 | - |
| demos/rosetta/402_bitcast_i32_f32/main.sa | PASS | 13.431 | link-ok | run_rc=0 | - |
| demos/rosetta/403_bitcast_f32_i32/main.sa | PASS | 14.125 | link-ok | run_rc=0 | - |
| demos/rosetta/404_bitcast_f64_roundtrip/main.sa | PASS | 10.511 | link-ok | run_rc=0 | - |
| demos/rosetta/405_fneg_basic/main.sa | PASS | 14.367 | link-ok | run_rc=0 | - |
| demos/rosetta/406_fadd_basic/main.sa | PASS | 12.134 | link-ok | run_rc=0 | - |
| demos/rosetta/407_fsub_basic/main.sa | PASS | 13.863 | link-ok | run_rc=0 | - |
| demos/rosetta/408_fmul_basic/main.sa | PASS | 12.427 | link-ok | run_rc=0 | - |
| demos/rosetta/409_fdiv_basic/main.sa | PASS | 12.879 | link-ok | run_rc=0 | - |
| demos/rosetta/40_impl_block_state/main.sa | PASS | 10.908 | link-ok | run_rc=1 | - |
| demos/rosetta/410_fcmp_family/main.sa | PASS | 15.656 | link-ok | run_rc=0 | - |
| demos/rosetta/411_float_chain/main.sa | PASS | 10.992 | link-ok | run_rc=0 | - |
| demos/rosetta/412_fmul_by_zero/main.sa | PASS | 11.639 | link-ok | run_rc=0 | - |
| demos/rosetta/413_fsub_self_zero/main.sa | PASS | 12.464 | link-ok | run_rc=0 | - |
| demos/rosetta/414_fadd_loop_accum/main.sa | PASS | 11.920 | link-ok | run_rc=0 | - |
| demos/rosetta/415_fneg_add_zero/main.sa | PASS | 12.561 | link-ok | run_rc=0 | - |
| demos/rosetta/416_fallible_f64_const/main.sa | PASS | 14.912 | link-ok | run_rc=0 | - |
| demos/rosetta/417_fallible_f64_param/main.sa | PASS | 12.172 | link-ok | run_rc=0 | - |
| demos/rosetta/418_fallible_f64_nested/main.sa | PASS | 16.066 | link-ok | run_rc=0 | - |
| demos/rosetta/419_fallible_f64_branchy/main.sa | PASS | 11.015 | link-ok | run_rc=0 | - |
| demos/rosetta/41_module_imports/main.sa | PASS | 12.089 | link-ok | run_rc=0 | - |
| demos/rosetta/420_fallible_f64_chain/main.sa | PASS | 15.282 | link-ok | run_rc=0 | - |
| demos/rosetta/421_fallible_f32_basic/main.sa | PASS | 10.238 | link-ok | run_rc=0 | - |
| demos/rosetta/422_fallible_float_loop/main.sa | PASS | 14.314 | link-ok | run_rc=0 | - |
| demos/rosetta/423_fallible_mixed_int_float/main.sa | PASS | 14.579 | link-ok | run_rc=0 | - |
| demos/rosetta/424_fallible_float_cmp/main.sa | PASS | 17.337 | link-ok | run_rc=0 | - |
| demos/rosetta/425_fallible_f64_negate/main.sa | PASS | 13.345 | link-ok | run_rc=0 | - |
| demos/rosetta/426_fallible_mem_f64/main.sa | PASS | 17.155 | link-ok | run_rc=0 | - |
| demos/rosetta/427_fallible_mem_f32/main.sa | PASS | 11.778 | link-ok | run_rc=1 | - |
| demos/rosetta/428_fallible_mem_arith/main.sa | PASS | 12.521 | link-ok | run_rc=0 | - |
| demos/rosetta/429_fallible_mem_int/main.sa | PASS | 10.247 | link-ok | run_rc=0 | - |
| demos/rosetta/42_export_visibility/main.sa | PASS | 13.869 | link-ok | run_rc=0 | - |
| demos/rosetta/430_fallible_mem_two_slots/main.sa | PASS | 14.707 | link-ok | run_rc=0 | - |
| demos/rosetta/431_fallible_mem_param/main.sa | PASS | 15.655 | link-ok | run_rc=0 | - |
| demos/rosetta/432_fallible_mem_nested/main.sa | PASS | 15.597 | link-ok | run_rc=0 | - |
| demos/rosetta/433_fallible_mem_loop/main.sa | PASS | 11.478 | link-ok | run_rc=0 | - |
| demos/rosetta/434_fallible_mem_branchy/main.sa | PASS | 11.963 | link-ok | run_rc=0 | - |
| demos/rosetta/435_fallible_mem_overwrite/main.sa | PASS | 10.472 | link-ok | run_rc=0 | - |
| demos/rosetta/436_u64_pow53_exact/main.sa | PASS | 14.839 | link-ok | run_rc=0 | - |
| demos/rosetta/437_u64_pow53_plus1_even/main.sa | PASS | 13.091 | link-ok | run_rc=0 | - |
| demos/rosetta/438_u64_pow53_plus3_even/main.sa | PASS | 11.698 | link-ok | run_rc=0 | - |
| demos/rosetta/439_f32_round_half_even/main.sa | PASS | 14.628 | link-ok | run_rc=0 | - |
| demos/rosetta/43_tagged_union/main.sa | PASS | 12.121 | link-ok | run_rc=1 | - |
| demos/rosetta/440_f32_eps_visible/main.sa | PASS | 13.130 | link-ok | run_rc=0 | - |
| demos/rosetta/441_uitofp_max_u64/main.sa | PASS | 13.529 | link-ok | run_rc=0 | - |
| demos/rosetta/442_sitofp_neg_large_exact/main.sa | PASS | 13.742 | link-ok | run_rc=0 | - |
| demos/rosetta/443_fadd_absorption/main.sa | PASS | 15.540 | link-ok | run_rc=0 | - |
| demos/rosetta/444_equiv_fractions_equal/main.sa | PASS | 12.767 | link-ok | run_rc=0 | - |
| demos/rosetta/445_fneg_zero_eq/main.sa | PASS | 14.236 | link-ok | run_rc=0 | - |
| demos/rosetta/446_struct_two_f64/main.sa | PASS | 14.741 | link-ok | run_rc=0 | - |
| demos/rosetta/447_struct_tag_payload/main.sa | PASS | 12.617 | link-ok | run_rc=0 | - |
| demos/rosetta/448_struct_field_independence/main.sa | PASS | 19.788 | link-ok | run_rc=0 | - |
| demos/rosetta/449_array4_f64_sum/main.sa | PASS | 12.274 | link-ok | run_rc=0 | - |
| demos/rosetta/44_slice_iteration/main.sa | PASS | 12.345 | link-ok | run_rc=-11 | - |
| demos/rosetta/450_array2_f64_scale/main.sa | PASS | 12.439 | link-ok | run_rc=0 | - |
| demos/rosetta/451_nested_struct_sum/main.sa | PASS | 13.891 | link-ok | run_rc=0 | - |
| demos/rosetta/452_struct_f32_pair/main.sa | PASS | 11.087 | link-ok | run_rc=1 | - |
| demos/rosetta/453_struct_copy/main.sa | PASS | 12.319 | link-ok | run_rc=0 | - |
| demos/rosetta/454_struct_mixed_three/main.sa | PASS | 14.389 | link-ok | run_rc=0 | - |
| demos/rosetta/455_struct_swap_fields/main.sa | PASS | 15.286 | link-ok | run_rc=0 | - |
| demos/rosetta/456_vtable_f64_const/main.sa | PASS | 11.967 | link-ok | run_rc=-11 | - |
| demos/rosetta/457_vtable_f64_scale/main.sa | PASS | 11.970 | link-ok | run_rc=-11 | - |
| demos/rosetta/458_vtable_two_impls/main.sa | PASS | 14.516 | link-ok | run_rc=0 | - |
| demos/rosetta/459_vtable_struct_add/main.sa | PASS | 12.770 | link-ok | run_rc=-11 | - |
| demos/rosetta/45_config_merge/main.sa | PASS | 11.300 | link-ok | run_rc=0 | - |
| demos/rosetta/460_vtable_mem_spill/main.sa | PASS | 13.423 | link-ok | run_rc=1 | - |
| demos/rosetta/461_vtable_chain/main.sa | PASS | 17.118 | link-ok | run_rc=-11 | - |
| demos/rosetta/462_vtable_int_param/main.sa | PASS | 13.106 | link-ok | run_rc=-11 | - |
| demos/rosetta/463_vtable_branchy_pick/main.sa | PASS | 11.344 | link-ok | run_rc=0 | - |
| demos/rosetta/464_vtable_fallible/main.sa | PASS | 13.816 | link-ok | run_rc=-11 | - |
| demos/rosetta/465_vtable_fneg/main.sa | PASS | 13.782 | link-ok | run_rc=-11 | - |
| demos/rosetta/466_callback_register_invoke/main.sa | PASS | 14.070 | link-ok | run_rc=0 | - |
| demos/rosetta/467_callback_accum_loop/main.sa | PASS | 14.601 | link-ok | run_rc=0 | - |
| demos/rosetta/468_callback_slot_write/main.sa | PASS | 12.241 | link-ok | run_rc=1 | - |
| demos/rosetta/469_callback_chain/main.sa | PASS | 10.882 | link-ok | run_rc=0 | - |
| demos/rosetta/46_option_default/main.sa | PASS | 15.830 | link-ok | run_rc=1 | - |
| demos/rosetta/470_callback_select/main.sa | PASS | 12.028 | link-ok | run_rc=-11 | - |
| demos/rosetta/471_callback_int_float/main.sa | PASS | 15.113 | link-ok | run_rc=0 | - |
| demos/rosetta/472_callback_f32_double/main.sa | PASS | 13.816 | link-ok | run_rc=0 | - |
| demos/rosetta/473_callback_nested_invoke/main.sa | PASS | 13.158 | link-ok | run_rc=0 | - |
| demos/rosetta/474_callback_signed_branch/main.sa | PASS | 15.231 | link-ok | run_rc=0 | - |
| demos/rosetta/475_callback_const_producer/main.sa | PASS | 16.463 | link-ok | run_rc=0 | - |
| demos/rosetta/476_const_float/consumer/float_consumer.sa | HOST | 19.920 | ld | undefined: main,float_const_value | - |
| demos/rosetta/476_const_float/impl/float_const_impl.sa | HOST | 12.939 | ld | undefined: main | - |
| demos/rosetta/476_const_float/main.sa | HOST | 14.496 | ld | undefined: float_consumer_value | - |
| demos/rosetta/477_error_map_float/bridge/error_float_map.sa | HOST | 11.334 | ld | undefined: main | - |
| demos/rosetta/477_error_map_float/consumer/error_float_consumer.sa | HOST | 13.360 | ld | undefined: main,map_code_to_float | - |
| demos/rosetta/477_error_map_float/main.sa | HOST | 17.031 | ld | undefined: error_float_consumer_value | - |
| demos/rosetta/478_vtable_export_float/bridge/float_vtable.sa | HOST | 14.159 | ld | undefined: main | - |
| demos/rosetta/478_vtable_export_float/consumer/float_vtable_consumer.sa | HOST | 13.771 | ld | undefined: main,FLOAT_VT | - |
| demos/rosetta/478_vtable_export_float/main.sa | HOST | 11.754 | ld | undefined: float_vtable_consumer_value | - |
| demos/rosetta/479_ownership_float/bridge/ownership_float_bridge.sa | HOST | 13.347 | ld | undefined: main | - |
| demos/rosetta/479_ownership_float/consumer/ownership_float_consumer.sa | HOST | 15.358 | ld | undefined: main,make_float_slot | - |
| demos/rosetta/479_ownership_float/main.sa | HOST | 14.227 | ld | undefined: ownership_float_consumer_value | - |
| demos/rosetta/47_tuple_swap/main.sa | PASS | 11.218 | link-ok | run_rc=0 | - |
| demos/rosetta/480_callback_reg_float/bridge/callback_float_vtable.sa | HOST | 11.658 | ld | undefined: main | - |
| demos/rosetta/480_callback_reg_float/consumer/callback_float_consumer.sa | HOST | 15.492 | ld | undefined: main,CALLBACK_FLOAT_VT | - |
| demos/rosetta/480_callback_reg_float/main.sa | HOST | 11.640 | ld | undefined: callback_float_consumer_value | - |
| demos/rosetta/481_opaque_float/bridge/opaque_float_bridge.sa | HOST | 12.110 | ld | undefined: main | - |
| demos/rosetta/481_opaque_float/consumer/opaque_float_consumer.sa | HOST | 23.503 | ld | undefined: main,opaque_float_bridge_value | - |
| demos/rosetta/481_opaque_float/main.sa | HOST | 11.917 | ld | undefined: opaque_float_consumer_value | - |
| demos/rosetta/482_const_f32_float/consumer/float32_consumer.sa | HOST | 12.843 | ld | undefined: main,float32_const_value | - |
| demos/rosetta/482_const_f32_float/impl/float32_const_impl.sa | HOST | 12.127 | ld | undefined: main | - |
| demos/rosetta/482_const_f32_float/main.sa | HOST | 12.767 | ld | undefined: float32_consumer_value | - |
| demos/rosetta/483_impl_arith_float/consumer/impl_arith_consumer.sa | HOST | 17.574 | ld | undefined: main,impl_arith_value | - |
| demos/rosetta/483_impl_arith_float/impl/impl_arith.sa | HOST | 11.368 | ld | undefined: main | - |
| demos/rosetta/483_impl_arith_float/main.sa | HOST | 12.189 | ld | undefined: impl_arith_consumer_value | - |
| demos/rosetta/484_error_fallback_float/bridge/error_float_map.sa | HOST | 12.560 | ld | undefined: main | - |
| demos/rosetta/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | HOST | 11.609 | ld | undefined: main,map_code_to_float | - |
| demos/rosetta/484_error_fallback_float/main.sa | HOST | 12.950 | ld | undefined: error_float_fallback_consumer_value | - |
| demos/rosetta/485_vtable_param_float/bridge/param_vtable.sa | HOST | 12.501 | ld | undefined: main | - |
| demos/rosetta/485_vtable_param_float/consumer/param_vtable_consumer.sa | HOST | 11.471 | ld | undefined: main,PARAM_VT | - |
| demos/rosetta/485_vtable_param_float/main.sa | HOST | 13.293 | ld | undefined: param_vtable_consumer_value | - |
| demos/rosetta/486_diamond_shared_leaf/left/a.sa | HOST | 14.085 | ld | undefined: main,leaf_value | - |
| demos/rosetta/486_diamond_shared_leaf/main.sa | HOST | 11.699 | ld | undefined: a_value,b_value | - |
| demos/rosetta/486_diamond_shared_leaf/right/b.sa | HOST | 13.318 | ld | undefined: main,leaf_value | - |
| demos/rosetta/486_diamond_shared_leaf/shared/leaf.sa | HOST | 17.249 | ld | undefined: main | - |
| demos/rosetta/487_four_level_chain/l1/a.sa | HOST | 11.287 | ld | undefined: main,b_value | - |
| demos/rosetta/487_four_level_chain/l1/l2/b.sa | HOST | 12.902 | ld | undefined: main,c_value | - |
| demos/rosetta/487_four_level_chain/l1/l2/l3/c.sa | HOST | 12.132 | ld | undefined: main,seed_value | - |
| demos/rosetta/487_four_level_chain/l1/l2/l3/l4/seed.sa | HOST | 15.523 | ld | undefined: main | - |
| demos/rosetta/487_four_level_chain/main.sa | HOST | 10.998 | ld | undefined: a_value | - |
| demos/rosetta/488_sibling_cross_import/east/alpha.sa | HOST | 12.163 | ld | undefined: main,beta_value | - |
| demos/rosetta/488_sibling_cross_import/main.sa | HOST | 17.650 | ld | undefined: alpha_value | - |
| demos/rosetta/488_sibling_cross_import/west/beta.sa | HOST | 12.894 | ld | undefined: main | - |
| demos/rosetta/489_same_basename_isolation/bar/common.sa | HOST | 11.243 | ld | undefined: main | - |
| demos/rosetta/489_same_basename_isolation/foo/common.sa | HOST | 11.341 | ld | undefined: main | - |
| demos/rosetta/489_same_basename_isolation/main.sa | HOST | 13.623 | ld | undefined: foo_common_value,bar_common_value | - |
| demos/rosetta/48_generic_pair/main.sa | PASS | 12.228 | link-ok | run_rc=0 | - |
| demos/rosetta/490_barrel_three_leaves/main.sa | HOST | 10.610 | ld | undefined: barrel_value | - |
| demos/rosetta/490_barrel_three_leaves/parts/a.sa | HOST | 14.347 | ld | undefined: main | - |
| demos/rosetta/490_barrel_three_leaves/parts/b.sa | HOST | 14.076 | ld | undefined: main | - |
| demos/rosetta/490_barrel_three_leaves/parts/c.sa | HOST | 12.177 | ld | undefined: main | - |
| demos/rosetta/490_barrel_three_leaves/parts/index.sa | HOST | 11.928 | ld | undefined: main,part_a,part_b,part_c | - |
| demos/rosetta/491_shared_layout_two_bridges/consumer/sum.sa | HOST | 10.924 | ld | undefined: main,left_write,right_write | - |
| demos/rosetta/491_shared_layout_two_bridges/left/bridge.sa | HOST | 12.533 | ld | undefined: main | - |
| demos/rosetta/491_shared_layout_two_bridges/main.sa | HOST | 12.916 | ld | undefined: consumer_sum | - |
| demos/rosetta/491_shared_layout_two_bridges/right/bridge.sa | HOST | 19.690 | ld | undefined: main | - |
| demos/rosetta/492_stateful_shared_module/adder/adder.sa | HOST | 13.290 | ld | undefined: main | - |
| demos/rosetta/492_stateful_shared_module/main.sa | HOST | 12.151 | ld | undefined: make_acc,acc_add | - |
| demos/rosetta/492_stateful_shared_module/maker/maker.sa | HOST | 15.358 | ld | undefined: main | - |
| demos/rosetta/493_float_deep_chain/f1/f2/f3/seed.sa | HOST | 11.307 | ld | undefined: main | - |
| demos/rosetta/493_float_deep_chain/f1/f2/mid.sa | HOST | 15.329 | ld | undefined: main,seed_value | - |
| demos/rosetta/493_float_deep_chain/f1/top.sa | HOST | 11.197 | ld | undefined: main,mid_value | - |
| demos/rosetta/493_float_deep_chain/main.sa | HOST | 13.247 | ld | undefined: top_value | - |
| demos/rosetta/494_versioned_float_iface/main.sa | HOST | 13.310 | ld | undefined: versioned_float_value | - |
| demos/rosetta/494_versioned_float_iface/versions/index.sa | HOST | 10.872 | ld | undefined: main,v1_float_value,v2_float_value | - |
| demos/rosetta/494_versioned_float_iface/versions/v1/float_v1.sa | HOST | 12.341 | ld | undefined: main | - |
| demos/rosetta/494_versioned_float_iface/versions/v2/float_v2.sa | HOST | 15.935 | ld | undefined: main | - |
| demos/rosetta/495_fanout_three_leaves/fan/a.sa | HOST | 13.899 | ld | undefined: main | - |
| demos/rosetta/495_fanout_three_leaves/fan/b.sa | HOST | 13.846 | ld | undefined: main | - |
| demos/rosetta/495_fanout_three_leaves/fan/c.sa | HOST | 11.500 | ld | undefined: main | - |
| demos/rosetta/495_fanout_three_leaves/main.sa | HOST | 18.277 | ld | undefined: fan_a,fan_b,fan_c | - |
| demos/rosetta/496_npm_os_totalmem/main.sa | HOST | 10.565 | ld | undefined: npm_totalmem | - |
| demos/rosetta/497_npm_os_parallelism/main.sa | HOST | 10.771 | ld | undefined: npm_parallelism | - |
| demos/rosetta/498_npm_path_isabs/main.sa | HOST | 16.887 | ld | undefined: npm_isabs | - |
| demos/rosetta/499_npm_util_isequal/main.sa | HOST | 10.770 | ld | undefined: npm_iseq | - |
| demos/rosetta/49_pipeline_map/main.sa | PASS | 13.824 | link-ok | run_rc=0 | - |
| demos/rosetta/500_npm_ns_isabs/main.sa | HOST | 10.835 | ld | undefined: npm_ns_isabs | - |
| demos/rosetta/501_npm_ns_isequal/main.sa | HOST | 10.105 | ld | undefined: npm_ns_iseq | - |
| demos/rosetta/502_bare_crossdir_import_reject/east/alpha.sa | HOST | 10.559 | ld | undefined: main,beta_value | - |
| demos/rosetta/502_bare_crossdir_import_reject/main.sa | HOST | 13.323 | ld | undefined: alpha_value | - |
| demos/rosetta/502_bare_crossdir_import_reject/west/beta.sa | HOST | 11.623 | ld | undefined: main | - |
| demos/rosetta/503_macro_fadd_emit/main.sa | PASS | 13.305 | link-ok | run_rc=0 | - |
| demos/rosetta/504_macro_fdiv_const/main.sa | PASS | 16.774 | link-ok | run_rc=0 | - |
| demos/rosetta/505_macro_chain_float/main.sa | PASS | 10.418 | link-ok | run_rc=0 | - |
| demos/rosetta/506_rep_fadd_accum/main.sa | PASS | 11.626 | link-ok | run_rc=0 | - |
| demos/rosetta/507_macro_fcmp_guard/main.sa | PASS | 14.112 | link-ok | run_rc=0 | - |
| demos/rosetta/508_macro_double_twice/main.sa | PASS | 10.547 | link-ok | run_rc=0 | - |
| demos/rosetta/509_macro_f32_conv/main.sa | PASS | 10.476 | link-ok | run_rc=0 | - |
| demos/rosetta/50_error_chain/main.sa | PASS | 15.932 | link-ok | run_rc=56 | - |
| demos/rosetta/510_macro_branchy_float/main.sa | PASS | 19.085 | link-ok | run_rc=0 | - |
| demos/rosetta/511_macro_mem_float/main.sa | PASS | 11.189 | link-ok | run_rc=0 | - |
| demos/rosetta/512_chain3_int/a/val.sa | HOST | 13.290 | ld | undefined: main | - |
| demos/rosetta/512_chain3_int/b/mid.sa | HOST | 20.114 | ld | undefined: main,chain_a | - |
| demos/rosetta/512_chain3_int/c/top.sa | HOST | 15.513 | ld | undefined: main,chain_b | - |
| demos/rosetta/512_chain3_int/main.sa | HOST | 12.412 | ld | undefined: chain_c | - |
| demos/rosetta/513_diamond_fallible/left/a.sa | HOST | 11.637 | ld | undefined: main,shared_base | - |
| demos/rosetta/513_diamond_fallible/main.sa | HOST | 11.848 | ld | undefined: left_value,right_value | - |
| demos/rosetta/513_diamond_fallible/right/b.sa | HOST | 13.998 | ld | undefined: main,shared_base | - |
| demos/rosetta/513_diamond_fallible/shared/base.sa | HOST | 10.935 | ld | undefined: main | - |
| demos/rosetta/514_barrel_fallible/main.sa | HOST | 12.803 | ld | undefined: barrel_sum | - |
| demos/rosetta/514_barrel_fallible/parts/a.sa | HOST | 11.240 | ld | undefined: main | - |
| demos/rosetta/514_barrel_fallible/parts/b.sa | HOST | 11.478 | ld | undefined: main | - |
| demos/rosetta/514_barrel_fallible/parts/c.sa | HOST | 11.366 | ld | undefined: main | - |
| demos/rosetta/514_barrel_fallible/parts/index.sa | HOST | 11.387 | ld | undefined: main,part_a,part_b,part_c | - |
| demos/rosetta/515_branchy_fallible/big/big.sa | HOST | 16.992 | ld | undefined: main | - |
| demos/rosetta/515_branchy_fallible/main.sa | HOST | 11.007 | ld | undefined: pick_value | - |
| demos/rosetta/515_branchy_fallible/picker/pick.sa | HOST | 11.701 | ld | undefined: main,small_value,big_value | - |
| demos/rosetta/515_branchy_fallible/small/small.sa | HOST | 9.664 | ld | undefined: main | - |
| demos/rosetta/516_loop_fallible/main.sa | HOST | 12.031 | ld | undefined: step_once | - |
| demos/rosetta/516_loop_fallible/step/step.sa | HOST | 11.202 | ld | undefined: main | - |
| demos/rosetta/517_code_map/bridge/map.sa | HOST | 16.655 | ld | undefined: main | - |
| demos/rosetta/517_code_map/consumer/consume.sa | HOST | 11.708 | ld | undefined: main,map_code | - |
| demos/rosetta/517_code_map/main.sa | HOST | 19.397 | ld | undefined: mapped_value | - |
| demos/rosetta/518_nested3_fallible/l1/l2/l3/seed.sa | HOST | 14.979 | ld | undefined: main | - |
| demos/rosetta/518_nested3_fallible/l1/l2/mid.sa | HOST | 17.530 | ld | undefined: main,l3_value | - |
| demos/rosetta/518_nested3_fallible/l1/top.sa | HOST | 14.864 | ld | undefined: main,l2_value | - |
| demos/rosetta/518_nested3_fallible/main.sa | HOST | 12.610 | ld | undefined: l1_value | - |
| demos/rosetta/519_vtable_fallible_split/bridge/vt.sa | HOST | 14.670 | ld | undefined: main | - |
| demos/rosetta/519_vtable_fallible_split/consumer/consume.sa | HOST | 11.692 | ld | undefined: main,FALL_VT | - |
| demos/rosetta/519_vtable_fallible_split/main.sa | HOST | 12.340 | ld | undefined: consume_value | - |
| demos/rosetta/51_refcount/main.sa | PASS | 13.222 | link-ok | run_rc=1 | - |
| demos/rosetta/520_mem_fallible_split/bridge/maker.sa | HOST | 14.637 | ld | undefined: main | - |
| demos/rosetta/520_mem_fallible_split/consumer/reader.sa | HOST | 13.756 | ld | undefined: main,make_slot | - |
| demos/rosetta/520_mem_fallible_split/main.sa | HOST | 16.701 | ld | undefined: read_slot | - |
| demos/rosetta/521_callback_fallible_split/bridge/cb.sa | HOST | 13.320 | ld | undefined: main | - |
| demos/rosetta/521_callback_fallible_split/consumer/invoke.sa | HOST | 10.680 | ld | undefined: main,CB_VT | - |
| demos/rosetta/521_callback_fallible_split/main.sa | HOST | 13.007 | ld | undefined: invoke_add | - |
| demos/rosetta/522_codeval_encode/main.sa | PASS | 13.320 | link-ok | run_rc=0 | - |
| demos/rosetta/523_codeval_error/main.sa | PASS | 13.410 | link-ok | run_rc=0 | - |
| demos/rosetta/524_codeval_chain3/main.sa | PASS | 11.638 | link-ok | run_rc=-7 | - |
| demos/rosetta/525_range_guard_code/main.sa | PASS | 10.760 | link-ok | run_rc=0 | - |
| demos/rosetta/526_loop_code_check/main.sa | PASS | 11.334 | link-ok | run_rc=0 | - |
| demos/rosetta/527_f32_codeval/main.sa | PASS | 10.341 | link-ok | run_rc=1 | - |
| demos/rosetta/528_cmp_codes/main.sa | PASS | 11.857 | link-ok | run_rc=0 | - |
| demos/rosetta/529_precision_code/main.sa | PASS | 14.121 | link-ok | run_rc=0 | - |
| demos/rosetta/52_queue_rotate/main.sa | PASS | 11.260 | link-ok | run_rc=0 | - |
| demos/rosetta/530_vtable_codeval/main.sa | PASS | 12.876 | link-ok | run_rc=1 | - |
| demos/rosetta/531_branchy_codeval/main.sa | PASS | 14.683 | link-ok | run_rc=0 | - |
| demos/rosetta/532_chain3_codeval/main.sa | PASS | 18.559 | link-ok | run_rc=0 | - |
| demos/rosetta/533_diamond_codeval/main.sa | PASS | 20.556 | link-ok | run_rc=0 | - |
| demos/rosetta/534_barrel_codeval/main.sa | PASS | 14.537 | link-ok | run_rc=0 | - |
| demos/rosetta/535_branchy_int_code/main.sa | PASS | 9.543 | link-ok | run_rc=0 | - |
| demos/rosetta/536_loop_accum_code/main.sa | PASS | 11.526 | link-ok | run_rc=0 | - |
| demos/rosetta/537_struct_codeval/main.sa | PASS | 11.705 | link-ok | run_rc=0 | - |
| demos/rosetta/538_vtable_pair_code/main.sa | PASS | 11.697 | link-ok | run_rc=1 | - |
| demos/rosetta/539_callback_codeval/main.sa | PASS | 12.919 | link-ok | run_rc=0 | - |
| demos/rosetta/53_cache_hits/main.sa | PASS | 13.439 | link-ok | run_rc=1 | - |
| demos/rosetta/540_mem_spill_codeval/main.sa | PASS | 11.935 | link-ok | run_rc=0 | - |
| demos/rosetta/541_fallible_codeval/main.sa | PASS | 15.446 | link-ok | run_rc=0 | - |
| demos/rosetta/542_int_add_code/main.sa | PASS | 15.152 | link-ok | run_rc=0 | - |
| demos/rosetta/543_int_mul_code/main.sa | PASS | 11.786 | link-ok | run_rc=0 | - |
| demos/rosetta/544_fcmp_lt_code/main.sa | PASS | 13.288 | link-ok | run_rc=0 | - |
| demos/rosetta/545_fcmp_gt_code/main.sa | PASS | 16.253 | link-ok | run_rc=0 | - |
| demos/rosetta/546_struct_triple_code/main.sa | PASS | 16.009 | link-ok | run_rc=0 | - |
| demos/rosetta/547_loop_sum_code/main.sa | PASS | 11.068 | link-ok | run_rc=0 | - |
| demos/rosetta/548_vtable_store_code/main.sa | PASS | 13.025 | link-ok | run_rc=1 | - |
| demos/rosetta/549_callback_add_code/main.sa | PASS | 13.763 | link-ok | run_rc=0 | - |
| demos/rosetta/54_mem_fill/main.sa | HOST | 17.067 | ld | undefined: sa_mem_set | - |
| demos/rosetta/550_mem_pair_code/main.sa | PASS | 12.953 | link-ok | run_rc=0 | - |
| demos/rosetta/551_branchy_fallible_code/main.sa | PASS | 10.354 | link-ok | run_rc=0 | - |
| demos/rosetta/552_nested_call_code/main.sa | PASS | 12.646 | link-ok | run_rc=0 | - |
| demos/rosetta/553_mem_copy_code/main.sa | PASS | 11.079 | link-ok | run_rc=0 | - |
| demos/rosetta/554_float_sub_code/main.sa | PASS | 12.699 | link-ok | run_rc=0 | - |
| demos/rosetta/555_int_sub_code/main.sa | PASS | 12.617 | link-ok | run_rc=0 | - |
| demos/rosetta/556_float_mul_code/main.sa | PASS | 10.737 | link-ok | run_rc=0 | - |
| demos/rosetta/557_and_chain_code/main.sa | PASS | 12.977 | link-ok | run_rc=0 | - |
| demos/rosetta/558_struct_offset_code/main.sa | PASS | 13.329 | link-ok | run_rc=0 | - |
| demos/rosetta/559_loop_break_code/main.sa | PASS | 14.713 | link-ok | run_rc=0 | - |
| demos/rosetta/55_builder_pattern/main.sa | PASS | 11.100 | link-ok | run_rc=0 | - |
| demos/rosetta/560_vtable_dual_code/main.sa | PASS | 16.846 | link-ok | run_rc=0 | - |
| demos/rosetta/561_fallible_chain_code/main.sa | PASS | 11.113 | link-ok | run_rc=0 | - |
| demos/rosetta/562_slt_code/main.sa | PASS | 13.367 | link-ok | run_rc=0 | - |
| demos/rosetta/563_float_eq_code/main.sa | PASS | 17.912 | link-ok | run_rc=0 | - |
| demos/rosetta/564_branchy_pick_code/main.sa | PASS | 10.721 | link-ok | run_rc=0 | - |
| demos/rosetta/565_chain4_code/main.sa | PASS | 10.921 | link-ok | run_rc=0 | - |
| demos/rosetta/566_struct_quad_code/main.sa | PASS | 11.036 | link-ok | run_rc=0 | - |
| demos/rosetta/567_loop_step_code/main.sa | PASS | 11.740 | link-ok | run_rc=0 | - |
| demos/rosetta/568_vtable_calc_code/main.sa | PASS | 21.267 | link-ok | run_rc=0 | - |
| demos/rosetta/569_callback_pair_code/main.sa | PASS | 11.288 | link-ok | run_rc=0 | - |
| demos/rosetta/56_state_machine/main.sa | PASS | 11.575 | link-ok | run_rc=0 | - |
| demos/rosetta/570_mem_float_pair/main.sa | PASS | 12.601 | link-ok | run_rc=0 | - |
| demos/rosetta/571_error_path_code/main.sa | PASS | 12.014 | link-ok | run_rc=0 | - |
| demos/rosetta/572_int_add2_code/main.sa | PASS | 17.311 | link-ok | run_rc=0 | - |
| demos/rosetta/573_float_div_code/main.sa | PASS | 13.975 | link-ok | run_rc=0 | - |
| demos/rosetta/574_nested2_code/main.sa | PASS | 12.480 | link-ok | run_rc=0 | - |
| demos/rosetta/575_branchy_zero_code/main.sa | PASS | 14.446 | link-ok | run_rc=0 | - |
| demos/rosetta/576_struct_two_code/main.sa | PASS | 13.435 | link-ok | run_rc=0 | - |
| demos/rosetta/577_loop_countdown_code/main.sa | PASS | 12.176 | link-ok | run_rc=0 | - |
| demos/rosetta/578_vtable_add2_code/main.sa | PASS | 11.630 | link-ok | run_rc=0 | - |
| demos/rosetta/579_callback_const_code/main.sa | PASS | 15.502 | link-ok | run_rc=0 | - |
| demos/rosetta/57_event_loop/main.sa | PASS | 12.942 | link-ok | run_rc=0 | - |
| demos/rosetta/580_mem_f64_code/main.sa | PASS | 12.911 | link-ok | run_rc=0 | - |
| demos/rosetta/581_guard_ok_code/main.sa | PASS | 10.813 | link-ok | run_rc=0 | - |
| demos/rosetta/582_int_mul2_code/main.sa | PASS | 17.355 | link-ok | run_rc=0 | - |
| demos/rosetta/583_float_add_code/main.sa | PASS | 11.818 | link-ok | run_rc=0 | - |
| demos/rosetta/584_chain5_code/main.sa | PASS | 11.525 | link-ok | run_rc=0 | - |
| demos/rosetta/585_branchy_neg_code/main.sa | PASS | 10.484 | link-ok | run_rc=0 | - |
| demos/rosetta/586_struct_sum_code/main.sa | PASS | 12.094 | link-ok | run_rc=0 | - |
| demos/rosetta/587_loop_accum2_code/main.sa | PASS | 12.194 | link-ok | run_rc=0 | - |
| demos/rosetta/588_vtable_sub_code/main.sa | PASS | 11.845 | link-ok | run_rc=0 | - |
| demos/rosetta/589_callback_add3_code/main.sa | PASS | 15.058 | link-ok | run_rc=0 | - |
| demos/rosetta/58_borrow_update/main.sa | PASS | 17.797 | link-ok | run_rc=1 | - |
| demos/rosetta/590_mem_i64_pair/main.sa | PASS | 20.550 | link-ok | run_rc=0 | - |
| demos/rosetta/591_fallible_ok_code/main.sa | PASS | 15.375 | link-ok | run_rc=0 | - |
| demos/rosetta/592_int_sub2_code/main.sa | PASS | 11.620 | link-ok | run_rc=0 | - |
| demos/rosetta/593_float_neg_code/main.sa | PASS | 12.619 | link-ok | run_rc=0 | - |
| demos/rosetta/594_nested3_code/main.sa | PASS | 11.108 | link-ok | run_rc=0 | - |
| demos/rosetta/595_branchy_two_code/main.sa | PASS | 15.063 | link-ok | run_rc=0 | - |
| demos/rosetta/596_struct_ptr_code/main.sa | PASS | 12.654 | link-ok | run_rc=0 | - |
| demos/rosetta/597_loop_sum3_code/main.sa | PASS | 12.980 | link-ok | run_rc=0 | - |
| demos/rosetta/598_vtable_mul_code/main.sa | PASS | 11.694 | link-ok | run_rc=0 | - |
| demos/rosetta/599_callback_sub_code/main.sa | PASS | 17.085 | link-ok | run_rc=0 | - |
| demos/rosetta/59_method_counter/main.sa | PASS | 11.619 | link-ok | run_rc=1 | - |
| demos/rosetta/600_mem_struct_code/main.sa | PASS | 15.064 | link-ok | run_rc=0 | - |
| demos/rosetta/601_chain_fallible_code/main.sa | PASS | 13.330 | link-ok | run_rc=0 | - |
| demos/rosetta/602_int_add3_code/main.sa | PASS | 12.779 | link-ok | run_rc=0 | - |
| demos/rosetta/603_float_mul2_code/main.sa | PASS | 12.303 | link-ok | run_rc=0 | - |
| demos/rosetta/604_chain2_code/main.sa | PASS | 13.582 | link-ok | run_rc=0 | - |
| demos/rosetta/605_branchy_three_code/main.sa | PASS | 10.099 | link-ok | run_rc=0 | - |
| demos/rosetta/606_struct_max_code/main.sa | PASS | 21.449 | link-ok | run_rc=0 | - |
| demos/rosetta/607_loop_double_code/main.sa | PASS | 16.935 | link-ok | run_rc=0 | - |
| demos/rosetta/608_vtable_neg_code/main.sa | PASS | 14.251 | link-ok | run_rc=1 | - |
| demos/rosetta/609_callback_mul_code/main.sa | PASS | 16.555 | link-ok | run_rc=0 | - |
| demos/rosetta/60_enum_branch/main.sa | PASS | 12.238 | link-ok | run_rc=0 | - |
| demos/rosetta/610_mem_zero_code/main.sa | PASS | 16.674 | link-ok | run_rc=0 | - |
| demos/rosetta/611_step_ok_code/main.sa | PASS | 15.998 | link-ok | run_rc=0 | - |
| demos/rosetta/612_int_add4_code/main.sa | PASS | 15.461 | link-ok | run_rc=0 | - |
| demos/rosetta/613_float_sub2_code/main.sa | PASS | 11.215 | link-ok | run_rc=0 | - |
| demos/rosetta/614_chain6_code/main.sa | PASS | 13.127 | link-ok | run_rc=0 | - |
| demos/rosetta/615_branchy_four_code/main.sa | PASS | 14.498 | link-ok | run_rc=0 | - |
| demos/rosetta/616_struct_min_code/main.sa | PASS | 11.598 | link-ok | run_rc=0 | - |
| demos/rosetta/617_loop_stride_code/main.sa | PASS | 11.839 | link-ok | run_rc=0 | - |
| demos/rosetta/618_vtable_id_code/main.sa | PASS | 12.075 | link-ok | run_rc=0 | - |
| demos/rosetta/619_callback_max_code/main.sa | PASS | 11.652 | link-ok | run_rc=0 | - |
| demos/rosetta/61_thread_pool/main.sa | PASS | 11.948 | link-ok | run_rc=0 | - |
| demos/rosetta/620_mem_fill_code/main.sa | PASS | 11.506 | link-ok | run_rc=0 | - |
| demos/rosetta/621_guard_chain_code/main.sa | PASS | 16.854 | link-ok | run_rc=0 | - |
| demos/rosetta/622_int_add5_code/main.sa | PASS | 13.793 | link-ok | run_rc=0 | - |
| demos/rosetta/623_float_div2_code/main.sa | PASS | 13.634 | link-ok | run_rc=0 | - |
| demos/rosetta/624_chain7_code/main.sa | PASS | 10.498 | link-ok | run_rc=0 | - |
| demos/rosetta/625_branchy_five_code/main.sa | PASS | 12.238 | link-ok | run_rc=0 | - |
| demos/rosetta/626_struct_avg_code/main.sa | PASS | 15.198 | link-ok | run_rc=0 | - |
| demos/rosetta/627_loop_prod_code/main.sa | PASS | 13.012 | link-ok | run_rc=0 | - |
| demos/rosetta/628_vtable_add3_code/main.sa | PASS | 11.349 | link-ok | run_rc=0 | - |
| demos/rosetta/629_callback_id_code/main.sa | PASS | 9.945 | link-ok | run_rc=0 | - |
| demos/rosetta/62_channel_pingpong/main.sa | PASS | 11.285 | link-ok | run_rc=0 | - |
| demos/rosetta/630_mem_swap_code/main.sa | PASS | 13.274 | link-ok | run_rc=0 | - |
| demos/rosetta/631_ok_chain4_code/main.sa | PASS | 10.828 | link-ok | run_rc=0 | - |
| demos/rosetta/632_int_add6_code/main.sa | PASS | 10.746 | link-ok | run_rc=0 | - |
| demos/rosetta/633_float_eq2_code/main.sa | PASS | 14.367 | link-ok | run_rc=0 | - |
| demos/rosetta/634_chain8_code/main.sa | PASS | 11.785 | link-ok | run_rc=0 | - |
| demos/rosetta/635_branchy_six_code/main.sa | PASS | 14.803 | link-ok | run_rc=0 | - |
| demos/rosetta/636_struct_diff_code/main.sa | PASS | 14.063 | link-ok | run_rc=0 | - |
| demos/rosetta/637_loop_even_code/main.sa | PASS | 15.831 | link-ok | run_rc=0 | - |
| demos/rosetta/638_vtable_sub2_code/main.sa | PASS | 10.989 | link-ok | run_rc=0 | - |
| demos/rosetta/639_callback_div_code/main.sa | PASS | 15.210 | link-ok | run_rc=0 | - |
| demos/rosetta/63_router_table/main.sa | PASS | 13.454 | link-ok | run_rc=1 | - |
| demos/rosetta/640_mem_copy2_code/main.sa | PASS | 10.644 | link-ok | run_rc=0 | - |
| demos/rosetta/641_step_chain_code/main.sa | PASS | 11.308 | link-ok | run_rc=0 | - |
| demos/rosetta/642_int_add7_code/main.sa | PASS | 13.794 | link-ok | run_rc=0 | - |
| demos/rosetta/643_float_gt2_code/main.sa | PASS | 11.845 | link-ok | run_rc=0 | - |
| demos/rosetta/644_chain9_code/main.sa | PASS | 12.084 | link-ok | run_rc=0 | - |
| demos/rosetta/645_branchy_seven_code/main.sa | PASS | 13.199 | link-ok | run_rc=0 | - |
| demos/rosetta/646_struct_inc_code/main.sa | PASS | 13.054 | link-ok | run_rc=0 | - |
| demos/rosetta/647_loop_squares_code/main.sa | PASS | 12.411 | link-ok | run_rc=0 | - |
| demos/rosetta/648_vtable_double_code/main.sa | PASS | 13.004 | link-ok | run_rc=0 | - |
| demos/rosetta/649_callback_neg_code/main.sa | PASS | 11.960 | link-ok | run_rc=0 | - |
| demos/rosetta/64_file_manifest/main.sa | PASS | 24.297 | link-ok | run_rc=0 | - |
| demos/rosetta/650_mem_table_code/main.sa | PASS | 11.404 | link-ok | run_rc=0 | - |
| demos/rosetta/651_mixed_chain_code/main.sa | PASS | 11.432 | link-ok | run_rc=0 | - |
| demos/rosetta/652_shadow_fn_code/main.sa | PASS | 13.841 | link-ok | run_rc=0 | - |
| demos/rosetta/653_float_lt2_code/main.sa | PASS | 11.156 | link-ok | run_rc=0 | - |
| demos/rosetta/654_deep10_code/main.sa | PASS | 12.673 | link-ok | run_rc=0 | - |
| demos/rosetta/655_branchy_eight_code/main.sa | PASS | 21.655 | link-ok | run_rc=0 | - |
| demos/rosetta/656_struct_swap_code/main.sa | PASS | 12.131 | link-ok | run_rc=0 | - |
| demos/rosetta/657_loop_fib_code/main.sa | PASS | 12.546 | link-ok | run_rc=0 | - |
| demos/rosetta/658_vtable_load_code/main.sa | PASS | 16.206 | link-ok | run_rc=1 | - |
| demos/rosetta/659_callback_add4_code/main.sa | PASS | 11.817 | link-ok | run_rc=0 | - |
| demos/rosetta/65_job_scheduler/main.sa | PASS | 11.760 | link-ok | run_rc=0 | - |
| demos/rosetta/660_mem_grow_code/main.sa | PASS | 10.315 | link-ok | run_rc=0 | - |
| demos/rosetta/661_allok_chain_code/main.sa | PASS | 12.984 | link-ok | run_rc=0 | - |
| demos/rosetta/662_dollar_fn_code/main.sa | PASS | 14.966 | link-ok | run_rc=0 | - |
| demos/rosetta/663_float_le_code/main.sa | PASS | 13.549 | link-ok | run_rc=0 | - |
| demos/rosetta/664_wide11_code/main.sa | PASS | 14.438 | link-ok | run_rc=0 | - |
| demos/rosetta/665_branchy_nine_code/main.sa | PASS | 16.690 | link-ok | run_rc=0 | - |
| demos/rosetta/666_struct_zero_code/main.sa | PASS | 16.649 | link-ok | run_rc=0 | - |
| demos/rosetta/667_loop_collatz_code/main.sa | PASS | 10.601 | link-ok | run_rc=0 | - |
| demos/rosetta/668_vtable_pair2_code/main.sa | PASS | 13.593 | link-ok | run_rc=0 | - |
| demos/rosetta/669_callback_or_code/main.sa | PASS | 14.215 | link-ok | run_rc=0 | - |
| demos/rosetta/66_actor_mailbox/main.sa | PASS | 10.064 | link-ok | run_rc=0 | - |
| demos/rosetta/670_mem_stack_code/main.sa | PASS | 15.323 | link-ok | run_rc=0 | - |
| demos/rosetta/671_final_chain_code/main.sa | PASS | 12.687 | link-ok | run_rc=0 | - |
| demos/rosetta/672_int_add8_code/main.sa | PASS | 13.703 | link-ok | run_rc=0 | - |
| demos/rosetta/673_float_sub3_code/main.sa | PASS | 14.294 | link-ok | run_rc=0 | - |
| demos/rosetta/674_chain12_code/main.sa | PASS | 17.914 | link-ok | run_rc=0 | - |
| demos/rosetta/675_branchy_ten_code/main.sa | PASS | 11.622 | link-ok | run_rc=0 | - |
| demos/rosetta/676_struct_neg_code/main.sa | PASS | 14.205 | link-ok | run_rc=0 | - |
| demos/rosetta/677_loop_sum4_code/main.sa | PASS | 13.103 | link-ok | run_rc=0 | - |
| demos/rosetta/678_vtable_zero_code/main.sa | PASS | 13.809 | link-ok | run_rc=0 | - |
| demos/rosetta/679_callback_add5_code/main.sa | PASS | 14.724 | link-ok | run_rc=0 | - |
| demos/rosetta/67_resource_pool/main.sa | PASS | 12.531 | link-ok | run_rc=0 | - |
| demos/rosetta/680_mem_bulk_code/main.sa | PASS | 15.058 | link-ok | run_rc=0 | - |
| demos/rosetta/681_guard5_chain_code/main.sa | PASS | 13.204 | link-ok | run_rc=0 | - |
| demos/rosetta/682_int_sub3_code/main.sa | PASS | 20.343 | link-ok | run_rc=0 | - |
| demos/rosetta/683_float_mul3_code/main.sa | PASS | 13.707 | link-ok | run_rc=0 | - |
| demos/rosetta/684_fan4_code/main.sa | PASS | 13.664 | link-ok | run_rc=0 | - |
| demos/rosetta/685_branchy_elev_code/main.sa | PASS | 24.061 | link-ok | run_rc=0 | - |
| demos/rosetta/686_struct_add3_code/main.sa | PASS | 13.768 | link-ok | run_rc=0 | - |
| demos/rosetta/687_loop_tri_code/main.sa | PASS | 17.131 | link-ok | run_rc=0 | - |
| demos/rosetta/688_vtable_max2_code/main.sa | PASS | 14.771 | link-ok | run_rc=0 | - |
| demos/rosetta/689_callback_add6_code/main.sa | PASS | 14.780 | link-ok | run_rc=0 | - |
| demos/rosetta/68_parser_tokens/main.sa | PASS | 14.672 | link-ok | run_rc=0 | - |
| demos/rosetta/690_mem_pair3_code/main.sa | PASS | 13.528 | link-ok | run_rc=0 | - |
| demos/rosetta/691_ok6_chain_code/main.sa | PASS | 22.727 | link-ok | run_rc=0 | - |
| demos/rosetta/692_slt2_code/main.sa | PASS | 17.998 | link-ok | run_rc=0 | - |
| demos/rosetta/693_float_div3_code/main.sa | PASS | 19.668 | link-ok | run_rc=0 | - |
| demos/rosetta/694_diamond2_code/main.sa | PASS | 13.099 | link-ok | run_rc=0 | - |
| demos/rosetta/695_branchy_twelve_code/main.sa | PASS | 13.718 | link-ok | run_rc=0 | - |
| demos/rosetta/696_struct_chain_code/main.sa | PASS | 13.788 | link-ok | run_rc=0 | - |
| demos/rosetta/697_loop_pow2_code/main.sa | PASS | 10.871 | link-ok | run_rc=0 | - |
| demos/rosetta/698_vtable_add7_code/main.sa | PASS | 11.920 | link-ok | run_rc=0 | - |
| demos/rosetta/699_callback_sub2_code/main.sa | PASS | 11.028 | link-ok | run_rc=0 | - |
| demos/rosetta/69_serializer/main.sa | PASS | 12.335 | link-ok | run_rc=0 | - |
| demos/rosetta/700_mem_clear_code/main.sa | PASS | 15.297 | link-ok | run_rc=0 | - |
| demos/rosetta/701_milestone_chain_code/main.sa | PASS | 15.711 | link-ok | run_rc=0 | - |
| demos/rosetta/702_callcc_code/main.sa | PASS | 10.839 | link-ok | run_rc=0 | - |
| demos/rosetta/703_float_ge_code/main.sa | PASS | 14.007 | link-ok | run_rc=0 | - |
| demos/rosetta/704_fanout_code/main.sa | PASS | 12.178 | link-ok | run_rc=0 | - |
| demos/rosetta/705_branchy_13_code/main.sa | PASS | 16.066 | link-ok | run_rc=0 | - |
| demos/rosetta/706_struct_prod_code/main.sa | PASS | 16.923 | link-ok | run_rc=0 | - |
| demos/rosetta/707_loop_nest_code/main.sa | PASS | 12.041 | link-ok | run_rc=0 | - |
| demos/rosetta/708_vtable_cmp_code/main.sa | PASS | 12.715 | link-ok | run_rc=0 | - |
| demos/rosetta/709_callback_and_code/main.sa | PASS | 12.987 | link-ok | run_rc=0 | - |
| demos/rosetta/70_integration_service/main.sa | PASS | 11.076 | link-ok | run_rc=0 | - |
| demos/rosetta/710_mem_slab_code/main.sa | PASS | 15.930 | link-ok | run_rc=0 | - |
| demos/rosetta/711_guard7_chain_code/main.sa | PASS | 10.977 | link-ok | run_rc=0 | - |
| demos/rosetta/712_eq_chain_code/main.sa | PASS | 14.359 | link-ok | run_rc=0 | - |
| demos/rosetta/713_float_eq3_code/main.sa | PASS | 13.540 | link-ok | run_rc=0 | - |
| demos/rosetta/714_braid_code/main.sa | PASS | 13.784 | link-ok | run_rc=0 | - |
| demos/rosetta/715_branchy_14_code/main.sa | PASS | 11.023 | link-ok | run_rc=0 | - |
| demos/rosetta/716_struct_avg2_code/main.sa | PASS | 12.334 | link-ok | run_rc=0 | - |
| demos/rosetta/717_loop_downto_code/main.sa | PASS | 16.030 | link-ok | run_rc=0 | - |
| demos/rosetta/718_vtable_wrap_code/main.sa | PASS | 12.009 | link-ok | run_rc=0 | - |
| demos/rosetta/719_callback_pick_code/main.sa | PASS | 12.517 | link-ok | run_rc=0 | - |
| demos/rosetta/71_pipeline_stage/main.sa | PASS | 15.503 | link-ok | run_rc=0 | - |
| demos/rosetta/720_mem_arena_code/main.sa | PASS | 11.603 | link-ok | run_rc=0 | - |
| demos/rosetta/721_guard8_chain_code/main.sa | PASS | 13.445 | link-ok | run_rc=0 | - |
| demos/rosetta/722_andor_code/main.sa | PASS | 14.299 | link-ok | run_rc=0 | - |
| demos/rosetta/723_float_round_code/main.sa | PASS | 11.157 | link-ok | run_rc=0 | - |
| demos/rosetta/724_tower_code/main.sa | PASS | 13.876 | link-ok | run_rc=0 | - |
| demos/rosetta/725_branchy_15_code/main.sa | PASS | 13.921 | link-ok | run_rc=0 | - |
| demos/rosetta/726_struct_link_code/main.sa | PASS | 11.653 | link-ok | run_rc=0 | - |
| demos/rosetta/727_loop_gcd_code/main.sa | PASS | 12.782 | link-ok | run_rc=0 | - |
| demos/rosetta/728_vtable_dispatch_code/main.sa | PASS | 13.775 | link-ok | run_rc=0 | - |
| demos/rosetta/729_callback_not_code/main.sa | PASS | 13.700 | link-ok | run_rc=0 | - |
| demos/rosetta/72_graph_walk/main.sa | PASS | 16.934 | link-ok | run_rc=0 | - |
| demos/rosetta/730_mem_window_code/main.sa | PASS | 17.792 | link-ok | run_rc=0 | - |
| demos/rosetta/731_guard9_chain_code/main.sa | PASS | 23.186 | link-ok | run_rc=0 | - |
| demos/rosetta/732_xor_chain_code/main.sa | PASS | 16.342 | link-ok | run_rc=0 | - |
| demos/rosetta/733_float_abs_code/main.sa | PASS | 15.071 | link-ok | run_rc=0 | - |
| demos/rosetta/734_ladder_code/main.sa | PASS | 10.972 | link-ok | run_rc=0 | - |
| demos/rosetta/735_branchy_16_code/main.sa | PASS | 11.774 | link-ok | run_rc=0 | - |
| demos/rosetta/736_struct_flag_code/main.sa | PASS | 12.240 | link-ok | run_rc=0 | - |
| demos/rosetta/737_loop_search_code/main.sa | PASS | 15.002 | link-ok | run_rc=0 | - |
| demos/rosetta/738_vtable_route_code/main.sa | PASS | 15.472 | link-ok | run_rc=0 | - |
| demos/rosetta/739_callback_sign_code/main.sa | PASS | 12.016 | link-ok | run_rc=0 | - |
| demos/rosetta/73_scene_nodes/main.sa | PASS | 13.096 | link-ok | run_rc=0 | - |
| demos/rosetta/740_mem_queue_code/main.sa | PASS | 15.989 | link-ok | run_rc=0 | - |
| demos/rosetta/741_guard10_chain_code/main.sa | PASS | 11.980 | link-ok | run_rc=0 | - |
| demos/rosetta/742_seq_add_code/main.sa | PASS | 10.640 | link-ok | run_rc=0 | - |
| demos/rosetta/743_float_half_code/main.sa | PASS | 11.930 | link-ok | run_rc=0 | - |
| demos/rosetta/744_fan3_code/main.sa | PASS | 15.934 | link-ok | run_rc=0 | - |
| demos/rosetta/745_branchy_17_code/main.sa | PASS | 11.931 | link-ok | run_rc=0 | - |
| demos/rosetta/746_struct_pair4_code/main.sa | PASS | 16.775 | link-ok | run_rc=0 | - |
| demos/rosetta/747_loop_bound_code/main.sa | PASS | 16.886 | link-ok | run_rc=0 | - |
| demos/rosetta/748_vtable_twice_code/main.sa | PASS | 11.785 | link-ok | run_rc=0 | - |
| demos/rosetta/749_callback_zero_code/main.sa | PASS | 10.856 | link-ok | run_rc=0 | - |
| demos/rosetta/74_component_store/main.sa | PASS | 13.936 | link-ok | run_rc=0 | - |
| demos/rosetta/750_mem_ring_code/main.sa | PASS | 11.805 | link-ok | run_rc=0 | - |
| demos/rosetta/751_chain11_code/main.sa | PASS | 11.453 | link-ok | run_rc=0 | - |
| demos/rosetta/752_mixed_or_code/main.sa | PASS | 11.005 | link-ok | run_rc=0 | - |
| demos/rosetta/753_float_min_code/main.sa | PASS | 12.600 | link-ok | run_rc=0 | - |
| demos/rosetta/754_split_code/main.sa | PASS | 12.637 | link-ok | run_rc=0 | - |
| demos/rosetta/755_branchy_18_code/main.sa | PASS | 14.185 | link-ok | run_rc=0 | - |
| demos/rosetta/756_struct_quad2_code/main.sa | PASS | 20.911 | link-ok | run_rc=0 | - |
| demos/rosetta/757_loop_step3_code/main.sa | PASS | 16.628 | link-ok | run_rc=0 | - |
| demos/rosetta/758_vtable_min_code/main.sa | PASS | 12.508 | link-ok | run_rc=0 | - |
| demos/rosetta/759_callback_eq_code/main.sa | PASS | 15.918 | link-ok | run_rc=0 | - |
| demos/rosetta/75_async_bridge/main.sa | PASS | 12.067 | link-ok | run_rc=0 | - |
| demos/rosetta/760_mem_deque_code/main.sa | PASS | 13.635 | link-ok | run_rc=0 | - |
| demos/rosetta/761_chain12b_code/main.sa | PASS | 14.259 | link-ok | run_rc=0 | - |
| demos/rosetta/762_bitand_code/main.sa | PASS | 13.376 | link-ok | run_rc=0 | - |
| demos/rosetta/763_float_max_code/main.sa | PASS | 10.692 | link-ok | run_rc=0 | - |
| demos/rosetta/764_weave_code/main.sa | PASS | 11.349 | link-ok | run_rc=0 | - |
| demos/rosetta/765_branchy_19_code/main.sa | PASS | 14.207 | link-ok | run_rc=0 | - |
| demos/rosetta/766_struct_sum5_code/main.sa | PASS | 15.176 | link-ok | run_rc=0 | - |
| demos/rosetta/767_loop_skip_code/main.sa | PASS | 12.474 | link-ok | run_rc=0 | - |
| demos/rosetta/768_vtable_once_code/main.sa | PASS | 12.579 | link-ok | run_rc=0 | - |
| demos/rosetta/769_callback_gt_code/main.sa | PASS | 13.691 | link-ok | run_rc=0 | - |
| demos/rosetta/76_lockfree_counter/main.sa | PASS | 11.751 | link-ok | run_rc=0 | - |
| demos/rosetta/770_mem_heap_code/main.sa | PASS | 16.497 | link-ok | run_rc=0 | - |
| demos/rosetta/771_chain13_code/main.sa | PASS | 12.178 | link-ok | run_rc=0 | - |
| demos/rosetta/772_or_and_code/main.sa | PASS | 12.754 | link-ok | run_rc=0 | - |
| demos/rosetta/773_float_div4_code/main.sa | PASS | 13.290 | link-ok | run_rc=0 | - |
| demos/rosetta/774_star_code/main.sa | PASS | 13.944 | link-ok | run_rc=0 | - |
| demos/rosetta/775_branchy_20_code/main.sa | PASS | 14.569 | link-ok | run_rc=0 | - |
| demos/rosetta/776_struct_cons_code/main.sa | PASS | 13.429 | link-ok | run_rc=1 | - |
| demos/rosetta/777_loop_mod_code/main.sa | PASS | 13.376 | link-ok | run_rc=0 | - |
| demos/rosetta/778_vtable_self_code/main.sa | PASS | 13.078 | link-ok | run_rc=0 | - |
| demos/rosetta/779_callback_le_code/main.sa | PASS | 11.740 | link-ok | run_rc=0 | - |
| demos/rosetta/77_http_route/main.sa | PASS | 15.742 | link-ok | run_rc=0 | - |
| demos/rosetta/780_mem_pool_code/main.sa | PASS | 16.725 | link-ok | run_rc=0 | - |
| demos/rosetta/781_chain14_code/main.sa | PASS | 14.772 | link-ok | run_rc=0 | - |
| demos/rosetta/782_deep_and_code/main.sa | PASS | 13.685 | link-ok | run_rc=0 | - |
| demos/rosetta/783_float_sum_code/main.sa | PASS | 11.738 | link-ok | run_rc=0 | - |
| demos/rosetta/784_pipeline_code/main.sa | PASS | 15.372 | link-ok | run_rc=0 | - |
| demos/rosetta/785_branchy_21_code/main.sa | PASS | 13.851 | link-ok | run_rc=0 | - |
| demos/rosetta/786_struct_tree_code/main.sa | PASS | 14.593 | link-ok | run_rc=0 | - |
| demos/rosetta/787_loop_collapse_code/main.sa | PASS | 13.709 | link-ok | run_rc=0 | - |
| demos/rosetta/788_vtable_chain_code/main.sa | PASS | 14.244 | link-ok | run_rc=0 | - |
| demos/rosetta/789_callback_min_code/main.sa | PASS | 13.512 | link-ok | run_rc=0 | - |
| demos/rosetta/78_cli_args/main.sa | PASS | 23.987 | link-ok | run_rc=0 | - |
| demos/rosetta/790_mem_slab2_code/main.sa | PASS | 16.373 | link-ok | run_rc=0 | - |
| demos/rosetta/791_chain15_code/main.sa | PASS | 12.548 | link-ok | run_rc=0 | - |
| demos/rosetta/792_not_chain_code/main.sa | PASS | 13.273 | link-ok | run_rc=0 | - |
| demos/rosetta/793_float_pow2_code/main.sa | PASS | 11.422 | link-ok | run_rc=0 | - |
| demos/rosetta/794_mesh_code/main.sa | PASS | 12.021 | link-ok | run_rc=0 | - |
| demos/rosetta/795_branchy_22_code/main.sa | PASS | 11.889 | link-ok | run_rc=0 | - |
| demos/rosetta/796_struct_env_code/main.sa | PASS | 10.607 | link-ok | run_rc=0 | - |
| demos/rosetta/797_loop_prime_code/main.sa | PASS | 14.112 | link-ok | run_rc=0 | - |
| demos/rosetta/798_vtable_apply_code/main.sa | PASS | 12.417 | link-ok | run_rc=0 | - |
| demos/rosetta/799_callback_ne_code/main.sa | PASS | 18.921 | link-ok | run_rc=0 | - |
| demos/rosetta/79_metrics/main.sa | PASS | 14.837 | link-ok | run_rc=0 | - |
| demos/rosetta/800_mem_frame_code/main.sa | PASS | 12.932 | link-ok | run_rc=0 | - |
| demos/rosetta/801_chain16_code/main.sa | PASS | 14.173 | link-ok | run_rc=0 | - |
| demos/rosetta/802_nand_code/main.sa | PASS | 13.488 | link-ok | run_rc=0 | - |
| demos/rosetta/803_float_ceil_code/main.sa | PASS | 12.276 | link-ok | run_rc=0 | - |
| demos/rosetta/804_gather_code/main.sa | PASS | 12.704 | link-ok | run_rc=0 | - |
| demos/rosetta/805_branchy_23_code/main.sa | PASS | 11.012 | link-ok | run_rc=0 | - |
| demos/rosetta/806_struct_wrap_code/main.sa | PASS | 11.050 | link-ok | run_rc=0 | - |
| demos/rosetta/807_loop_avg_code/main.sa | PASS | 15.221 | link-ok | run_rc=0 | - |
| demos/rosetta/808_vtable_pick3_code/main.sa | PASS | 13.818 | link-ok | run_rc=0 | - |
| demos/rosetta/809_callback_shl_code/main.sa | PASS | 12.503 | link-ok | run_rc=0 | - |
| demos/rosetta/80_workflow/main.sa | PASS | 11.101 | link-ok | run_rc=0 | - |
| demos/rosetta/810_mem_blocks_code/main.sa | PASS | 17.392 | link-ok | run_rc=0 | - |
| demos/rosetta/811_chain17_code/main.sa | PASS | 15.350 | link-ok | run_rc=0 | - |
| demos/rosetta/812_nor_code/main.sa | PASS | 17.242 | link-ok | run_rc=0 | - |
| demos/rosetta/813_float_mean_code/main.sa | PASS | 14.834 | link-ok | run_rc=0 | - |
| demos/rosetta/814_collect_code/main.sa | PASS | 17.752 | link-ok | run_rc=0 | - |
| demos/rosetta/815_branchy_24_code/main.sa | PASS | 12.990 | link-ok | run_rc=0 | - |
| demos/rosetta/816_struct_grid_code/main.sa | PASS | 18.313 | link-ok | run_rc=0 | - |
| demos/rosetta/817_loop_sum5_code/main.sa | PASS | 12.918 | link-ok | run_rc=0 | - |
| demos/rosetta/818_vtable_alt_code/main.sa | PASS | 15.735 | link-ok | run_rc=0 | - |
| demos/rosetta/819_callback_nz_code/main.sa | PASS | 15.963 | link-ok | run_rc=0 | - |
| demos/rosetta/81_kv_store/main.sa | HOST | 22.022 | ld | undefined: sa_btree_map_get | - |
| demos/rosetta/820_mem_bank_code/main.sa | PASS | 15.775 | link-ok | run_rc=0 | - |
| demos/rosetta/821_chain18_code/main.sa | PASS | 15.013 | link-ok | run_rc=0 | - |
| demos/rosetta/822_demorgan_code/main.sa | PASS | 13.082 | link-ok | run_rc=0 | - |
| demos/rosetta/823_float_range_code/main.sa | PASS | 11.331 | link-ok | run_rc=0 | - |
| demos/rosetta/824_scatter_code/main.sa | PASS | 12.165 | link-ok | run_rc=0 | - |
| demos/rosetta/825_branchy_25_code/main.sa | PASS | 11.784 | link-ok | run_rc=0 | - |
| demos/rosetta/826_struct_tuple_code/main.sa | PASS | 14.365 | link-ok | run_rc=0 | - |
| demos/rosetta/827_loop_stride2_code/main.sa | PASS | 18.647 | link-ok | run_rc=0 | - |
| demos/rosetta/828_vtable_swap_code/main.sa | PASS | 23.037 | link-ok | run_rc=0 | - |
| demos/rosetta/829_callback_all_code/main.sa | PASS | 18.039 | link-ok | run_rc=0 | - |
| demos/rosetta/82_sql_scan/main.sa | PASS | 12.060 | link-ok | run_rc=0 | - |
| demos/rosetta/830_mem_table2_code/main.sa | PASS | 18.454 | link-ok | run_rc=0 | - |
| demos/rosetta/831_chain19_code/main.sa | PASS | 15.396 | link-ok | run_rc=0 | - |
| demos/rosetta/832_implies_code/main.sa | PASS | 13.058 | link-ok | run_rc=0 | - |
| demos/rosetta/833_float_sq3_code/main.sa | PASS | 15.174 | link-ok | run_rc=0 | - |
| demos/rosetta/834_funnel_code/main.sa | PASS | 14.819 | link-ok | run_rc=0 | - |
| demos/rosetta/835_branchy_26_code/main.sa | PASS | 15.080 | link-ok | run_rc=0 | - |
| demos/rosetta/836_struct_record_code/main.sa | PASS | 16.510 | link-ok | run_rc=0 | - |
| demos/rosetta/837_loop_tally_code/main.sa | PASS | 16.977 | link-ok | run_rc=0 | - |
| demos/rosetta/838_vtable_pick4_code/main.sa | PASS | 11.838 | link-ok | run_rc=0 | - |
| demos/rosetta/839_callback_any_code/main.sa | PASS | 16.734 | link-ok | run_rc=0 | - |
| demos/rosetta/83_blob_chunk/main.sa | PASS | 14.854 | link-ok | run_rc=0 | - |
| demos/rosetta/840_mem_pages_code/main.sa | PASS | 21.103 | link-ok | run_rc=0 | - |
| demos/rosetta/841_chain20_code/main.sa | PASS | 13.513 | link-ok | run_rc=0 | - |
| demos/rosetta/842_iff_code/main.sa | PASS | 14.369 | link-ok | run_rc=0 | - |
| demos/rosetta/843_float_inv_code/main.sa | PASS | 14.828 | link-ok | run_rc=0 | - |
| demos/rosetta/844_branch3_code/main.sa | PASS | 20.119 | link-ok | run_rc=0 | - |
| demos/rosetta/845_branchy_27_code/main.sa | PASS | 14.423 | link-ok | run_rc=0 | - |
| demos/rosetta/846_struct_cell_code/main.sa | PASS | 13.510 | link-ok | run_rc=0 | - |
| demos/rosetta/847_loop_harvest_code/main.sa | PASS | 17.972 | link-ok | run_rc=0 | - |
| demos/rosetta/848_vtable_fold_code/main.sa | PASS | 19.624 | link-ok | run_rc=0 | - |
| demos/rosetta/849_callback_both_code/main.sa | PASS | 13.982 | link-ok | run_rc=0 | - |
| demos/rosetta/84_sync_gate/main.sa | PASS | 11.529 | link-ok | run_rc=0 | - |
| demos/rosetta/850_mem_shelf_code/main.sa | PASS | 15.865 | link-ok | run_rc=0 | - |
| demos/rosetta/851_chain21_code/main.sa | PASS | 13.997 | link-ok | run_rc=0 | - |
| demos/rosetta/852_equiv_code/main.sa | PASS | 22.887 | link-ok | run_rc=0 | - |
| demos/rosetta/853_float_cubed_code/main.sa | PASS | 13.441 | link-ok | run_rc=0 | - |
| demos/rosetta/854_roundrobin_code/main.sa | PASS | 14.875 | link-ok | run_rc=0 | - |
| demos/rosetta/855_branchy_28_code/main.sa | PASS | 16.008 | link-ok | run_rc=0 | - |
| demos/rosetta/856_struct_block_code/main.sa | PASS | 14.241 | link-ok | run_rc=0 | - |
| demos/rosetta/857_loop_sieve_code/main.sa | PASS | 17.662 | link-ok | run_rc=0 | - |
| demos/rosetta/858_vtable_bestof_code/main.sa | PASS | 20.427 | link-ok | run_rc=0 | - |
| demos/rosetta/859_callback_nor_code/main.sa | PASS | 11.877 | link-ok | run_rc=0 | - |
| demos/rosetta/85_scheduler_tree/main.sa | PASS | 13.696 | link-ok | run_rc=0 | - |
| demos/rosetta/860_mem_chunks_code/main.sa | PASS | 18.054 | link-ok | run_rc=0 | - |
| demos/rosetta/861_chain22_code/main.sa | PASS | 17.514 | link-ok | run_rc=0 | - |
| demos/rosetta/862_biimp_code/main.sa | PASS | 14.437 | link-ok | run_rc=0 | - |
| demos/rosetta/863_float_third_code/main.sa | PASS | 12.370 | link-ok | run_rc=0 | - |
| demos/rosetta/864_relay_code/main.sa | PASS | 11.316 | link-ok | run_rc=0 | - |
| demos/rosetta/865_branchy_29_code/main.sa | PASS | 13.769 | link-ok | run_rc=0 | - |
| demos/rosetta/866_struct_pair5_code/main.sa | PASS | 11.450 | link-ok | run_rc=0 | - |
| demos/rosetta/867_loop_range_code/main.sa | PASS | 16.977 | link-ok | run_rc=0 | - |
| demos/rosetta/868_vtable_or_code/main.sa | PASS | 13.733 | link-ok | run_rc=0 | - |
| demos/rosetta/869_callback_xor_code/main.sa | PASS | 12.528 | link-ok | run_rc=0 | - |
| demos/rosetta/86_cache_eviction/main.sa | PASS | 11.922 | link-ok | run_rc=0 | - |
| demos/rosetta/870_mem_crate_code/main.sa | PASS | 14.325 | link-ok | run_rc=0 | - |
| demos/rosetta/871_chain23_code/main.sa | PASS | 12.805 | link-ok | run_rc=0 | - |
| demos/rosetta/872_contra_code/main.sa | PASS | 11.806 | link-ok | run_rc=0 | - |
| demos/rosetta/873_float_quad_code/main.sa | PASS | 19.285 | link-ok | run_rc=0 | - |
| demos/rosetta/874_broadcast_code/main.sa | PASS | 19.977 | link-ok | run_rc=0 | - |
| demos/rosetta/875_branchy_30_code/main.sa | PASS | 14.096 | link-ok | run_rc=0 | - |
| demos/rosetta/876_struct_union_code/main.sa | PASS | 13.831 | link-ok | run_rc=0 | - |
| demos/rosetta/877_loop_product_code/main.sa | PASS | 15.790 | link-ok | run_rc=0 | - |
| demos/rosetta/878_vtable_multi_code/main.sa | PASS | 13.603 | link-ok | run_rc=0 | - |
| demos/rosetta/879_callback_nand_code/main.sa | PASS | 19.441 | link-ok | run_rc=0 | - |
| demos/rosetta/87_protocol_frame/main.sa | PASS | 15.919 | link-ok | run_rc=0 | - |
| demos/rosetta/880_mem_heap2_code/main.sa | PASS | 14.825 | link-ok | run_rc=0 | - |
| demos/rosetta/881_chain24_code/main.sa | PASS | 15.375 | link-ok | run_rc=0 | - |
| demos/rosetta/882_xor3_code/main.sa | PASS | 10.588 | link-ok | run_rc=0 | - |
| demos/rosetta/883_float_dist_code/main.sa | PASS | 15.060 | link-ok | run_rc=0 | - |
| demos/rosetta/884_cascade_code/main.sa | PASS | 13.518 | link-ok | run_rc=0 | - |
| demos/rosetta/885_branchy_31_code/main.sa | PASS | 12.937 | link-ok | run_rc=0 | - |
| demos/rosetta/886_struct_stack_code/main.sa | PASS | 13.048 | link-ok | run_rc=0 | - |
| demos/rosetta/887_loop_accum5_code/main.sa | PASS | 12.907 | link-ok | run_rc=0 | - |
| demos/rosetta/888_vtable_guard_code/main.sa | PASS | 18.431 | link-ok | run_rc=0 | - |
| demos/rosetta/889_callback_iff_code/main.sa | PASS | 14.601 | link-ok | run_rc=0 | - |
| demos/rosetta/88_text_index/main.sa | PASS | 15.214 | link-ok | run_rc=0 | - |
| demos/rosetta/890_mem_store_code/main.sa | PASS | 11.464 | link-ok | run_rc=0 | - |
| demos/rosetta/891_chain25_code/main.sa | PASS | 13.556 | link-ok | run_rc=0 | - |
| demos/rosetta/892_majority_code/main.sa | PASS | 10.317 | link-ok | run_rc=0 | - |
| demos/rosetta/893_float_hypot_code/main.sa | PASS | 11.757 | link-ok | run_rc=0 | - |
| demos/rosetta/894_spread_code/main.sa | PASS | 13.102 | link-ok | run_rc=0 | - |
| demos/rosetta/895_branchy_32_code/main.sa | PASS | 16.915 | link-ok | run_rc=0 | - |
| demos/rosetta/896_struct_tree2_code/main.sa | PASS | 17.871 | link-ok | run_rc=0 | - |
| demos/rosetta/897_loop_sieve2_code/main.sa | PASS | 14.893 | link-ok | run_rc=0 | - |
| demos/rosetta/898_vtable_chain3_code/main.sa | PASS | 14.316 | link-ok | run_rc=0 | - |
| demos/rosetta/899_callback_majority_code/main.sa | PASS | 12.193 | link-ok | run_rc=0 | - |
| demos/rosetta/89_job_queue/main.sa | PASS | 12.553 | link-ok | run_rc=0 | - |
| demos/rosetta/900_mem_milestone_code/main.sa | PASS | 14.944 | link-ok | run_rc=0 | - |
| demos/rosetta/901_chain26_code/main.sa | PASS | 11.725 | link-ok | run_rc=0 | - |
| demos/rosetta/902_xnor_code/main.sa | PASS | 13.666 | link-ok | run_rc=0 | - |
| demos/rosetta/903_float_avg3_code/main.sa | PASS | 11.632 | link-ok | run_rc=0 | - |
| demos/rosetta/904_tiered_code/main.sa | PASS | 15.966 | link-ok | run_rc=0 | - |
| demos/rosetta/905_branchy_33_code/main.sa | PASS | 19.633 | link-ok | run_rc=0 | - |
| demos/rosetta/906_struct_cube_code/main.sa | PASS | 16.273 | link-ok | run_rc=0 | - |
| demos/rosetta/907_loop_bump_code/main.sa | PASS | 12.378 | link-ok | run_rc=0 | - |
| demos/rosetta/908_vtable_round_code/main.sa | PASS | 15.246 | link-ok | run_rc=0 | - |
| demos/rosetta/909_callback_cond_code/main.sa | PASS | 11.090 | link-ok | run_rc=0 | - |
| demos/rosetta/90_app_shell/main.sa | PASS | 11.624 | link-ok | run_rc=0 | - |
| demos/rosetta/910_mem_slabs_code/main.sa | PASS | 15.215 | link-ok | run_rc=0 | - |
| demos/rosetta/911_chain27_code/main.sa | PASS | 12.732 | link-ok | run_rc=0 | - |
| demos/rosetta/912_distinct_code/main.sa | PASS | 10.502 | link-ok | run_rc=0 | - |
| demos/rosetta/913_float_split_code/main.sa | PASS | 11.560 | link-ok | run_rc=0 | - |
| demos/rosetta/914_lanes_code/main.sa | PASS | 13.424 | link-ok | run_rc=0 | - |
| demos/rosetta/915_branchy_34_code/main.sa | PASS | 15.167 | link-ok | run_rc=0 | - |
| demos/rosetta/916_struct_field_code/main.sa | PASS | 12.860 | link-ok | run_rc=0 | - |
| demos/rosetta/917_loop_stride3_code/main.sa | PASS | 12.796 | link-ok | run_rc=0 | - |
| demos/rosetta/918_vtable_seq_code/main.sa | PASS | 13.783 | link-ok | run_rc=0 | - |
| demos/rosetta/919_callback_some_code/main.sa | PASS | 13.064 | link-ok | run_rc=0 | - |
| demos/rosetta/91_db_session/main.sa | PASS | 14.873 | link-ok | run_rc=0 | - |
| demos/rosetta/920_mem_zone_code/main.sa | PASS | 13.552 | link-ok | run_rc=0 | - |
| demos/rosetta/921_chain28_code/main.sa | PASS | 14.638 | link-ok | run_rc=0 | - |
| demos/rosetta/922_affirm_code/main.sa | PASS | 12.333 | link-ok | run_rc=0 | - |
| demos/rosetta/923_float_fma_code/main.sa | PASS | 10.591 | link-ok | run_rc=0 | - |
| demos/rosetta/924_waterfall_code/main.sa | PASS | 12.249 | link-ok | run_rc=0 | - |
| demos/rosetta/925_branchy_35_code/main.sa | PASS | 13.286 | link-ok | run_rc=0 | - |
| demos/rosetta/926_struct_deck_code/main.sa | PASS | 13.580 | link-ok | run_rc=0 | - |
| demos/rosetta/927_loop_stride4_code/main.sa | PASS | 13.252 | link-ok | run_rc=0 | - |
| demos/rosetta/928_vtable_step_code/main.sa | PASS | 10.311 | link-ok | run_rc=0 | - |
| demos/rosetta/929_callback_odd_code/main.sa | PASS | 11.483 | link-ok | run_rc=0 | - |
| demos/rosetta/92_query_plan/main.sa | PASS | 12.369 | link-ok | run_rc=0 | - |
| demos/rosetta/930_mem_rack_code/main.sa | PASS | 15.837 | link-ok | run_rc=0 | - |
| demos/rosetta/931_chain29_code/main.sa | PASS | 12.774 | link-ok | run_rc=0 | - |
| demos/rosetta/932_taut_code/main.sa | PASS | 14.585 | link-ok | run_rc=0 | - |
| demos/rosetta/933_float_lerp_code/main.sa | PASS | 15.424 | link-ok | run_rc=0 | - |
| demos/rosetta/934_fanout2_code/main.sa | PASS | 13.176 | link-ok | run_rc=0 | - |
| demos/rosetta/935_branchy_36_code/main.sa | PASS | 14.620 | link-ok | run_rc=0 | - |
| demos/rosetta/936_struct_reg_code/main.sa | PASS | 10.569 | link-ok | run_rc=0 | - |
| demos/rosetta/937_loop_clock_code/main.sa | PASS | 12.858 | link-ok | run_rc=0 | - |
| demos/rosetta/938_vtable_once2_code/main.sa | PASS | 11.906 | link-ok | run_rc=0 | - |
| demos/rosetta/939_callback_even_code/main.sa | PASS | 12.642 | link-ok | run_rc=0 | - |
| demos/rosetta/93_log_aggregator/main.sa | PASS | 11.861 | link-ok | run_rc=0 | - |
| demos/rosetta/940_mem_slab3_code/main.sa | PASS | 13.110 | link-ok | run_rc=0 | - |
| demos/rosetta/941_chain30_code/main.sa | PASS | 15.196 | link-ok | run_rc=0 | - |
| demos/rosetta/942_excluded_code/main.sa | PASS | 14.632 | link-ok | run_rc=0 | - |
| demos/rosetta/943_float_clamp_code/main.sa | PASS | 22.331 | link-ok | run_rc=0 | - |
| demos/rosetta/944_route4_code/main.sa | PASS | 15.620 | link-ok | run_rc=0 | - |
| demos/rosetta/945_branchy_37_code/main.sa | PASS | 12.132 | link-ok | run_rc=0 | - |
| demos/rosetta/946_struct_header_code/main.sa | PASS | 12.648 | link-ok | run_rc=0 | - |
| demos/rosetta/947_loop_stride5_code/main.sa | PASS | 16.750 | link-ok | run_rc=0 | - |
| demos/rosetta/948_vtable_wrap2_code/main.sa | PASS | 12.423 | link-ok | run_rc=0 | - |
| demos/rosetta/949_callback_and3_code/main.sa | PASS | 11.746 | link-ok | run_rc=0 | - |
| demos/rosetta/94_graphql_router/main.sa | PASS | 11.760 | link-ok | run_rc=0 | - |
| demos/rosetta/950_mem_segment_code/main.sa | PASS | 11.878 | link-ok | run_rc=0 | - |
| demos/rosetta/951_chain31_code/main.sa | PASS | 14.058 | link-ok | run_rc=0 | - |
| demos/rosetta/952_noncontra_code/main.sa | PASS | 11.052 | link-ok | run_rc=0 | - |
| demos/rosetta/953_float_step_code/main.sa | PASS | 13.307 | link-ok | run_rc=0 | - |
| demos/rosetta/954_conveyor_code/main.sa | PASS | 12.056 | link-ok | run_rc=0 | - |
| demos/rosetta/955_branchy_38_code/main.sa | PASS | 15.988 | link-ok | run_rc=0 | - |
| demos/rosetta/956_struct_array_code/main.sa | PASS | 15.691 | link-ok | run_rc=0 | - |
| demos/rosetta/957_loop_index_code/main.sa | PASS | 14.858 | link-ok | run_rc=0 | - |
| demos/rosetta/958_vtable_twice2_code/main.sa | PASS | 26.764 | link-ok | run_rc=0 | - |
| demos/rosetta/959_callback_all3_code/main.sa | PASS | 11.107 | link-ok | run_rc=0 | - |
| demos/rosetta/95_repl_shell/main.sa | PASS | 15.602 | link-ok | run_rc=0 | - |
| demos/rosetta/960_mem_arena2_code/main.sa | PASS | 14.259 | link-ok | run_rc=0 | - |
| demos/rosetta/961_chain32_code/main.sa | PASS | 13.813 | link-ok | run_rc=0 | - |
| demos/rosetta/962_mut_borrow_code/main.sa | PASS | 13.846 | link-ok | run_rc=0 | - |
| demos/rosetta/963_compress_checksum/main.sa | HOST | 18.069 | ld | undefined: sa_std_compress_supported,sa_std_compress_encode,sa_std_compress_buffer_data,sa_std_compress_buffer_len,sa_std_compress_decode | - |
| demos/rosetta/964_multipart_checksum/main.sa | HOST | 17.427 | ld | undefined: sa_std_multipart_parse,sa_std_multipart_count,sa_std_multipart_part_body,sa_std_multipart_part_name,sa_std_multipart_part_filename,sa_std_multipart_builder_new... | - |
| demos/rosetta/965_npm_handle_ctor_method/main.sa | HOST | 13.043 | ld | undefined: ee_new,ee_max_listeners,sa_js_value_release | - |
| demos/rosetta/966_npm_handle_string_out/main.sa | HOST | 13.630 | ld | undefined: os_user_info,ui_username,sa_js_value_release | - |
| demos/rosetta/967_npm_handle_bytes_view/main.sa | HOST | 12.874 | ld | undefined: hash_new,hash_update,hash_digest,buf_length,sa_js_value_release | - |
| demos/rosetta/968_npm_handle_callback/main.sa | HOST | 12.947 | ld | undefined: ee_new,sa_js_make_callback,ee_on,sa_js_callback_poll,ee_emit,sa_js_value_release | - |
| demos/rosetta/96_task_orchestrator/main.sa | PASS | 11.607 | link-ok | run_rc=0 | - |
| demos/rosetta/97_sync_service/main.sa | PASS | 13.265 | link-ok | run_rc=0 | - |
| demos/rosetta/98_build_pipeline/main.sa | PASS | 11.908 | link-ok | run_rc=0 | - |
| demos/rosetta/99_release_bundle/main.sa | PASS | 12.167 | link-ok | run_rc=0 | - |

### tests（693）

| 文件 | 分类 | asm 编译 (ms) | 失败阶段 | 证据 | 特征 |
| --- | --- | ---: | --- | --- | --- |
| tests/agent_fixtures/affected_graph.sa | HOST | 16.651 | ld | undefined: main | - |
| tests/agent_fixtures/check_ok.sa | PASS | 15.303 | link-ok | run_rc=0 | - |
| tests/binary_heap_fixture.sa | PASS | 15.379 | link-ok | run_rc=1 | - |
| tests/btree_map_fixture.sa | HOST | 14.989 | ld | undefined: sa_btree_map_get,sa_btree_map_remove,sa_btree_map_len | - |
| tests/btree_set_fixture.sa | PASS | 11.395 | link-ok | run_rc=1 | - |
| tests/build_lib_probe/salib.sa | HOST | 11.398 | ld | undefined: main | - |
| tests/cfg_macro_unit.sa | HOST | 14.148 | ld | undefined: main | - |
| tests/control_macros_fixture.sa | PASS | 11.183 | link-ok | run_rc=1 | - |
| tests/deno_command_cwd_facade.sa | HOST | 11.322 | ld | undefined: sa_fs_read_buffer_len | - |
| tests/deno_command_exec_facade.sa | HOST | 13.564 | ld | undefined: sa_fs_read_buffer_len | - |
| tests/deno_fs_facade.sa | HOST | 11.477 | ld | undefined: sa_fs_read_buffer_data,sa_fs_read_buffer_len | - |
| tests/deno_http_facade.sa | PASS | 12.300 | link-ok | run_rc=0 | - |
| tests/deno_hubproxy_facade.sa | HOST | 16.197 | ld | undefined: sa_fs_read_buffer_data,sa_fs_read_buffer_len | - |
| tests/deno_json_facade.sa | PASS | 10.288 | link-ok | run_rc=63 | - |
| tests/hashmap_fixture.sa | PASS | 11.102 | link-ok | run_rc=1 | - |
| tests/hashmap_literal_unit.sa | HOST | 15.166 | ld | undefined: main | - |
| tests/hashset_fixture.sa | PASS | 12.193 | link-ok | run_rc=1 | - |
| tests/hashset_literal_unit.sa | HOST | 13.355 | ld | undefined: main | - |
| tests/include_macro_expand_unit.sa | HOST | 16.820 | ld | undefined: main | - |
| tests/include_macro_impl.sa | HOST | 11.593 | ld | undefined: main | - |
| tests/include_macro_unit.sa | HOST | 10.980 | ld | undefined: main | - |
| tests/integration/ffi_handle/handle.sa | HOST | 12.008 | ld | undefined: main,handle_new,handle_get,handle_drop | - |
| tests/io_macro_unit.sa | HOST | 14.051 | ld | undefined: main,sa_io_stdout | - |
| tests/llvm2sa_expected_hello.sa | PASS | 15.738 | link-ok | run_rc=0 | - |
| tests/matches_macro_unit.sa | HOST | 13.794 | ld | undefined: main | - |
| tests/module_path_macro_unit.sa | HOST | 14.378 | ld | undefined: main | - |
| tests/oop_macros_fixture.sa | PASS | 10.896 | link-ok | run_rc=1 | - |
| tests/panic_macro_unit.sa | HOST | 11.089 | ld | undefined: main | - |
| tests/rust_core_fixture.sa | PASS | 11.566 | link-ok | run_rc=0 | - |
| tests/rust_core_unit.sa | HOST | 19.337 | ld | undefined: main | - |
| tests/slice_fixture.sa | PASS | 15.105 | link-ok | run_rc=-11 | - |
| tests/std_smoke.sa | PASS | 13.584 | link-ok | run_rc=209 | - |
| tests/string_macro_fixture.sa | PASS | 11.822 | link-ok | run_rc=1 | - |
| tests/stringify_macro_unit.sa | HOST | 12.145 | ld | undefined: main | - |
| tests/task_spawn_vtable_entry_unit.sa | HOST | 13.063 | ld | undefined: main,sa_task_spawn,sa_task_join | - |
| tests/unit_framework/_debug/feature_suite.sa | HOST | 15.472 | ld | undefined: 03_if_else branch path,05_struct field layout,06_enum_and_match tag dispatch,28_borrow_chains repeated load,41_module_imports helper import,sa_std json dom roundtrip... | - |
| tests/unit_framework/feature_suite.sa | HOST | 40.206 | ld | undefined: 03_if_else branch path,04_loop zero fill,04_float_ops native llvm,05_struct field layout,06_enum_and_match tag dispatch,07_trait_vtable dynamic dispatch... | - |
| tests/unit_framework/std_alloc_layout_macro_surface.sa | HOST | 12.482 | ld | undefined: main | - |
| tests/unit_framework/std_any_borrow_macro_surface.sa | HOST | 12.120 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_any_type_id_eq_macro_surface.sa | HOST | 11.939 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_arc_weak_macro_surface.sa | HOST | 13.402 | ld | undefined: main | - |
| tests/unit_framework/std_array_bare_access_alias_macro_surface.sa | HOST | 13.075 | ld | undefined: main | - |
| tests/unit_framework/std_array_bare_iter_alias_macro_surface.sa | HOST | 14.453 | ld | undefined: main | - |
| tests/unit_framework/std_array_bare_map_from_fn_alias_macro_surface.sa | HOST | 11.996 | ld | undefined: main | - |
| tests/unit_framework/std_array_clone_macro_surface.sa | HOST | 10.957 | ld | undefined: main | - |
| tests/unit_framework/std_array_cmp_macro_surface.sa | HOST | 12.577 | ld | undefined: main | - |
| tests/unit_framework/std_array_default_macro_surface.sa | HOST | 13.317 | ld | undefined: main | - |
| tests/unit_framework/std_array_eq_macro_surface.sa | HOST | 22.084 | ld | undefined: main | - |
| tests/unit_framework/std_array_from_fn_get_macro_surface.sa | HOST | 10.997 | ld | undefined: main | - |
| tests/unit_framework/std_array_hash_macro_surface.sa | HOST | 12.770 | ld | undefined: main | - |
| tests/unit_framework/std_array_hash_one_macro_surface.sa | HOST | 11.782 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_array_index_macro_surface.sa | HOST | 12.938 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_adapter_collect_macro_surface.sa | HOST | 13.892 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_adapter_state_collect_macro_surface.sa | HOST | 13.218 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_aggregate_macro_surface.sa | HOST | 12.277 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_array_window_collect_macro_surface.sa | HOST | 15.776 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_collect_macro_surface.sa | HOST | 14.724 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_comparison_macro_surface.sa | HOST | 16.886 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_cursor_ops_macro_surface.sa | HOST | 12.583 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_fold_macro_surface.sa | HOST | 14.836 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_for_each_macro_surface.sa | HOST | 12.097 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_macro_surface.sa | HOST | 13.461 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_min_max_by_macro_surface.sa | HOST | 12.855 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_pair_collect_macro_surface.sa | HOST | 12.062 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_partition_macro_surface.sa | HOST | 14.315 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_search_macro_surface.sa | HOST | 14.494 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_sequence_collect_macro_surface.sa | HOST | 13.910 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_sorted_macro_surface.sa | HOST | 15.697 | ld | undefined: main | - |
| tests/unit_framework/std_array_into_iter_transform_collect_macro_surface.sa | HOST | 12.387 | ld | undefined: main | - |
| tests/unit_framework/std_array_iter_macro_surface.sa | HOST | 13.659 | ld | undefined: main | - |
| tests/unit_framework/std_array_iter_trait_macro_surface.sa | HOST | 11.923 | ld | undefined: main | - |
| tests/unit_framework/std_array_len_macro_surface.sa | HOST | 12.430 | ld | undefined: main | - |
| tests/unit_framework/std_array_macro_surface.sa | HOST | 15.035 | ld | undefined: main | - |
| tests/unit_framework/std_array_ref_borrow_macro_surface.sa | HOST | 11.617 | ld | undefined: main | - |
| tests/unit_framework/std_array_ref_try_from_slice_macro_surface.sa | HOST | 12.553 | ld | undefined: main | - |
| tests/unit_framework/std_array_rsplit_macro_surface.sa | HOST | 12.336 | ld | undefined: main | - |
| tests/unit_framework/std_array_try_from_slice_macro_surface.sa | HOST | 14.686 | ld | undefined: main | - |
| tests/unit_framework/std_ascii_char_is_ascii_macro_surface.sa | HOST | 14.571 | ld | undefined: main | - |
| tests/unit_framework/std_ascii_macro_surface.sa | HOST | 16.094 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_atomic_macro_surface.sa | HOST | 21.743 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_atomic_ordering_layout_macro_surface.sa | HOST | 21.368 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_atomic_ordering_macro_surface.sa | HOST | 14.418 | ld | undefined: main | - |
| tests/unit_framework/std_atomic_u64_load_store_macro_surface.sa | HOST | 14.322 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_barrier_macro_surface.sa | HOST | 11.847 | ld | undefined: main | - |
| tests/unit_framework/std_barrier_wait_result_macro_surface.sa | HOST | 15.730 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_clear_macro_surface.sa | HOST | 11.785 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_contains_macro_surface.sa | HOST | 17.178 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_extract_if_macro_surface.sa | HOST | 15.981 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_advance_chunk_macro_surface.sa | HOST | 12.693 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_aggregate_macro_surface.sa | HOST | 15.190 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_any_all_macro_surface.sa | HOST | 14.616 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_bare_alias_macro_surface.sa | HOST | 11.930 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_clone_macro_surface.sa | HOST | 13.977 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_collect_macro_surface.sa | HOST | 12.451 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_comparison_macro_surface.sa | HOST | 12.186 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_cursor_ops_macro_surface.sa | HOST | 16.106 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_fold_macro_surface.sa | HOST | 11.181 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_for_each_macro_surface.sa | HOST | 12.163 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_macro_surface.sa | HOST | 12.028 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_search_macro_surface.sa | HOST | 12.395 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_adapter_collect_macro_surface.sa | HOST | 14.877 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_advance_chunk_macro_surface.sa | HOST | 16.651 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_any_all_for_each_macro_surface.sa | HOST | 13.274 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_array_window_collect_macro_surface.sa | HOST | 14.464 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_clone_macro_surface.sa | HOST | 10.991 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_collect_macro_surface.sa | HOST | 12.489 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_comparison_macro_surface.sa | HOST | 13.702 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_cursor_ops_macro_surface.sa | HOST | 15.553 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_fold_aggregate_macro_surface.sa | HOST | 14.761 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_macro_surface.sa | HOST | 12.177 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_pair_collect_macro_surface.sa | HOST | 14.196 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_partition_macro_surface.sa | HOST | 11.634 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_search_macro_surface.sa | HOST | 15.599 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_sequence_collect_macro_surface.sa | HOST | 18.286 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_sortedness_macro_surface.sa | HOST | 13.735 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_state_collect_macro_surface.sa | HOST | 16.943 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_trait_macro_surface.sa | HOST | 12.887 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_transform_adapter_collect_macro_surface.sa | HOST | 13.424 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_sorted_transform_collect_macro_surface.sa | HOST | 25.005 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_into_iter_trait_macro_surface.sa | HOST | 12.737 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_is_empty_macro_surface.sa | HOST | 13.981 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_advance_chunk_macro_surface.sa | HOST | 14.563 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_aggregate_macro_surface.sa | HOST | 13.659 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_alias_macro_surface.sa | HOST | 10.808 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_any_all_macro_surface.sa | HOST | 12.303 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_bare_alias_macro_surface.sa | HOST | 11.917 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_collect_macro_surface.sa | HOST | 12.678 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_cursor_ops_macro_surface.sa | HOST | 12.642 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_fold_macro_surface.sa | HOST | 12.565 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_for_each_macro_surface.sa | HOST | 13.092 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_macro_surface.sa | HOST | 11.500 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_search_macro_surface.sa | HOST | 13.638 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_iter_trait_clone_macro_surface.sa | HOST | 15.757 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_macro_surface.sa | HOST | 15.325 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_peek_mut_alias_macro_surface.sa | HOST | 13.127 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_pop_if_clear_drain_alias_macro_surface.sa | HOST | 16.461 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_pop_if_macro_surface.sa | HOST | 11.363 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_push_peek_pop_macro_surface.sa | HOST | 10.938 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_retain_alias_macro_surface.sa | HOST | 15.714 | ld | undefined: main | - |
| tests/unit_framework/std_binary_heap_with_capacity_macro_surface.sa | HOST | 11.934 | ld | undefined: main | - |
| tests/unit_framework/std_box_into_inner_leak_macro_surface.sa | HOST | 13.159 | ld | undefined: main | - |
| tests/unit_framework/std_box_macro_surface.sa | HOST | 12.849 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_btree_hash_one_bare_alias_macro_surface.sa | HOST | 12.627 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_btree_hash_one_macro_surface.sa | HOST | 13.388 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_btree_macro_surface.sa | HOST | 18.947 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_entry_mut_alias_macro_surface.sa | HOST | 13.186 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_extract_if_macro_surface.sa | HOST | 15.054 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_extract_if_range_macro_surface.sa | HOST | 13.546 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_get_disjoint_mut_alias_macro_surface.sa | HOST | 11.380 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_into_iter_alias_macro_surface.sa | HOST | 12.636 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_is_empty_macro_surface.sa | HOST | 30.186 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_iter_alias_macro_surface.sa | HOST | 15.959 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_iter_mut_alias_macro_surface.sa | HOST | 12.136 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_put_get_macro_surface.sa | HOST | 12.215 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_range_mut_alias_macro_surface.sa | HOST | 12.497 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_range_mut_macro_surface.sa | HOST | 10.635 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_remove_macro_surface.sa | HOST | 11.713 | ld | undefined: main | - |
| tests/unit_framework/std_btree_map_values_mut_alias_macro_surface.sa | HOST | 14.137 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_bit_ops_macro_surface.sa | HOST | 12.464 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_extract_if_macro_surface.sa | HOST | 16.596 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_extract_if_range_macro_surface.sa | HOST | 19.306 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_insert_contains_macro_surface.sa | HOST | 12.746 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_into_iter_alias_macro_surface.sa | HOST | 11.687 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_iter_alias_macro_surface.sa | HOST | 11.631 | ld | undefined: main | - |
| tests/unit_framework/std_btree_set_remove_macro_surface.sa | HOST | 12.002 | ld | undefined: main | - |
| tests/unit_framework/std_bufio_alias_surface.sa | HOST | 10.876 | ld | undefined: main | - |
| tests/unit_framework/std_cell_macro_surface.sa | HOST | 13.104 | ld | undefined: main | - |
| tests/unit_framework/std_cell_u64_update_swap_macro_surface.sa | HOST | 25.830 | ld | undefined: main | - |
| tests/unit_framework/std_cell_update_swap_macro_surface.sa | HOST | 15.861 | ld | undefined: main | - |
| tests/unit_framework/std_char_constants_macro_surface.sa | HOST | 11.333 | ld | undefined: main | - |
| tests/unit_framework/std_char_error_layout_macro_surface.sa | HOST | 12.584 | ld | undefined: main | - |
| tests/unit_framework/std_char_macro_surface.sa | HOST | 14.669 | ld | undefined: main | - |
| tests/unit_framework/std_cmp_macro_surface.sa | HOST | 14.991 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cmp_min_max_macro_surface.sa | HOST | 14.810 | ld | undefined: main | - |
| tests/unit_framework/std_cmp_reverse_clone_default_macro_surface.sa | HOST | 12.533 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cmp_reverse_hash_one_macro_surface.sa | HOST | 11.509 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cmp_reverse_macro_surface.sa | HOST | 11.938 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_collections_try_reserve_error_layout_macro_surface.sa | HOST | 11.502 | ld | undefined: main | - |
| tests/unit_framework/std_condvar_macro_surface.sa | HOST | 11.100 | ld | undefined: main | - |
| tests/unit_framework/std_condvar_timeout_macro_surface.sa | HOST | 14.481 | ld | undefined: main | - |
| tests/unit_framework/std_condvar_timeout_ms_macro_surface.sa | HOST | 10.318 | ld | undefined: main | - |
| tests/unit_framework/std_condvar_waiters_macro_surface.sa | HOST | 11.430 | ld | undefined: main | - |
| tests/unit_framework/std_container_hash_bare_alias_macro_surface.sa | HOST | 12.291 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_container_is_empty_macro_surface.sa | HOST | 15.502 | ld | undefined: main | - |
| tests/unit_framework/std_control_flow_break_continue_macro_surface.sa | HOST | 12.094 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_convert_identity_macro_surface.sa | HOST | 13.212 | ld | undefined: main | - |
| tests/unit_framework/std_convert_nonzero_macro_surface.sa | HOST | 14.252 | ld | undefined: main | - |
| tests/unit_framework/std_cow_clone_eq_macro_surface.sa | HOST | 12.485 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cow_is_owned_macro_surface.sa | HOST | 12.037 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cow_slice_hash_one_macro_surface.sa | HOST | 12.505 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cstring_into_string_alias_macro_surface.sa | HOST | 10.580 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_cstring_is_empty_macro_surface.sa | HOST | 11.946 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_default_convert_identity_macro_surface.sa | HOST | 12.122 | ld | undefined: main | - |
| tests/unit_framework/std_default_convert_macro_surface.sa | HOST | 15.910 | ld | undefined: main | - |
| tests/unit_framework/std_default_types_macro_surface.sa | HOST | 12.458 | ld | undefined: main | - |
| tests/unit_framework/std_duration_abs_diff_macro_surface.sa | HOST | 10.913 | ld | undefined: main | - |
| tests/unit_framework/std_duration_max_macro_surface.sa | HOST | 13.426 | ld | undefined: main | - |
| tests/unit_framework/std_duration_saturating_add_macro_surface.sa | HOST | 12.065 | ld | undefined: main | - |
| tests/unit_framework/std_env_current_dir_macro_surface.sa | HOST | 11.412 | ld | undefined: main | - |
| tests/unit_framework/std_env_macro_surface.sa | HOST | 25.706 | ld | undefined: main | - |
| tests/unit_framework/std_env_named_aliases_macro_surface.sa | HOST | 12.902 | ld | undefined: main | - |
| tests/unit_framework/std_env_temp_dir_macro_surface.sa | HOST | 10.698 | ld | undefined: main | - |
| tests/unit_framework/std_env_var_alias_macro_surface.sa | HOST | 10.678 | ld | undefined: main | - |
| tests/unit_framework/std_env_windows_macro_surface.sa | HOST | 15.996 | ld | undefined: main | - |
| tests/unit_framework/std_error_macro_surface.sa | HOST | 12.463 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_error_ref_new_macro_surface.sa | HOST | 10.474 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ffi_cstr_hash_one_macro_surface.sa | HOST | 12.115 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ffi_cstr_macro_surface.sa | HOST | 18.374 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ffi_error_layout_macro_surface.sa | HOST | 11.136 | ld | undefined: main | - |
| tests/unit_framework/std_ffi_osstr_layout_macro_surface.sa | HOST | 13.729 | ld | undefined: main | - |
| tests/unit_framework/std_float_bitmask_macro_surface.sa | HOST | 11.426 | ld | undefined: main | - |
| tests/unit_framework/std_float_constants_macro_surface.sa | HOST | 12.143 | ld | undefined: main | - |
| tests/unit_framework/std_float_error_layout_macro_surface.sa | HOST | 10.773 | ld | undefined: main | - |
| tests/unit_framework/std_float_wrapping_macro_surface.sa | HOST | 14.647 | ld | undefined: main | - |
| tests/unit_framework/std_fmt_layout_macro_surface.sa | HOST | 11.402 | ld | undefined: main | - |
| tests/unit_framework/std_from_into_default_macro_surface.sa | HOST | 11.831 | ld | undefined: main | - |
| tests/unit_framework/std_fs_bytes_alias_surface.sa | HOST | 11.465 | ld | undefined: main | - |
| tests/unit_framework/std_fs_dir_entry_ext_macro_surface.sa | HOST | 12.720 | ld | undefined: main | - |
| tests/unit_framework/std_fs_file_as_fd_macro_surface.sa | HOST | 12.796 | ld | undefined: main | - |
| tests/unit_framework/std_fs_macro_surface.sa | HOST | 71.553 | ld | undefined: main,sa_test_debug_i64,sa_assert_eq_i64 | E3-dyn-stack |
| tests/unit_framework/std_fs_metadata_ext_macro_surface.sa | HOST | 11.945 | ld | undefined: main | - |
| tests/unit_framework/std_fs_path_join_env_alias_macro_surface.sa | HOST | 14.004 | ld | undefined: main | - |
| tests/unit_framework/std_fs_unix_ext_macro_surface.sa | HOST | 22.259 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_future_poll_ready_macro_surface.sa | HOST | 15.431 | ld | undefined: main | - |
| tests/unit_framework/std_future_task_macro_surface.sa | HOST | 21.339 | ld | undefined: main | - |
| tests/unit_framework/std_hash_bool_char_hash_one_macro_surface.sa | HOST | 14.681 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_bool_macro_surface.sa | HOST | 11.454 | ld | undefined: main | - |
| tests/unit_framework/std_hash_box_u64_macro_surface.sa | HOST | 12.498 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_build_hasher_default_traits_macro_surface.sa | HOST | 10.865 | ld | undefined: main | - |
| tests/unit_framework/std_hash_build_hasher_hash_one_macro_surface.sa | HOST | 11.874 | ld | undefined: main | - |
| tests/unit_framework/std_hash_builder_integer_hash_one_macro_surface.sa | HOST | 12.408 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_char_macro_surface.sa | HOST | 12.137 | ld | undefined: main | - |
| tests/unit_framework/std_hash_const_ptr_macro_surface.sa | HOST | 12.502 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_default_finish_macro_surface.sa | HOST | 12.653 | ld | undefined: main | - |
| tests/unit_framework/std_hash_default_hasher_clone_macro_surface.sa | HOST | 11.401 | ld | undefined: main | - |
| tests/unit_framework/std_hash_default_hasher_write_macro_surface.sa | HOST | 13.635 | ld | undefined: main | - |
| tests/unit_framework/std_hash_integer_primitives_macro_surface.sa | HOST | 12.895 | ld | undefined: main | - |
| tests/unit_framework/std_hash_macro_surface.sa | HOST | 11.500 | ld | undefined: main | - |
| tests/unit_framework/std_hash_mut_ptr_macro_surface.sa | HOST | 9.920 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_ptr_hash_one_macro_surface.sa | HOST | 10.799 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_random_state_macro_surface.sa | HOST | 14.729 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_rc_arc_u64_macro_surface.sa | HOST | 17.069 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_ref_u64_macro_surface.sa | HOST | 11.032 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_signed_write_macro_surface.sa | HOST | 10.356 | ld | undefined: main | - |
| tests/unit_framework/std_hash_tuple10_u64_macro_surface.sa | HOST | 13.330 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple11_u64_macro_surface.sa | HOST | 12.650 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple12_u64_macro_surface.sa | HOST | 10.786 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple2_u64_macro_surface.sa | HOST | 12.608 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple3_u64_macro_surface.sa | HOST | 12.259 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple4_u64_macro_surface.sa | HOST | 11.235 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple5_u64_macro_surface.sa | HOST | 13.228 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple6_u64_macro_surface.sa | HOST | 10.724 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple7_u64_macro_surface.sa | HOST | 11.114 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple8_u64_macro_surface.sa | HOST | 13.104 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_tuple9_u64_macro_surface.sa | HOST | 11.340 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_unit_macro_surface.sa | HOST | 10.253 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_hash_usize_macro_surface.sa | HOST | 11.698 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_del_str.sa | HOST | 12.255 | ld | undefined: main,map,sa_map_contains_key_str | - |
| tests/unit_framework/std_hashmap_entry_or_insert_alias_macro_surface.sa | HOST | 14.299 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_get_disjoint_mut_alias_macro_surface.sa | HOST | 9.865 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_into_iter_alias_macro_surface.sa | HOST | 13.396 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_is_empty_macro_surface.sa | HOST | 10.485 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_iter_alias_macro_surface.sa | HOST | 12.165 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_iter_mut_alias_macro_surface.sa | HOST | 13.255 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_macro_surface.sa | HOST | 15.885 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_mutable_predicate_macro_surface.sa | HOST | 12.671 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_remove_macro_surface.sa | HOST | 11.678 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_values_mut_alias_macro_surface.sa | HOST | 11.245 | ld | undefined: main | - |
| tests/unit_framework/std_hashmap_with_capacity_macro_surface.sa | HOST | 11.746 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_bit_ops_macro_surface.sa | HOST | 12.722 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_insert_contains_macro_surface.sa | HOST | 10.881 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_into_iter_alias_macro_surface.sa | HOST | 12.542 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_iter_alias_macro_surface.sa | HOST | 10.465 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_macro_surface.sa | HOST | 15.375 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_remove_macro_surface.sa | HOST | 11.800 | ld | undefined: main | - |
| tests/unit_framework/std_hashset_with_capacity_macro_surface.sa | HOST | 12.287 | ld | undefined: main | - |
| tests/unit_framework/std_http2_macro_surface.sa | HOST | 11.078 | ld | undefined: main | - |
| tests/unit_framework/std_instant_duration_since_macro_surface.sa | HOST | 10.492 | ld | undefined: main | - |
| tests/unit_framework/std_int_error_kind_macro_surface.sa | HOST | 14.159 | ld | undefined: main | - |
| tests/unit_framework/std_into_naming_macro_surface.sa | HOST | 15.816 | ld | undefined: main | - |
| tests/unit_framework/std_io_bytes_alias_surface.sa | HOST | 12.643 | ld | undefined: main | - |
| tests/unit_framework/std_io_copy_slice_macro_surface.sa | HOST | 11.812 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_io_error_kinds_macro_surface.sa | HOST | 11.999 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_io_named_alias_surface.sa | HOST | 11.087 | ld | undefined: main | - |
| tests/unit_framework/std_io_stdio_as_fd_macro_surface.sa | HOST | 13.497 | ld | undefined: main | - |
| tests/unit_framework/std_io_utility_macro_surface.sa | HOST | 17.212 | ld | undefined: main,sa_assert_eq_i64 | E3-dyn-stack |
| tests/unit_framework/std_iter_alias_macro_surface.sa | HOST | 13.639 | ld | undefined: main | - |
| tests/unit_framework/std_iter_array_chunks_macro_surface.sa | HOST | 15.440 | ld | undefined: main | - |
| tests/unit_framework/std_iter_bare_adapter_alias_macro_surface.sa | HOST | 14.449 | ld | undefined: main | - |
| tests/unit_framework/std_iter_by_ref_collect_macro_surface.sa | HOST | 14.380 | ld | undefined: main | - |
| tests/unit_framework/std_iter_collect_into_macro_surface.sa | HOST | 11.390 | ld | undefined: main | - |
| tests/unit_framework/std_iter_compare_by_macro_surface.sa | HOST | 17.555 | ld | undefined: main | - |
| tests/unit_framework/std_iter_copied_cloned_macro_surface.sa | HOST | 12.377 | ld | undefined: main | - |
| tests/unit_framework/std_iter_cycle_take_macro_surface.sa | HOST | 13.732 | ld | undefined: main | - |
| tests/unit_framework/std_iter_from_slice_next_macro_surface.sa | HOST | 11.683 | ld | undefined: main | - |
| tests/unit_framework/std_iter_fuse_collect_macro_surface.sa | HOST | 11.203 | ld | undefined: main | - |
| tests/unit_framework/std_iter_inspect_macro_surface.sa | HOST | 13.299 | ld | undefined: main | - |
| tests/unit_framework/std_iter_intersperse_macro_surface.sa | HOST | 12.431 | ld | undefined: main | - |
| tests/unit_framework/std_iter_is_partitioned_macro_surface.sa | HOST | 11.667 | ld | undefined: main | - |
| tests/unit_framework/std_iter_macro_surface.sa | HOST | 19.597 | ld | undefined: main | - |
| tests/unit_framework/std_iter_map_while_macro_surface.sa | HOST | 11.251 | ld | undefined: main | - |
| tests/unit_framework/std_iter_map_windows_macro_surface.sa | HOST | 13.122 | ld | undefined: main | - |
| tests/unit_framework/std_iter_partition_in_place_macro_surface.sa | HOST | 12.182 | ld | undefined: main | - |
| tests/unit_framework/std_iter_peekable_macro_surface.sa | HOST | 11.071 | ld | undefined: main | - |
| tests/unit_framework/std_iter_rfold_macro_surface.sa | HOST | 12.388 | ld | undefined: main | - |
| tests/unit_framework/std_iter_scan_macro_surface.sa | HOST | 10.772 | ld | undefined: main | - |
| tests/unit_framework/std_iter_sorted_macro_surface.sa | HOST | 10.343 | ld | undefined: main | - |
| tests/unit_framework/std_iter_step_by_macro_surface.sa | HOST | 12.427 | ld | undefined: main | - |
| tests/unit_framework/std_iter_try_collect_macro_surface.sa | HOST | 14.133 | ld | undefined: main | - |
| tests/unit_framework/std_iter_try_find_macro_surface.sa | HOST | 12.606 | ld | undefined: main | - |
| tests/unit_framework/std_iter_try_reduce_macro_surface.sa | HOST | 11.000 | ld | undefined: main | - |
| tests/unit_framework/std_join_handle_state_macro_surface.sa | HOST | 19.069 | ld | undefined: main | - |
| tests/unit_framework/std_joinhandle_layout_macro_surface.sa | HOST | 13.662 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_clear_is_empty_macro_surface.sa | HOST | 15.162 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_clone_eq_macro_surface.sa | HOST | 12.094 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_collect_macro_surface.sa | HOST | 11.019 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_cursor_macro_surface.sa | HOST | 12.035 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_default_macro_surface.sa | HOST | 13.748 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_drain_macro_surface.sa | HOST | 13.762 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_extract_if_macro_surface.sa | HOST | 12.832 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_from_array_macro_surface.sa | HOST | 11.457 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_get_macro_surface.sa | HOST | 30.019 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_insert_cursor_macro_surface.sa | HOST | 10.978 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_macro_surface.sa | HOST | 15.169 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_pop_if_macro_surface.sa | HOST | 11.031 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_remove_split_macro_surface.sa | HOST | 11.518 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_retain_macro_surface.sa | HOST | 15.318 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_reverse_macro_surface.sa | HOST | 12.127 | ld | undefined: main | - |
| tests/unit_framework/std_linked_list_set_macro_surface.sa | HOST | 11.840 | ld | undefined: main | - |
| tests/unit_framework/std_manually_drop_bare_alias_macro_surface.sa | HOST | 14.514 | ld | undefined: main | - |
| tests/unit_framework/std_map_set_bitops_alias_macro_surface.sa | HOST | 13.576 | ld | undefined: main | - |
| tests/unit_framework/std_marker_hash_one_macro_surface.sa | HOST | 12.215 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_marker_macro_surface.sa | HOST | 12.219 | ld | undefined: main | - |
| tests/unit_framework/std_marker_traits_extended_macro_surface.sa | HOST | 12.639 | ld | undefined: main | - |
| tests/unit_framework/std_mem_copy_macro_surface.sa | HOST | 11.985 | ld | undefined: main,sa_mem_copy | - |
| tests/unit_framework/std_mem_macro_surface.sa | HOST | 13.496 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_mem_manually_drop_clone_default_macro_surface.sa | HOST | 10.334 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_mem_manually_drop_cmp_macro_surface.sa | HOST | 12.520 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_mem_manually_drop_hash_one_macro_surface.sa | HOST | 12.877 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_mem_size_macro_surface.sa | HOST | 14.533 | ld | undefined: main | - |
| tests/unit_framework/std_mem_size_of_align_macro_surface.sa | HOST | 12.411 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_channel_split_macro_surface.sa | HOST | 11.959 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_endpoint_drop_behavior.sa | HOST | 13.411 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_error_behavior.sa | HOST | 14.556 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_error_layout_macro_surface.sa | HOST | 11.417 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_is_empty_full_macro_surface.sa | HOST | 15.237 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_list_len_macro_surface.sa | HOST | 11.330 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_list_unbounded_macro_surface.sa | HOST | 12.498 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_macro_surface.sa | HOST | 13.731 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_recv_timeout_macro_surface.sa | HOST | 14.780 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_send_timeout_macro_surface.sa | HOST | 18.886 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_timeout_error_behavior.sa | HOST | 13.427 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_timeout_ms_macro_surface.sa | HOST | 11.025 | ld | undefined: main | - |
| tests/unit_framework/std_mpsc_unbounded_macro_surface.sa | HOST | 12.191 | ld | undefined: main | - |
| tests/unit_framework/std_mutex_default_macro_surface.sa | HOST | 10.473 | ld | undefined: main | - |
| tests/unit_framework/std_mutex_macro_surface.sa | HOST | 18.554 | ld | undefined: main | - |
| tests/unit_framework/std_mutex_timeout_macro_surface.sa | HOST | 12.146 | ld | undefined: main | - |
| tests/unit_framework/std_named_aliases_macro_surface.sa | HOST | 11.940 | ld | undefined: main,sa_assert_eq_i64 | E3-dyn-stack |
| tests/unit_framework/std_net_addr_kind_constants.sa | HOST | 12.881 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_addr_list_behavior.sa | HOST | 12.486 | ld | undefined: main | - |
| tests/unit_framework/std_net_addr_list_cursor_behavior.sa | HOST | 13.728 | ld | undefined: main | - |
| tests/unit_framework/std_net_addr_list_exhaustion_behavior.sa | HOST | 13.316 | ld | undefined: main | - |
| tests/unit_framework/std_net_addr_macro_surface.sa | HOST | 16.499 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_as_fd_macro_surface.sa | HOST | 12.536 | ld | undefined: main | - |
| tests/unit_framework/std_net_buffer_size_behavior.sa | HOST | 11.455 | ld | undefined: main | - |
| tests/unit_framework/std_net_bytes_alias_surface.sa | HOST | 13.146 | ld | undefined: main | - |
| tests/unit_framework/std_net_clone_behavior.sa | HOST | 10.994 | ld | undefined: main | - |
| tests/unit_framework/std_net_connect_timeout_all_macro_surface.sa | HOST | 10.530 | ld | undefined: main | - |
| tests/unit_framework/std_net_connect_timeout_macro_surface.sa | HOST | 14.787 | ld | undefined: main | - |
| tests/unit_framework/std_net_conversion_behavior.sa | HOST | 13.236 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_dns_macro_surface.sa | HOST | 12.654 | ld | undefined: main | - |
| tests/unit_framework/std_net_error_kind_macro_surface.sa | HOST | 16.837 | ld | undefined: main | - |
| tests/unit_framework/std_net_error_layout_macro_surface.sa | HOST | 12.310 | ld | undefined: main | - |
| tests/unit_framework/std_net_error_record_macro_surface.sa | HOST | 12.114 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_fingerprint_macro_surface.sa | HOST | 13.958 | ld | undefined: main | - |
| tests/unit_framework/std_net_format_edge_behavior.sa | HOST | 10.784 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_ip_hash_one_macro_surface.sa | HOST | 14.770 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_ipv4_new_octets_macro_surface.sa | HOST | 12.686 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_last_error_macro_surface.sa | HOST | 10.422 | ld | undefined: main | - |
| tests/unit_framework/std_net_linger_macro_surface.sa | HOST | 11.118 | ld | undefined: main | - |
| tests/unit_framework/std_net_macro_surface.sa | HOST | 42.675 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_multicast_if_macro_surface.sa | HOST | 11.199 | ld | undefined: main | - |
| tests/unit_framework/std_net_multicast_macro_surface.sa | HOST | 14.264 | ld | undefined: main | - |
| tests/unit_framework/std_net_multicast_v6_join_macro_surface.sa | HOST | 12.514 | ld | undefined: main | - |
| tests/unit_framework/std_net_multicast_v6_macro_surface.sa | HOST | 13.081 | ld | undefined: main | - |
| tests/unit_framework/std_net_option_alias_surface.sa | HOST | 13.332 | ld | undefined: main | - |
| tests/unit_framework/std_net_parse_error_detail_macro_surface.sa | HOST | 12.409 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_read_exact_behavior.sa | HOST | 11.710 | ld | undefined: main | - |
| tests/unit_framework/std_net_shutdown_behavior.sa | HOST | 11.181 | ld | undefined: main | - |
| tests/unit_framework/std_net_shutdown_both_behavior.sa | HOST | 15.364 | ld | undefined: main | - |
| tests/unit_framework/std_net_tcp_stream_clone_behavior.sa | HOST | 22.193 | ld | undefined: main | - |
| tests/unit_framework/std_net_typed_address_macro_surface.sa | HOST | 19.678 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_net_unix_as_fd_macro_surface.sa | HOST | 14.559 | ld | undefined: main | - |
| tests/unit_framework/std_net_unix_macro_surface.sa | HOST | 27.751 | ld | undefined: main,sa_test_debug_i64,sa_assert_eq_i64 | E3-dyn-stack |
| tests/unit_framework/std_net_vectored_io_behavior.sa | HOST | 13.864 | ld | undefined: main | - |
| tests/unit_framework/std_net_wsurl_macro_surface.sa | HOST | 10.600 | ld | undefined: main | - |
| tests/unit_framework/std_netx_macro_surface.sa | HOST | 12.142 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_nonzero_bits_macro_surface.sa | HOST | 16.541 | ld | undefined: main | - |
| tests/unit_framework/std_num_carrying_mul_macro_surface.sa | HOST | 11.753 | ld | undefined: main | - |
| tests/unit_framework/std_num_carryless_mul_macro_surface.sa | HOST | 13.765 | ld | undefined: main | - |
| tests/unit_framework/std_num_checked_saturating_sign_cast_macro_surface.sa | HOST | 15.778 | ld | undefined: main | - |
| tests/unit_framework/std_num_checked_signed_diff_macro_surface.sa | HOST | 12.854 | ld | undefined: main | - |
| tests/unit_framework/std_num_checked_strict_euclid_macro_surface.sa | HOST | 13.601 | ld | undefined: main | - |
| tests/unit_framework/std_num_checked_strict_neg_abs_macro_surface.sa | HOST | 15.970 | ld | undefined: main | - |
| tests/unit_framework/std_num_checked_strict_pow_macro_surface.sa | HOST | 14.134 | ld | undefined: main | - |
| tests/unit_framework/std_num_div_floor_macro_surface.sa | HOST | 11.736 | ld | undefined: main | - |
| tests/unit_framework/std_num_exact_division_macro_surface.sa | HOST | 14.116 | ld | undefined: main | - |
| tests/unit_framework/std_num_exact_shift_macro_surface.sa | HOST | 23.439 | ld | undefined: main | - |
| tests/unit_framework/std_num_funnel_shift_macro_surface.sa | HOST | 13.700 | ld | undefined: main | - |
| tests/unit_framework/std_num_gather_scatter_bits_macro_surface.sa | HOST | 12.548 | ld | undefined: main | - |
| tests/unit_framework/std_num_isize_bit_macro_surface.sa | HOST | 14.215 | ld | undefined: main | - |
| tests/unit_framework/std_num_isqrt_macro_surface.sa | HOST | 13.463 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_macro_surface.sa | HOST | 33.219 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_mixed_sign_add_sub_macro_surface.sa | HOST | 17.201 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_bit_counts_macro_surface.sa | HOST | 13.376 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_bit_position_macro_surface.sa | HOST | 22.424 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_carry_borrow_macro_surface.sa | HOST | 13.610 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_ilog_macro_surface.sa | HOST | 16.312 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_multiples_macro_surface.sa | HOST | 14.288 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_overflowing_macro_surface.sa | HOST | 13.373 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_reverse_bits_macro_surface.sa | HOST | 17.614 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_rotate_macro_surface.sa | HOST | 11.944 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_bit_macro_surface.sa | HOST | 13.883 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_div_ceil_macro_surface.sa | HOST | 10.711 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_euclid_macro_surface.sa | HOST | 10.647 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_ilog_macro_surface.sa | HOST | 12.634 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_midpoint_macro_surface.sa | HOST | 12.895 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_next_multiple_macro_surface.sa | HOST | 12.424 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_signed_pow_macro_surface.sa | HOST | 17.029 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_unchecked_macro_surface.sa | HOST | 10.624 | ld | undefined: main | - |
| tests/unit_framework/std_num_narrow_unsigned_saturating_div_macro_surface.sa | HOST | 12.662 | ld | undefined: main | - |
| tests/unit_framework/std_num_next_power_primitive_macro_surface.sa | HOST | 13.800 | ld | undefined: main | - |
| tests/unit_framework/std_num_nonzero_bit_position_macro_surface.sa | HOST | 15.178 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_bit_width_macro_surface.sa | HOST | 12.724 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_checked_next_power_macro_surface.sa | HOST | 14.419 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_clone_macro_surface.sa | HOST | 12.902 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_cmp_macro_surface.sa | HOST | 15.083 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_count_ones_nz_macro_surface.sa | HOST | 15.199 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_div_ceil_macro_surface.sa | HOST | 12.532 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_hash_one_macro_surface.sa | HOST | 14.264 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_ilog_macro_surface.sa | HOST | 12.712 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_isolate_one_macro_surface.sa | HOST | 12.906 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_midpoint_macro_surface.sa | HOST | 12.562 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_min_max_macro_surface.sa | HOST | 18.290 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_pow_macro_surface.sa | HOST | 14.310 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_reverse_bits_macro_surface.sa | HOST | 15.727 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_rotate_macro_surface.sa | HOST | 15.129 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_sign_cast_macro_surface.sa | HOST | 11.518 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_nonzero_wrapping_saturating_macro_surface.sa | HOST | 13.648 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_overflowing_pow_macro_surface.sa | HOST | 12.113 | ld | undefined: main | - |
| tests/unit_framework/std_num_primitive_sign_cast_macro_surface.sa | HOST | 12.336 | ld | undefined: main | - |
| tests/unit_framework/std_num_saturating_i64_arithmetic_macro_surface.sa | HOST | 13.535 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_saturating_operator_macro_surface.sa | HOST | 15.858 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_signed_checked_isqrt_macro_surface.sa | HOST | 15.121 | ld | undefined: main | - |
| tests/unit_framework/std_num_signed_isqrt_macro_surface.sa | HOST | 12.219 | ld | undefined: main | - |
| tests/unit_framework/std_num_signed_overflowing_abs_pow_macro_surface.sa | HOST | 13.258 | ld | undefined: main | - |
| tests/unit_framework/std_num_signed_overflowing_div_rem_macro_surface.sa | HOST | 15.001 | ld | undefined: main | - |
| tests/unit_framework/std_num_signed_overflowing_neg_shift_macro_surface.sa | HOST | 17.654 | ld | undefined: main | - |
| tests/unit_framework/std_num_signed_wide_overflowing_macro_surface.sa | HOST | 11.377 | ld | undefined: main | - |
| tests/unit_framework/std_num_strict_arithmetic_macro_surface.sa | HOST | 17.450 | ld | undefined: main | - |
| tests/unit_framework/std_num_strict_div_rem_macro_surface.sa | HOST | 11.603 | ld | undefined: main | - |
| tests/unit_framework/std_num_strict_shift_macro_surface.sa | HOST | 15.599 | ld | undefined: main | - |
| tests/unit_framework/std_num_strict_sign_cast_macro_surface.sa | HOST | 15.769 | ld | undefined: main | - |
| tests/unit_framework/std_num_unbounded_shift_macro_surface.sa | HOST | 12.998 | ld | undefined: main | - |
| tests/unit_framework/std_num_unchecked_disjoint_bitor_macro_surface.sa | HOST | 16.233 | ld | undefined: main | - |
| tests/unit_framework/std_num_unsigned_overflowing_div_neg_macro_surface.sa | HOST | 14.973 | ld | undefined: main | - |
| tests/unit_framework/std_num_unsigned_wrapping_div_macro_surface.sa | HOST | 13.841 | ld | undefined: main | - |
| tests/unit_framework/std_num_usize_saturating_div_macro_surface.sa | HOST | 11.558 | ld | undefined: main | - |
| tests/unit_framework/std_num_wrapping_add_macro_surface.sa | HOST | 11.460 | ld | undefined: main | - |
| tests/unit_framework/std_num_wrapping_i64_arithmetic_macro_surface.sa | HOST | 10.675 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_next_power_macro_surface.sa | HOST | 14.764 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_next_power_primitive_macro_surface.sa | HOST | 13.425 | ld | undefined: main | - |
| tests/unit_framework/std_num_wrapping_saturating_bit_count_macro_surface.sa | HOST | 13.580 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_saturating_bit_transform_macro_surface.sa | HOST | 11.948 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_saturating_clone_default_macro_surface.sa | HOST | 17.457 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_saturating_cmp_macro_surface.sa | HOST | 12.984 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_saturating_hash_one_macro_surface.sa | HOST | 14.277 | ld | undefined: main | - |
| tests/unit_framework/std_num_wrapping_saturating_ops_macro_surface.sa | HOST | 11.749 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_saturating_pow_bits_macro_surface.sa | HOST | 11.482 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_num_wrapping_u32_arithmetic_macro_surface.sa | HOST | 11.745 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_once_call_once_alias_macro_surface.sa | HOST | 11.508 | ld | undefined: main | - |
| tests/unit_framework/std_once_is_completed_alias_macro_surface.sa | HOST | 11.890 | ld | undefined: main | - |
| tests/unit_framework/std_once_lazy_default_macro_surface.sa | HOST | 13.937 | ld | undefined: main | - |
| tests/unit_framework/std_once_lock_layout_macro_surface.sa | HOST | 11.621 | ld | undefined: main | - |
| tests/unit_framework/std_once_lock_set_get_macro_surface.sa | HOST | 11.620 | ld | undefined: main | - |
| tests/unit_framework/std_once_macro_surface.sa | HOST | 14.104 | ld | undefined: main | - |
| tests/unit_framework/std_once_state_layout_macro_surface.sa | HOST | 10.860 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_once_take_behavior.sa | HOST | 15.135 | ld | undefined: main | - |
| tests/unit_framework/std_ops_bound_intersect_macro_surface.sa | HOST | 11.696 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_bound_map_macro_surface.sa | HOST | 14.345 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_bound_range_empty_macro_surface.sa | HOST | 12.822 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_bound_ref_macro_surface.sa | HOST | 11.291 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_bound_usize_macro_surface.sa | HOST | 13.369 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_control_flow_macro_surface.sa | HOST | 16.414 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_control_flow_methods_macro_surface.sa | HOST | 13.634 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_range_bounds_macro_surface.sa | HOST | 14.240 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_range_contains_macro_surface.sa | HOST | 13.890 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_range_inclusive_inner_macro_surface.sa | HOST | 11.179 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_range_macro_surface.sa | HOST | 16.388 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ops_range_usize_macro_surface.sa | HOST | 14.469 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_option_filter_macro_surface.sa | HOST | 14.890 | ld | undefined: main | - |
| tests/unit_framework/std_option_result_bare_alias_macro_surface.sa | HOST | 13.100 | ld | undefined: main | - |
| tests/unit_framework/std_option_result_branch_macro_surface.sa | HOST | 11.773 | ld | undefined: main | - |
| tests/unit_framework/std_option_result_macro_surface.sa | HOST | 16.015 | ld | undefined: main | - |
| tests/unit_framework/std_option_result_transpose_macro_surface.sa | HOST | 12.364 | ld | undefined: main | - |
| tests/unit_framework/std_option_result_unwrap_or_register_default.sa | HOST | 13.177 | ld | undefined: main | - |
| tests/unit_framework/std_option_some_none_macro_surface.sa | HOST | 11.340 | ld | undefined: main | - |
| tests/unit_framework/std_option_unwrap_or_default_macro_surface.sa | HOST | 12.902 | ld | undefined: main | - |
| tests/unit_framework/std_option_zip_macro_surface.sa | HOST | 12.562 | ld | undefined: main | - |
| tests/unit_framework/std_os_fd_as_fd_macro_surface.sa | HOST | 12.333 | ld | undefined: main | - |
| tests/unit_framework/std_os_fd_macro_surface.sa | HOST | 14.912 | ld | undefined: main,sa_io_stdout | - |
| tests/unit_framework/std_os_string_with_capacity_macro_surface.sa | HOST | 16.387 | ld | undefined: main | - |
| tests/unit_framework/std_os_unix_ffi_hash_one_macro_surface.sa | HOST | 11.517 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_os_unix_ffi_macro_surface.sa | HOST | 14.258 | ld | undefined: main | - |
| tests/unit_framework/std_panic_layout_macro_surface.sa | HOST | 11.074 | ld | undefined: main | - |
| tests/unit_framework/std_path_ancestor_at_alias_macro_surface.sa | HOST | 10.609 | ld | undefined: main | - |
| tests/unit_framework/std_path_buf_clear_macro_surface.sa | HOST | 13.136 | ld | undefined: main | - |
| tests/unit_framework/std_path_buf_method_alias_macro_surface.sa | HOST | 13.634 | ld | undefined: main | - |
| tests/unit_framework/std_path_buf_push_pop_macro_surface.sa | HOST | 11.381 | ld | undefined: main | - |
| tests/unit_framework/std_path_buf_with_capacity_macro_surface.sa | HOST | 14.576 | ld | undefined: main | - |
| tests/unit_framework/std_path_component_at_alias_macro_surface.sa | HOST | 11.274 | ld | undefined: main | - |
| tests/unit_framework/std_path_component_count_macro_surface.sa | HOST | 12.790 | ld | undefined: main | - |
| tests/unit_framework/std_path_exists_macro_surface.sa | HOST | 12.045 | ld | undefined: main | - |
| tests/unit_framework/std_path_file_stem_alias_macro_surface.sa | HOST | 13.357 | ld | undefined: main | - |
| tests/unit_framework/std_path_hash_one_macro_surface.sa | HOST | 11.245 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_path_is_absolute_macro_surface.sa | HOST | 11.777 | ld | undefined: main | - |
| tests/unit_framework/std_path_is_dir_file_macro_surface.sa | HOST | 11.074 | ld | undefined: main | - |
| tests/unit_framework/std_path_layout_macro_surface.sa | HOST | 13.050 | ld | undefined: main | - |
| tests/unit_framework/std_path_macro_surface.sa | HOST | 23.670 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_path_parent_join_macro_surface.sa | HOST | 11.656 | ld | undefined: main | - |
| tests/unit_framework/std_path_process_bytes_alias_surface.sa | HOST | 11.108 | ld | undefined: main | - |
| tests/unit_framework/std_path_strip_prefix_alias_macro_surface.sa | HOST | 11.047 | ld | undefined: main | - |
| tests/unit_framework/std_path_to_str_alias_macro_surface.sa | HOST | 11.388 | ld | undefined: main | - |
| tests/unit_framework/std_phantom_data_default_macro_surface.sa | HOST | 12.470 | ld | undefined: main | - |
| tests/unit_framework/std_pin_macro_surface.sa | HOST | 15.783 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_pin_new_get_macro_surface.sa | HOST | 27.318 | ld | undefined: main | - |
| tests/unit_framework/std_prelude_import_surface.sa | HOST | 13.348 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_as_fd_macro_surface.sa | HOST | 13.462 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_chroot_macro_surface.sa | HOST | 18.280 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_exec_macro_surface.sa | HOST | 13.221 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_groups_macro_surface.sa | HOST | 27.451 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_pidfd_macro_surface.sa | HOST | 20.090 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_stream_chroot_macro_surface.sa | HOST | 23.746 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_stream_groups_macro_surface.sa | HOST | 15.112 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_stream_pidfd_macro_surface.sa | HOST | 16.632 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_stream_uid_gid_macro_surface.sa | HOST | 24.931 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_command_builder_uid_gid_macro_surface.sa | HOST | 21.639 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_exit_status_success_macro_surface.sa | HOST | 15.097 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_id_macro_surface.sa | HOST | 14.958 | ld | undefined: main | - |
| tests/unit_framework/std_process_macro_surface.sa | HOST | 50.188 | ld | undefined: main,sa_fmt_u64_into | E3-dyn-stack |
| tests/unit_framework/std_process_stdio_macro_surface.sa | HOST | 13.827 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_process_windows_macro_surface.sa | HOST | 21.209 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ptr_macro_surface.sa | HOST | 18.700 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_ptr_null_is_null_macro_surface.sa | HOST | 18.616 | ld | undefined: main | - |
| tests/unit_framework/std_rc_arc_new_get_macro_surface.sa | HOST | 15.702 | ld | undefined: main | - |
| tests/unit_framework/std_rc_weak_macro_surface.sa | HOST | 24.576 | ld | undefined: main | - |
| tests/unit_framework/std_refcell_error_layout_macro_surface.sa | HOST | 17.933 | ld | undefined: main | - |
| tests/unit_framework/std_refcell_macro_surface.sa | HOST | 23.015 | ld | undefined: main | - |
| tests/unit_framework/std_refcell_u64_get_set_macro_surface.sa | HOST | 20.326 | ld | undefined: main | - |
| tests/unit_framework/std_release_store_escape_macro_surface.sa | HOST | 29.363 | ld | undefined: main | - |
| tests/unit_framework/std_result_is_ok_and_macro_surface.sa | HOST | 48.851 | ld | undefined: main | - |
| tests/unit_framework/std_result_ok_err_macro_surface.sa | HOST | 15.025 | ld | undefined: main | - |
| tests/unit_framework/std_result_unwrap_or_default_macro_surface.sa | HOST | 27.937 | ld | undefined: main | - |
| tests/unit_framework/std_rwlock_lock_spin_macro_surface.sa | HOST | 186.846 | ld | undefined: main | - |
| tests/unit_framework/std_rwlock_macro_surface.sa | HOST | 30.605 | ld | undefined: main | - |
| tests/unit_framework/std_slice_bare_alias_macro_surface.sa | HOST | 18.187 | ld | undefined: main | - |
| tests/unit_framework/std_slice_get_contains_macro_surface.sa | HOST | 24.730 | ld | undefined: main | - |
| tests/unit_framework/std_slice_is_empty_macro_surface.sa | HOST | 13.077 | ld | undefined: main | - |
| tests/unit_framework/std_slice_macro_surface.sa | HOST | 11.054 | ld | undefined: main | - |
| tests/unit_framework/std_slice_vec_macro_surface.sa | HOST | 33.108 | ld | undefined: main | - |
| tests/unit_framework/std_str_byte_at_alias_macro_surface.sa | HOST | 11.138 | ld | undefined: main | - |
| tests/unit_framework/std_str_char_at_alias_macro_surface.sa | HOST | 14.887 | ld | undefined: main | - |
| tests/unit_framework/std_str_char_count_macro_surface.sa | HOST | 17.850 | ld | undefined: main | - |
| tests/unit_framework/std_string_buf_byte_at_alias_macro_surface.sa | HOST | 20.227 | ld | undefined: main | - |
| tests/unit_framework/std_string_buf_capacity_macro_surface.sa | HOST | 20.873 | ld | undefined: main | - |
| tests/unit_framework/std_string_buf_clear_macro_surface.sa | HOST | 17.476 | ld | undefined: main | - |
| tests/unit_framework/std_string_buf_hash_one_macro_surface.sa | HOST | 18.709 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_string_buf_lit_macro_surface.sa | HOST | 17.313 | ld | undefined: main | - |
| tests/unit_framework/std_string_buf_push_len_macro_surface.sa | HOST | 11.421 | ld | undefined: main | - |
| tests/unit_framework/std_string_chars_bare_alias_macro_surface.sa | HOST | 53.435 | ld | undefined: main | - |
| tests/unit_framework/std_string_contains_macro_surface.sa | HOST | 21.898 | ld | undefined: main | - |
| tests/unit_framework/std_string_error_layout_macro_surface.sa | HOST | 19.941 | ld | undefined: main | - |
| tests/unit_framework/std_string_format_concrete_macro_surface.sa | HOST | 25.245 | ld | undefined: main | - |
| tests/unit_framework/std_string_is_empty_macro_surface.sa | HOST | 13.132 | ld | undefined: main | - |
| tests/unit_framework/std_string_macro_surface.sa | HOST | 100.830 | ld | undefined: main | - |
| tests/unit_framework/std_string_starts_ends_with_macro_surface.sa | HOST | 22.626 | ld | undefined: main | - |
| tests/unit_framework/std_sync_checked_behavior.sa | HOST | 29.678 | ld | undefined: main | - |
| tests/unit_framework/std_sync_defaults_macro_surface.sa | HOST | 23.497 | ld | undefined: main | - |
| tests/unit_framework/std_sync_poison_error_behavior.sa | HOST | 19.950 | ld | undefined: main | - |
| tests/unit_framework/std_sync_poison_error_layout_macro_surface.sa | HOST | 22.236 | ld | undefined: main | - |
| tests/unit_framework/std_testing_prelude_import_surface.sa | HOST | 17.141 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_thread_current_id_macro_surface.sa | HOST | 19.163 | ld | undefined: main | - |
| tests/unit_framework/std_thread_macro_surface.sa | HOST | 15.775 | ld | undefined: main | - |
| tests/unit_framework/std_thread_yield_macro_surface.sa | HOST | 20.697 | ld | undefined: main | - |
| tests/unit_framework/std_time_duration_hash_one_macro_surface.sa | HOST | 18.854 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_time_duration_layout_macro_surface.sa | HOST | 61.978 | ld | undefined: main | - |
| tests/unit_framework/std_time_duration_zero_is_zero_macro_surface.sa | HOST | 87.171 | ld | undefined: main | - |
| tests/unit_framework/std_time_error_layout_macro_surface.sa | HOST | 27.655 | ld | undefined: main | - |
| tests/unit_framework/std_time_instant_now_alias_macro_surface.sa | HOST | 31.177 | ld | undefined: main | - |
| tests/unit_framework/std_time_instant_system_hash_one_macro_surface.sa | HOST | 23.534 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_time_macro_surface.sa | HOST | 14.989 | ld | undefined: main | - |
| tests/unit_framework/std_try_from_error_macro_surface.sa | HOST | 22.453 | ld | undefined: main | - |
| tests/unit_framework/std_vec_clear_macro_surface.sa | HOST | 15.337 | ld | undefined: main | - |
| tests/unit_framework/std_vec_contains_macro_surface.sa | HOST | 26.618 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_binary_search_macro_surface.sa | HOST | 19.630 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_clear_macro_surface.sa | HOST | 16.809 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_contains_pop_if_alias_macro_surface.sa | HOST | 18.660 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_drain_bare_alias_macro_surface.sa | HOST | 12.565 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_drain_range_macro_surface.sa | HOST | 13.565 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_extract_if_alias_macro_surface.sa | HOST | 34.286 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_extract_if_macro_surface.sa | HOST | 22.600 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_front_back_mut_alias_macro_surface.sa | HOST | 22.261 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_hash_one_macro_surface.sa | HOST | 21.300 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_vec_deque_is_empty_macro_surface.sa | HOST | 16.827 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_adapter_collect_macro_surface.sa | HOST | 31.972 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_adapter_state_collect_macro_surface.sa | HOST | 40.514 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_array_window_collect_macro_surface.sa | HOST | 20.953 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_bare_alias_macro_surface.sa | HOST | 21.116 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_collect_ext_macro_surface.sa | HOST | 59.163 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_comparison_macro_surface.sa | HOST | 12.754 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_cursor_macro_surface.sa | HOST | 14.038 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_fold_aggregate_macro_surface.sa | HOST | 40.083 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_for_each_chunk_macro_surface.sa | HOST | 23.035 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_macro_surface.sa | HOST | 19.527 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_mut_macro_surface.sa | HOST | 23.461 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_pair_collect_macro_surface.sa | HOST | 32.139 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_search_macro_surface.sa | HOST | 33.662 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_sequence_collect_macro_surface.sa | HOST | 62.630 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_sorted_partition_macro_surface.sa | HOST | 16.735 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_transform_collect_macro_surface.sa | HOST | 12.886 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_iter_view_clone_macro_surface.sa | HOST | 23.494 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_macro_surface.sa | HOST | 37.071 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_mut_alias_macro_surface.sa | HOST | 32.156 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_push_mut_alias_macro_surface.sa | HOST | 26.401 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_push_pop_macro_surface.sa | HOST | 26.342 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_retain_alias_macro_surface.sa | HOST | 17.387 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_splice_macro_surface.sa | HOST | 50.955 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_split_off_alias_macro_surface.sa | HOST | 21.896 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_truncate_front_macro_surface.sa | HOST | 22.739 | ld | undefined: main | - |
| tests/unit_framework/std_vec_deque_with_capacity_macro_surface.sa | HOST | 14.477 | ld | undefined: main | - |
| tests/unit_framework/std_vec_drain_resize_alias_macro_surface.sa | HOST | 17.828 | ld | undefined: main | - |
| tests/unit_framework/std_vec_extract_if_pop_if_alias_macro_surface.sa | HOST | 17.691 | ld | undefined: main | - |
| tests/unit_framework/std_vec_hash_one_macro_surface.sa | HOST | 19.645 | ld | undefined: main | E3-dyn-stack |
| tests/unit_framework/std_vec_into_iter_adapter_collect_macro_surface.sa | HOST | 16.917 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_adapter_state_collect_macro_surface.sa | HOST | 23.844 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_aggregate_macro_surface.sa | HOST | 37.341 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_array_window_collect_macro_surface.sa | HOST | 20.553 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_bare_alias_macro_surface.sa | HOST | 21.636 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_clone_macro_surface.sa | HOST | 24.187 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_collect_macro_surface.sa | HOST | 18.649 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_comparison_macro_surface.sa | HOST | 15.818 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_cursor_ops_macro_surface.sa | HOST | 26.083 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_default_macro_surface.sa | HOST | 18.260 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_fold_macro_surface.sa | HOST | 30.547 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_for_each_macro_surface.sa | HOST | 54.586 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_macro_surface.sa | HOST | 16.631 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_min_max_by_macro_surface.sa | HOST | 27.440 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_next_chunk_macro_surface.sa | HOST | 22.352 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_pair_collect_macro_surface.sa | HOST | 19.138 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_partition_macro_surface.sa | HOST | 29.651 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_search_macro_surface.sa | HOST | 33.350 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_sequence_collect_macro_surface.sa | HOST | 50.264 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_slice_macro_surface.sa | HOST | 10.729 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_sorted_macro_surface.sa | HOST | 26.924 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_trait_alias_macro_surface.sa | HOST | 14.188 | ld | undefined: main | - |
| tests/unit_framework/std_vec_into_iter_transform_collect_macro_surface.sa | HOST | 45.836 | ld | undefined: main | - |
| tests/unit_framework/std_vec_iter_macro_surface.sa | HOST | 15.576 | ld | undefined: main | - |
| tests/unit_framework/std_vec_iter_mut_trait_macro_surface.sa | HOST | 16.027 | ld | undefined: main | - |
| tests/unit_framework/std_vec_iter_trait_clone_macro_surface.sa | HOST | 25.028 | ld | undefined: main | - |
| tests/unit_framework/std_vec_leak_spare_try_remove_alias_macro_surface.sa | HOST | 18.450 | ld | undefined: main | - |
| tests/unit_framework/std_vec_macro_surface.sa | HOST | 49.656 | ld | undefined: main | - |
| tests/unit_framework/std_vec_push_pop_macro_surface.sa | HOST | 14.894 | ld | undefined: main | - |
| tests/unit_framework/std_vec_retain_alias_macro_surface.sa | HOST | 15.762 | ld | undefined: main | - |
| tests/unit_framework/std_vec_search_dedup_alias_macro_surface.sa | HOST | 18.622 | ld | undefined: main | - |
| tests/unit_framework/std_vec_with_capacity_macro_surface.sa | HOST | 18.964 | ld | undefined: main | - |
| tests/unit_framework/std_wrapping_arith_macro_surface.sa | HOST | 128.856 | ld | undefined: main | - |
| tests/unit_framework/std_wrapping_range_macro_surface.sa | HOST | 14.258 | ld | undefined: main | - |
| tests/unit_framework/support/index.sa | HOST | 561.306 | ld | undefined: main,sa_mem_set | - |
| tests/unit_framework/support/json_regex.sa | HOST | 32.967 | ld | undefined: main,sa_json_parse,sa_json_kind,sa_json_free,sa_json_value_count,sa_json_object_get... | - |
| tests/unit_framework/support/stdlib_surface.sa | HOST | 40.764 | ld | undefined: main,sa_mem_set,sa_mem_copy,sa_string_concat,sa_fmt_buffer_data,sa_fmt_buffer_len... | - |
| tests/unit_framework/unwrap_or_register_default_main.sa | PASS | 20.115 | link-ok | run_rc=0 | - |
| tests/unit_test_arc_barrier123.sa | HOST | 16.740 | ld | undefined: sa_mem_free,sa_fmt_i64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free | - |
| tests/unit_test_arc_double_free.sa | HOST | 13.524 | ld | undefined: main,sa_mem_free | - |
| tests/unit_test_basic.sa | HOST | 13.340 | ld | undefined: main | - |
| tests/unit_test_ignored.sa | HOST | 43.524 | ld | undefined: main | - |
| tests/unit_test_jobs_parallel.sa | HOST | 13.192 | ld | undefined: main,sa_time_sleep_ms | - |
| tests/unit_test_should_panic.sa | HOST | 14.244 | ld | undefined: main | - |
| tests/vec_deque_fixture.sa | PASS | 18.247 | link-ok | run_rc=1 | - |
| tests/vec_fixture.sa | PASS | 22.145 | link-ok | run_rc=-11 | - |
| tests/wasm32_ptr_repr_chk.sa | HOST | 15.043 | ld | undefined: mmap,munmap | - |
| tests/wasm32_ptr_repr_f34.sa | HOST | 24.517 | ld | undefined: mmap,munmap | - |
| tests/wasm32_ptr_repr_ret.sa | HOST | 16.054 | ld | undefined: mmap | - |
| tests/wasm32_std_uam_client.sa | HOST | 24.857 | ld | undefined: sa_growvec_new,sa_growvec_push,sa_growvec_len,sa_growvec_data_ptr,sa_mem_copy_nonoverlapping,sa_growvec_free | - |

