# SA2 硬化扫 · 第 1 批（RESULT-SA2-HARDEN-1）

## 0. 范围与铁规

- 分支：`sa2`（起点 `5997ac3d`，第 2 期 scope-exit auto-`!` 收尾提交）。
- 目录：`experiments/sa2/`；本批工作区 `experiments/sa2/harden1/`。
- SA2 仍是**纯文本语法糖**：`.sa2` → `.sa`，交给现有 `sa check` / `sa run` 管线，编译器零改动。
- 只跑本批对拍，**未跑全量测试套件**；未改 `sa_std` 任何源文件（仅在源目录临时生成展开产物做校验，校验后删除）。
- 边界处理：撞到无法机械表达的结构即停下登记原因，不硬改、不自创语义、不复制代码块或引入结果槽。

---

## 1. 盘点：`sa_std` 手写 `.sa` 总数与清单

口径：`sa_std/` 下扩展名为 `.sa` 的文件（**只数 `.sa`，不含 `.sai`**）。

- **`.sa` 总数：285**
- `.sai`（接口文件，按要求排除）：86
- 其他（`.sal` 201 / `.sla` 81 / `.md` 22 / `.mod` 1）不在本次盘点口径内。

清单（285 项，按路径字典序）：

```
sa_std/alloc/growvec.sa
sa_std/alloc/prelude.sa
sa_std/alloc/string.sa
sa_std/alloc/vec.sa
sa_std/any.sa
sa_std/array.sa
sa_std/ascii.sa
sa_std/binary_heap.sa
sa_std/borrow.sa
sa_std/btree_map.sa
sa_std/btree_set.sa
sa_std/char.sa
sa_std/cmp.sa
sa_std/collections/binary_heap.sa
sa_std/collections/btree/btree_map.sa
sa_std/collections/btree/btree_set.sa
sa_std/collections/btree_map.sa
sa_std/collections/btree_set.sa
sa_std/collections/deque/vec_deque.sa
sa_std/collections/growvec/growvec.sa
sa_std/collections/hashmap/hashmap.sa
sa_std/collections/hashmap.sa
sa_std/collections/hashset/hashset.sa
sa_std/collections/hashset.sa
sa_std/collections/heap/binary_heap.sa
sa_std/collections/linked_list.sa
sa_std/collections/prelude.sa
sa_std/collections/vec_deque.sa
sa_std/collections/vec/vec_runtime_macros.sa
sa_std/collections/vec/vec.sa
sa_std/convert.sa
sa_std/core/arc.sa
sa_std/core/ascii.sa
sa_std/core/bit.sa
sa_std/core/box.sa
sa_std/core/cell/arc.sa
sa_std/core/cell/cell.sa
sa_std/core/cell/rc.sa
sa_std/core/cell/refcell.sa
sa_std/core/cell.sa
sa_std/core/cell/weak.sa
sa_std/core/cleanup.sa
sa_std/core/control/control.sa
sa_std/core/control.sa
sa_std/core/derive/derive.sa
sa_std/core/derive/dispatch.sa
sa_std/core/derive.sa
sa_std/core/dispatch.sa
sa_std/core/error/error.sa
sa_std/core/future/future.sa
sa_std/core/future.sa
sa_std/core/future/task.sa
sa_std/core/future/waker.sa
sa_std/core/hash/hasher.sa
sa_std/core/hash/probe.sa
sa_std/core/hash.sa
sa_std/core/iter/iter.sa
sa_std/core/iter/loop.sa
sa_std/core/iter.sa
sa_std/core/loop.sa
sa_std/core/marker/marker.sa
sa_std/core/marker/phantom_data.sa
sa_std/core/marker/prelude.sa
sa_std/core/memory/box.sa
sa_std/core/memory/cleanup.sa
sa_std/core/memory/manually_drop.sa
sa_std/core/memory/mem.sa
sa_std/core/memory/prelude.sa
sa_std/core/memory/raw.sa
sa_std/core/mem.sa
sa_std/core/num/bit.sa
sa_std/core/num/math.sa
sa_std/core/num/nonzero.sa
sa_std/core/num/num.sa
sa_std/core/num/prelude.sa
sa_std/core/option/option.sa
sa_std/core/option.sa
sa_std/core/panic/panic.sa
sa_std/core/panic.sa
sa_std/core/prelude.sa
sa_std/core/ptr/ptr.sa
sa_std/core/rc.sa
sa_std/core/refcell.sa
sa_std/core/result/result.sa
sa_std/core/result.sa
sa_std/core/rust_core.sa
sa_std/core/sa_core.sa
sa_std/core/slice.sa
sa_std/core/slice/slice.sa
sa_std/core/slice/sort.sa
sa_std/core/task.sa
sa_std/core/trait_object.sa
sa_std/core/types/any.sa
sa_std/core/types/array.sa
sa_std/core/types/ascii.sa
sa_std/core/types/borrow.sa
sa_std/core/types/char.sa
sa_std/core/types/cmp.sa
sa_std/core/types/convert.sa
sa_std/core/types/cow.sa
sa_std/core/types/default.sa
sa_std/core/types/ops.sa
sa_std/core/types/pin.sa
sa_std/core/types/trait_object.sa
sa_std/core/waker.sa
sa_std/core/weak.sa
sa_std/cow.sa
sa_std/crypto/prelude.sa
sa_std/cstring.sa
sa_std/db/prelude.sa
sa_std/db/storage/plugin_sqlite.sa
sa_std/default.sa
sa_std/dtls.sa
sa_std/duration.sa
sa_std/encoding/json.sa
sa_std/encoding/prelude.sa
sa_std/env.sa
sa_std/error.sa
sa_std/ffi/cstring.sa
sa_std/ffi/prelude.sa
sa_std/ffi.sa
sa_std/fmt/debug/prelude.sa
sa_std/fmt/display/prelude.sa
sa_std/fmt/format/format.sa
sa_std/fmt/format/prelude.sa
sa_std/fmt/format/string_format.sa
sa_std/fmt/prelude.sa
sa_std/fmt.sa
sa_std/fs.sa
sa_std/future.sa
sa_std/growvec.sa
sa_std/hashmap.sa
sa_std/hash.sa
sa_std/hashset.sa
sa_std/http2.sa
sa_std/http/client/plugin_http_async.sa
sa_std/http/http2.sa
sa_std/http/prelude.sa
sa_std/http/server/plugin_http_server.sa
sa_std/instant.sa
sa_std/io/buffer/bufio.sa
sa_std/io/buffer/buf_reader.sa
sa_std/io/buffer/buf_writer.sa
sa_std/io/buffer/cursor.sa
sa_std/io/buffer/prelude.sa
sa_std/io/bufio.sa
sa_std/io/buf_reader.sa
sa_std/io/buf_writer.sa
sa_std/io/file/fs.sa
sa_std/io/file/path.sa
sa_std/io/file/prelude.sa
sa_std/io/handle.sa
sa_std/io/prelude.sa
sa_std/io/print/prelude.sa
sa_std/io/print/print.sa
sa_std/io/print.sa
sa_std/io.sa
sa_std/io/stdin/prelude.sa
sa_std/io/stdin/stdin.sa
sa_std/io/stdout/prelude.sa
sa_std/io/stdout/stdout.sa
sa_std/iter.sa
sa_std/join_handle.sa
sa_std/libsa_async.sa
sa_std/manually_drop.sa
sa_std/marker/phantom_data.sa
sa_std/marker/prelude.sa
sa_std/marker.sa
sa_std/m_async.sa
sa_std/math.sa
sa_std/mem/manually_drop.sa
sa_std/mem/prelude.sa
sa_std/mem.sa
sa_std/net/dtls.sa
sa_std/net/netx.sa
sa_std/net/prelude.sa
sa_std/net/quic.sa
sa_std/net.sa
sa_std/net/socket/net.sa
sa_std/net/tls_client.sa
sa_std/net/tls_server.sa
sa_std/net/ws_client.sa
sa_std/netx.sa
sa_std/nonzero.sa
sa_std/num/nonzero.sa
sa_std/num/prelude.sa
sa_std/num.sa
sa_std/ops.sa
sa_std/option.sa
sa_std/os/env.sa
sa_std/os/fd.sa
sa_std/os/prelude.sa
sa_std/os/process.sa
sa_std/os/term.sa
sa_std/os/unix_ffi.sa
sa_std/panic.sa
sa_std/path.sa
sa_std/phantom_data.sa
sa_std/pin.sa
sa_std/plugin_async.sa
sa_std/plugin_http_async.sa
sa_std/plugin_http_server.sa
sa_std/plugin_sqlite.sa
sa_std/prelude.sa
sa_std/process.sa
sa_std/ptr.sa
sa_std/quic.sa
sa_std/result.sa
sa_std/rust_core.sa
sa_std/sort.sa
sa_std/string/builder/str_from_const.sa
sa_std/string/builder/string_format.sa
sa_std/string_format.sa
sa_std/string.sa
sa_std/string/string/cstring.sa
sa_std/string/string/string.sa
sa_std/string/ts/ts_string.sa
sa_std/string/ts/ts_unicode.sa
sa_std/string/utf8/ascii.sa
sa_std/string/utf8/char.sa
sa_std/sync/atomic/atomic.sa
sa_std/sync/atomic.sa
sa_std/sync/barrier.sa
sa_std/sync/condvar.sa
sa_std/sync/mpsc_list.sa
sa_std/sync/mpsc.sa
sa_std/sync/mutex/mutex.sa
sa_std/sync/mutex.sa
sa_std/sync/once/once.sa
sa_std/sync/once.sa
sa_std/sync/poison.sa
sa_std/sync/prelude.sa
sa_std/sync/rwlock/rwlock.sa
sa_std/sync/rwlock.sa
sa_std/task/future.sa
sa_std/task/join/join_handle.sa
sa_std/task/libsa_async.sa
sa_std/task/m_async.sa
sa_std/task/plugin_async.sa
sa_std/task/prelude.sa
sa_std/task.sa
sa_std/task/spawn/thread_local.sa
sa_std/task/spawn/thread.sa
sa_std/task/task.sa
sa_std/term.sa
sa_std/testing/mock_io.sa
sa_std/testing/prelude.sa
sa_std/text/prelude.sa
sa_std/text/regex.sa
sa_std/thread/join_handle.sa
sa_std/thread_local.sa
sa_std/thread/prelude.sa
sa_std/thread.sa
sa_std/time/duration.sa
sa_std/time/instant.sa
sa_std/time/prelude.sa
sa_std/time.sa
sa_std/time/time.sa
sa_std/tls_client.sa
sa_std/tls_server.sa
sa_std/tree_sitter/prelude.sa
sa_std/tree_sitter/ts_array.sa
sa_std/tree_sitter/ts_host.sa
sa_std/tree_sitter/ts_jsval.sa
sa_std/tree_sitter/ts_jsx.sa
sa_std/tree_sitter/ts_math.sa
sa_std/tree_sitter/ts_num.sa
sa_std/tree_sitter/ts_object.sa
sa_std/tree_sitter/ts_promise.sa
sa_std/tree_sitter/ts_string.sa
sa_std/tree_sitter/ts_unicode.sa
sa_std/ts_array.sa
sa_std/ts_host.sa
sa_std/ts_jsval.sa
sa_std/ts_jsx.sa
sa_std/ts_math.sa
sa_std/ts_num.sa
sa_std/ts_object.sa
sa_std/ts_promise.sa
sa_std/ts_string.sa
sa_std/ts_unicode.sa
sa_std/vec_deque.sa
sa_std/vec_runtime_macros.sa
sa_std/vec.sa
sa_std/ws_client.sa
```

---

## 2. 本批清单（按文件从小到大，约 20 个含函数体的 `.sa`）

“含函数体”判定：文件内出现形如 `@[export ]name(...) -> T:` 的函数头（仅 `@import` 的 prelude/shim 不计）。
按字节数升序取前 20 个；两个同名 `ts_string.sa` 以 `ts_string` / `ts_string_ts` 区分。

| # | 本地名 | 字节 | 源路径 | `@main` |
|---|--------|------|--------|---------|
| 1 | ts_host | 1374 | `sa_std/tree_sitter/ts_host.sa` | 无 |
| 2 | ts_jsx | 1997 | `sa_std/tree_sitter/ts_jsx.sa` | 无 |
| 3 | ts_unicode | 2329 | `sa_std/tree_sitter/ts_unicode.sa` | 无 |
| 4 | barrier | 2869 | `sa_std/sync/barrier.sa` | 无 |
| 5 | ts_object | 3243 | `sa_std/tree_sitter/ts_object.sa` | 无 |
| 6 | sort | 3429 | `sa_std/core/slice/sort.sa` | 无 |
| 7 | ts_promise | 3532 | `sa_std/tree_sitter/ts_promise.sa` | 无 |
| 8 | mock_io | 3653 | `sa_std/testing/mock_io.sa` | 无 |
| 9 | mutex | 5087 | `sa_std/sync/mutex/mutex.sa` | 无 |
| 10 | ts_math | 6144 | `sa_std/tree_sitter/ts_math.sa` | 无 |
| 11 | condvar | 6475 | `sa_std/sync/condvar.sa` | 无 |
| 12 | mpsc_list | 7740 | `sa_std/sync/mpsc_list.sa` | 无 |
| 13 | ts_jsval | 8177 | `sa_std/tree_sitter/ts_jsval.sa` | 无 |
| 14 | raw | 9500 | `sa_std/core/memory/raw.sa` | 无 |
| 15 | growvec | 9951 | `sa_std/alloc/growvec.sa` | 无 |
| 16 | once | 12968 | `sa_std/sync/once/once.sa` | 无 |
| 17 | rwlock | 13337 | `sa_std/sync/rwlock/rwlock.sa` | 无 |
| 18 | ts_num | 16831 | `sa_std/tree_sitter/ts_num.sa` | 无 |
| 19 | ts_string | 17225 | `sa_std/tree_sitter/ts_string.sa` | 无 |
| 20 | ts_string_ts | 17241 | `sa_std/string/ts/ts_string.sa` | 无 |

---

## 3. 逐文件结论

结论口径：**过** = 产出 `.sa2`、展开成功、展开后 `sa check` 通过；**不过** = 已产出 `.sa2` 但展开/check 失败；
**边界登记** = 撞到规则边界，未产出 `.sa2`，不硬改。

### 3.1 过（8 个）

| 文件 | 改写内容（两期能力） | 结构化块 | 原 `sa check` | 展开后 `sa check` |
|------|---------------------|---------|---------------|-------------------|
| `barrier` | `__barrier_wait_spin` 的 leader/follower 分支 → `if/else` | 1 | ok, 76 instr | ok, 77 instr |
| `growvec` | `sa_growvec_push` 的 `full` 分支 → `if full { panic }` | 1 | ok, 417 instr | ok, 417 instr |
| `mock_io` | `sa_mock_io_write` 的 `fits` 分支 → `if/else`，拷贝循环 → `while` | 2 | ok, 131 instr | ok, 134 instr |
| `mpsc_list` | `sa_mpsc_list_try_recv` 的 `disconnected` 分支 → `if/else` | 1 | ok, 2910 instr | ok, 2910 instr |
| `mutex` | `__mutex_lock_spin` 自旋 → `while` + `if/else`；省略 `L_MT_OK` 的 `!start`，由 auto-`!` 在 `return 1` 前补回 | 2 | ok, 101 instr | ok, 106 instr |
| `once` | `__once_wait_ready` 自旋 → `while not_ready` | 1 | ok, 72 instr | ok, 76 instr |
| `raw` | `sa_mem_copy` 的拷贝循环 → `while more` | 1 | ok, 161 instr | ok, 166 instr |
| `sort` | `sort_partition_bounds` 分区循环 → `while more` + `if/else`；省略 `!pivot`，由 auto-`!` 在 `return` 前补回 | 2 | ok, 307 instr | ok, 314 instr |

说明：

- 循环条件的求反（`more = eq done, 0` / `not_ready = eq ready, 0`）是普通 SA 行，按设计 §1.4.5 由源程序负责条件寄存器更新；展开器只搬运标签与跳转。
- `!start`（mutex）与 `!pivot`（sort）均为 RHS `call` 的 eligible 声明，省略后由第 2 期 auto-`!` 原样补回；已核对展开产物中对应 `!` 行的存在与位置。
- 其余 `!`（函数参数、`stack_alloc`、标量、汇合点）按设计 §8.1/§8.2 保持手写，未删改。

### 3.2 不过（0 个）

本批没有“已产出 `.sa2` 但展开或 `sa check` 失败”的文件。

### 3.3 边界登记（12 个）

| 文件 | 原 `sa check` | 边界原因 |
|------|---------------|----------|
| `ts_host` | ok | 函数体仅 `r = call @sa_host_is_bun()` + `return r`：无控制流可结构化；`r` 被 `return` move 走，无 eligible `!` 可省略。两期能力无可施加点。 |
| `ts_jsx` | MemoryLeak | 无控制流；原文件借用参数 `tag`/`props`/`children` 与存入句柄的 `e` 均未 `!`。补这些手写 `!` 属 §8.1 的参数释放边界，不属两期能力，不硬改。 |
| `ts_unicode` | MemoryLeak | 共享汇合块 `L_TUN_EMPTY` 被 `is_empty` 与 `is_zero` 两条分支共用；结构化需复制该块，非机械展开。且原文件参数未 `!`（§8.1）。 |
| `ts_object` | MemoryLeak | 单函数循环本身可结构化，但原文件所有参数与中间量（`noff`/`naddr`/`nh`/`np`/`nl` 等）均未 `!`，需在两个 `return` 手工补大量 `!`，超出 auto-`!` 覆盖范围（§8.1/§8.2）。 |
| `ts_promise` | MemoryLeak | 同 `ts_object`：`ts_promise_resolve_*` 的参数/中间量未 `!`，需手工补；不在两期能力内。 |
| `ts_math` | MemoryLeak | 原文件函数参数与中间量未 `!`，需手工补（§8.1/§8.2）。 |
| `ts_jsval` | MemoryLeak | 同上。 |
| `ts_num` | MemoryLeak | 同上。 |
| `ts_string` | MemoryLeak | 同上。 |
| `ts_string_ts` | MemoryLeak | 同上。 |
| `condvar` | ok | CFG 存在共享汇合标签（`L_RELOCK` / `L_TO_RELOCK` 被两路共用），且 `[MACRO]` 内含参数化标签（如 `L_COND_WW_HEAD_%cond_reg`）与跨块跳转；结构化需复制代码块或引入结果槽（新语义），宏内部自动补 `!` 亦属 §9 本期不做。 |
| `rwlock` | ok | `__rwlock_release_read` 的重试循环与初始读共用 `L_ENTRY`，`L_RELEASE_UNDERFLOW` 为共享 panic 出口；结构化需复制块或引入结果槽，超出机械展开。 |

说明：`MemoryLeak` 均指 `sa check` 报 `error[MemoryLeak]: live registers remain at function exit`，为原文件在验收命令下的既有状态，已逐个实测；未对这些文件做任何“让 check 过”的手工编辑。

---

## 4. 失败名集

- **不过（改写后失败）名集：∅**（空集，本批 8 个改写全部通过 `sa check`）。
- **边界登记名集（12）**：`ts_host`, `ts_jsx`, `ts_unicode`, `ts_object`, `ts_promise`, `ts_math`, `ts_jsval`, `ts_num`, `ts_string`, `ts_string_ts`, `condvar`, `rwlock`。

---

## 5. 对拍方法与证据

1. `.sa2` 由原 `.sa` 逐字复制后仅做第 3.1 节所列的最小改动；改写文件存于 `experiments/sa2/harden1/*.sa2`，原文件副本存于 `*.orig.sa` 便于 diff。
2. 展开产物写到**源文件所在目录**的临时文件（如 `sa_std/core/memory/raw.harden1.sa`），保证相对 `@import` 与原文件解析一致；校验后删除，未污染 `sa_std`。
3. 底线：`sa check <展开产物>` 通过。8/8 通过。
4. 退出码/stdout：本批 20 个原文件**均无 `@main`**，无法直接 `sa run`。为覆盖该项，对 `raw` 增加同一 `@main` 探针（追加到原文件与展开产物末尾，两侧完全一致）：

   ```
   @main() -> i32:
   L_MAIN:
       buf = stack_alloc 8
       call @sa_mem_set(&buf, 65, 4)
       v = load buf+0 as u8
       return v
   ```

   实测：原文件 `exit=65`、stdout 空；展开产物 `exit=65`、stdout 空。**退出码一致、stdout 一致**。

5. 逐文件原始核验输出：`experiments/sa2/harden1/final-check.txt`。
6. 未跑 `zig test` / 全量 acceptance / 全量 demo 扫描；仅本批 8 个改写 + 1 组运行时探针。

---

## 6. 复现

```bash
cd <repo>
experiments/sa2/harden1/check.sh          # 展开 + sa check，结果见 check.out
cat experiments/sa2/harden1/final-check.txt
```

`check.sh` 只处理 `harden1/*.sa2`（本批 8 个），逐个在源目录临时展开、校验、清理，不触碰其他文件。

---

## 7. 仓库状态备注

工作区预先存在他人未提交改动（基准耗时数字变更），本次未读取细节、未修改、未加入提交。
提交仅含 `experiments/sa2/`。
