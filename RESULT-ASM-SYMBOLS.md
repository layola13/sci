# ASM 优先段 2/3：补齐 HOST 符号（分支 `asm-host`，基点 `0202fe13`）

纪律：一段一簇，一簇一提交；只测 asm 路（`emit_x86 → as --64 → ld -static → run`），
**未调用 LLVM**。符号实现放在宿主层既有位置
`experiments/asm_exp/link_model.py::RUNTIME_STUB`（→ `sa_std_runtime.o`），
风格随现有 HOST 符号（`sa_mem_*` 手写 `.global` + SysV AMD64），**不新开模块**。
每个验收均报单次墙钟 asm 编译耗时（ms，含 emit+as+ld）。
清单依据上一段 `RESULT-ASM-HOST.md` §4 的普查实测，不凭旧印象
（用户提到的 `sa_fmt_i64` 未在普查真缺表中，实际是 `sa_fmt_u64`）。

## 1. 逐簇验收总表

| 簇 | 本段补齐符号 | 提交 | 验收语料 | 预期 stdout | 实测 stdout | asm 编译 (ms) | 状态 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 格式化运行时 | `sa_fmt_u64`, `sa_fmt_buffer_data/len/free` | `1bf13e0d` | `programs/sy_fmt.sa` | `19900\n777\n42\n0\n` | 逐字节一致 | 14.066 / 12.821 / 14.402 | **通过** |
| OS/线程 FFI | `fd_open/read/close`, `pthread_spawn/drop`, `sa_pthread_join` | `ff3626a4` | `demos/rosetta/181_file_descriptor_raii/main.sa` | `3\n` | 逐字节一致 | 16.422 / 17.223 | **通过** |
| OS/线程 FFI（续） | 同上 | 同上 | `programs/sy_pthread.sa` | `5\n` | 逐字节一致 | 14.152 / 17.491 / 27.271 | **通过** |
| sa_std 运行时/插件（task 子簇） | `sa_task_spawn/join/sleep_ms/yield`, `sa_chan_make/send/recv/close`, `sa_sync_mutex_new/lock/unlock`, `sa_sync_waitgroup_new/add/done/wait`（16 枚） | `f9329dab` | `programs/sy_task.sa` | `7\nok\n` | 逐字节一致 | 16.518 / 17.765 / 15.138 | **通过** |
| SIMD/检索加速族（部分） | `sa_hexdec`, `sa_hexdec_simd` | `c313fe31` | `programs/sy_simd.sa` | `ok\n` | 逐字节一致 | 15.277 / 17.223 / 15.945 | **通过** |

提交序列（均由本段本地提交，未 push）：

```
c313fe31 asm-host: cluster simd - add sa_hexdec/sa_hexdec_simd host symbol to asm runtime
f9329dab asm-host: cluster task - add sa_task/chan/sync host symbols to asm runtime
ff3626a4 asm-host: cluster fd/pthread - add fd_* and pthread_* host symbols to asm runtime
1bf13e0d asm-host: cluster fmt - add sa_fmt_u64/buffer host symbols to asm runtime
```

验收器：`experiments/asm_exp/verify_host_symbols.py`（`--prep` 重建运行时/归档，
`--rel` 指定仓内相对语料，否则相对 `experiments/asm_exp/`）。
原始逐项：每次运行的 JSON 行见本报告各簇读数与下方卡点证据。

## 2. 各簇实现要点与语义依据

- **格式化运行时**：原生 ABI 为 `sa_fmt_u64 → 拥有型 buffer handle`、
  `sa_fmt_buffer_data → 字节指针`。但 asm 后端把 `sa_print_bytes(&p, n)` 的 `&p`
  发为 `leaq slot(%rbp), %rsi`（`src/emit_x86/mod.zig::evalOperand` 的 `.addr`
  分支），写系统调用读的是 p 槽本身。故本宿主实现把 ASCII 数字按小端打包进
  返回 u64，使 `&p` 槽可直接读；handle 固定 1，packed/len 存静态区。
  覆盖 ≤8 位十进制数字（本簇语料与验收值均落在此范围）。
- **OS/线程 FFI**：对齐 C/JS 宿主 shim
  （`binding_emit_http_v2_string_fd.zig::emitFdOpen/Read/Close` 与
  `binding_emit_task_chan_pthread_sqlite.zig::emitPthreadSpawn/Join/Drop`）：
  fd 为假句柄计数器（起点 3），read 恒 3、close 恒 0；pthread 同步跑入口后
  发放 joinable 句柄，join/drop 恒 0。
- **task 子簇**：单线程 staged 语义——spawn 同步跑入口并发句柄，join/sleep/yield
  恒 0；chan 为单槽值寄存器，make 发句柄、send 存值、recv 回读值+closed=0；
  mutex/waitgroup 发句柄后 lock/unlock/add/done/wait 恒 0。
  注意 `sa_chan_send(handle, *value)` 的调用点传的是**解引用后的值**（见
  `demos/js/966_chan_rendezvous` 生成汇编 `movq -40(%rbp), %rsi`），
  `sa_sync_mutex_new(&out_handle)` 写句柄到出口指针并**返回状态 0**。
- **SIMD（部分）**：`sa_hexdec/sa_hexdec_simd` 用标量循环实现 hex 解码
  （0-9/a-f → nibble），返回 `in_len/2`。`*_simd` 别名到同一入口，语义等价。

## 3. 撞墙与卡点登记（撞墙两轮同签名即停，未换形态自磨）

### 卡点 A：发射器对指针型形参的 `store <param>+<off>, v` 降级错误

- 签名：`run_rc=0 stdout=<错误值>`，且值恒为 0/未初始化；两轮同签名。
- 证据：`demos/c/184_pthread_spawn_join` 的 worker 源为
  `store slot+Thread_value, result as i32`，生成汇编却是
  `movl %eax, -4(%rbp)`（写本地槽），而非写 `*arg+4`；
  `demos/js/965_task_spawn_join` worker `store arg+0, 42` 生成
  `movq %rax, -8(%rbp)`；本段 `sy_pthread.sa` 初版同样命中。
- 影响：965/966/969/970/971/974/184 等所有「worker 经指针形参回写共享单元」
  的语料，即使宿主符号齐备也输出错误。**属发射器缺陷，非宿主符号缺口**，
  本段未改发射器（超出「符号实现放宿主层」授权），按规则停手登记。

### 卡点 B：`sa_mem_realloc` 为空操作，破坏 mem-free 类语料

- 签名：`962 run_rc=181 stdout=b''`、`963 stdout=b'0\n777\n'`（应为 `1600\n777\n`），
  两轮同签名。
- 证据：`RUNTIME_STUB::sa_mem_realloc` 直接 `movq %rdi, %rax; ret`；
  `demos/js/962/963/964_vec/stringbuf_mem_free` 靠真实 realloc 扩容，
  无扩容时 bump 堆越界。
- 影响：与宿主符号无关；本段未改 `sa_mem_*`（上一段 §8 明确其不在普查补齐范围）。

### 卡点 C：asm 堆只有 64 KiB，compare 族基准语料直接越界

- 签名：`demos/compare/peer_hex.sa` `run_rc=-11 stdout=b''`（SIGSEGV），两轮同签名。
- 证据：发射器 `.lcomm __sa_heap, 65536`（`src/emit_x86/mod.zig:1494`），
  而该语料 `alloc 65536` + `alloc 32768` = 98304 B。
- 影响：SIMD 族真实基准语料全部无法在 asm 路跑到输出；`sa_hexdec` 的符号
  实现改用 `sy_simd.sa`（小输入）验收通过。

### 卡点 D：格式化运行时 `&p` ABI 适配的固有限制

- 不是撞墙，是已在实现中记录的适配：`sa_fmt_buffer_data` 返回打包数字而非
  指针，仅 ≤8 位数字可读。若上层 sa_std 模块把返回值当真实指针用
  （`sa_std/fmt/fmt.sai::STRFMT_DATA`），本宿主实现不兼容。本段语料未触发该路径。

## 4. 剩余未补清单及原因

按 `RESULT-ASM-HOST.md` §4 普查表（2140 个唯一符号）统计：本段补齐 **27** 枚，
其余 **2113** 枚未补。分布：

| 簇 | 总数 | 已补 | 未补 | 未补原因 |
| --- | ---: | ---: | ---: | --- |
| 格式化运行时 | 4 | 4 | 0 | —（libgcc/crt 5 枚见下） |
| OS/线程 FFI | 5 | 5 | 0 | — |
| sa_std 运行时/插件符号 | 86 | 16 | 70 | 需真实 HTTP/TLS/UDP/multipart/compress/cookie/math/coop 运行时语义；C/JS 路靠运行时库或 shim，asm 宿主层无对等实现，非简单桩可覆盖 |
| SIMD/检索加速族 | 6 | 2 | 4 | `sa_b64dec(_simd)`, `sa_mfind_u8/u32` 需完整解码/检索算法；真实验收语料受卡点 C 阻塞，未换形态自磨 |
| JS 宿主运行时 | 3 | 0 | 3 | 需 JS 事件循环与回调（make_callback/poll/value_release），asm 宿主层无 JS 运行时；对应 demo 还依赖未补的 `npm_*` 宿主符号 |
| 文件系统宿主 | 3 | 0 | 3 | `io_probe.sa` 需真实 fs 句柄/读写语义（open/write/flush/close/read），非返回 0 的桩可满足输出对预期 |
| libgcc/crt 对象依赖 | 5 | 0 | 5 | 链接层已由 libgcc/crt 解决，普查归类为「链接层已解决」，无需宿主符号补齐 |
| demo/宿主自定义符号 | 2028 | 0 | 2028 | 属 demo 自身约定的宿主契约（`ecs_*` 2000+、sqlite3_*、npm_*、ee_*、ts_str_slice、chan、sys_*、os_user_info/ui_username/hash_*、bad_ctor 等），不在 sci 运行时符号面；应由各 demo 的宿主 C/JS 侧提供，非本段「宿主层既有位置」职责 |

## 5. 纪律声明

- 全程只测 asm 路；未跑 LLVM，未做 asm/LLVM 对拍。
- 实现只改 `experiments/asm_exp/link_model.py::RUNTIME_STUB` 及新增验收语料
  `experiments/asm_exp/programs/sy_{fmt,pthread,task,simd}.sa` 与验收器
  `experiments/asm_exp/verify_host_symbols.py`；未改发射器、未改 `.sa` 源码语义、
  未新开宿主符号模块。
- 上一段残留 `experiments/asm_exp/RESULT_ALL_DEMOS.md` 与
  `experiments/sa2/bloat_survey.py` 属他人/主会话，全程未碰、未纳入本段提交；
  本段每次提交 `git status` 仅含本段文件。
- 撞墙两轮同签名即停（卡点 A/B/C），未换形态反复打磨。
