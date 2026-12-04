# ASM 队列 41g：剩余各族 sa_std 运行时符号补真实语义（分支 `asm-host`，基点 `519cb545`）

纪律：只走 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM**。
发射器由当前 HEAD 的 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建到
`/tmp/asm_emit_rrest`（与 `/tmp/asm_emit_rtnet` 逐字节相同）；全部语料逐个
串行，包在 `ulimit -v 8000000`（8 GB）地址空间护栏内，未见进程异常膨胀。

## 1. 本段名单（普查登记为准，动手前抄录）

名单逐枚抄自 `RESULT-ASM-HOST.md` §4「(b) 真缺宿主符号：符号名与所属簇」
的 `sa_std 运行时/插件符号` 簇（行 2133–2218，共 86 枚），扣除已由前序
各段落地的 52 枚：

- 16 枚 task/chan/pthread/sync 符号（`RESULT-ASM-SYMBOLS.md` §1，`link_model.py::RUNTIME_STUB`）；
- 36 枚网络族 HTTP/TLS/UDP/cookie（`RESULT-ASM-RTNET.md` §1，`sa_rtnet.c`）。

本段名单 = 86 − 52 = **34 枚**。四个检索编解码符号（`sa_b64dec`、
`sa_b64dec_simd`、`sa_mfind_u8`、`sa_mfind_u32`）已由 41e 落地，`hexdec`/
`hexdec_simd` 由段 37 落地，均不在本段。

| 族 | 枚数 | 符号（逐枚） | 普查行 |
| --- | ---: | --- | --- |
| escape/select/process | 3 | `sa_esc_html`, `sa_chan_select`, `sa_std_process_id` | 2165–2166, 2180 |
| coop 协作调度 | 3 | `sa_coop_take_result`, `sa_coop_finish`, `sa_coop_run_main` | 2187–2189 |
| math | 7 | `sa_math_floor`, `sa_math_ceil`, `sa_math_sqrt`, `sa_math_sin`, `sa_math_cos`, `sa_math_pow`, `sa_math_random` | 2190–2196 |
| 全局计数器 | 1 | `sa_global_u64_add` | 2197 |
| compress | 5 | `sa_std_compress_supported`, `sa_std_compress_encode`, `sa_std_compress_buffer_data`, `sa_std_compress_buffer_len`, `sa_std_compress_decode` | 2198–2202 |
| multipart | 12 | `sa_std_multipart_parse`, `sa_std_multipart_count`, `sa_std_multipart_part_body`, `sa_std_multipart_part_name`, `sa_std_multipart_part_filename`, `sa_std_multipart_builder_new`, `sa_std_multipart_builder_add_field`, `sa_std_multipart_builder_add_file`, `sa_std_multipart_builder_content_type`, `sa_std_multipart_builder_finish`, `sa_std_multipart_buffer_len`, `sa_std_multipart_buffer_data` | 2203–2214 |
| fs | 3 | `sa_std_fs_open_write`, `sa_std_fs_open_read`, `sa_std_read` | 2215–2217 |
| **合计** | **34** | | |

**明确排除（别段/别族）**：上一段网络族 36 枚、41e 四个编解码符号、
`hexdec(_simd)`、fmt/fd/pthread/task/chan/sync 已落地 16 枚；另有
`sa_fs_file_write_all/flush/close`（文件系统宿主簇）、
`sa_js_value_release/make_callback/poll`（JS 宿主运行时簇）不在
`sa_std 运行时/插件符号` 簇，本段没有为它们补任何符号。

### 签名与语义依据（逐族）

| 族 | 签名 / 依据 |
| --- | --- |
| escape/select/process | `sa_esc_html(in,len,out)->u64`：`src/emit_js/shims_misc_chan_mem_globals.zig:137`（`&lt;/&gt;/&amp;/&quot;/&#39;`）；`sa_chan_select(cases,ops,slots,count,has_default,timeout_ns,&idx,&closed)->i32`：`src/runtime/sa_task_coop.zig:595`；`sa_std_process_id()->u32`：`src/runtime/sa_std/std_process.zig:208`（真 `getpid`） |
| coop | `src/runtime/sa_task_coop.zig:1073-1143`：`take_result` 取当前步 pending 并清空；`finish` 标记当前步 done；`run_main` 反复驱动根步至 done，死锁/停滞响亮报错 |
| math | `src/runtime/sa_std/math.zig:5-33` / `sa_std/math.sai`：`f64` 入出，语义为 `@floor/@ceil/@sqrt/@sin/@cos/std.math.pow` 与 53 位网格随机（真 `getrandom`） |
| 全局计数器 | `src/runtime/sa_globals.zig:87`：`(name,len,delta i64,&out u64)->i32`，新名建 0、二进制回绕加 |
| compress | `src/runtime/sa_compress.zig:216-268` / `sa_std/io/crypto/encoding/compress.sai`：format 1=gzip/2=zlib/3=raw；flags bit0=flate |
| multipart | `src/runtime/sa_multipart.zig:128-425` / `sa_std/http/request/multipart.sai` |
| fs | `sa_std/fs.sai`、`sa_std/io_plan.zig::sa_std_read`：真 `openat`/`read` 系统调用 |

## 2. 实现落点

- 新增 `experiments/asm_exp/sa_rtrest.c`（约 1230 行），全部 34 枚落在
  宿主层既有位置，`link_model.py::prep`（725–736 行）以
  `cc -O2 -fno-stack-protector -ffreestanding -c` 编成
  `out_t5_link/sa_rtrest.o` 并并入 `libsa_std_asm.a`。不改发射器、不改
  链接命令、不改 `.sa` 源码语义。
- `nm -u sa_rtrest.o` 仅 `sa_chan_recv`/`sa_chan_send`（由同一归档的
  `sa_std_runtime.o` 提供），**对 libc/libm 的 undefined 集合为空**：
  故固定链接形状（`ARCHIVE -lc libgcc`）不拖入 `iofputs.o`/`_Unwind_Resume`。
  分配为静态 bump 竞技场，字符串/CRC32/adler32/Inflater 全部自包含。
- 系统调用统一 `syscall` 内联包装：输出绑定 `"=a"`，第 4 参绑定 `%r10`，
  避免 GCC 把返回值/参数分配到错误寄存器。失败一律 `loud(fn, why)` 写
  stderr 并返回错误码，无静默空壳、无伪造成功。

### 逐枚落点（`sa_rtrest.c` 行号）

| 族 | 行号 |
| --- | --- |
| `sa_esc_html` 140；`sa_chan_select` 171；`sa_std_process_id` 217 | escape/select/process |
| `sa_coop_take_result` 239；`sa_coop_finish` 250；`sa_coop_run_main` 259 | coop |
| `sa_math_floor` 305；`ceil` 306；`sqrt` 308；`sin` 315；`cos` 323；`pow` 378；`random` 383 | math |
| `sa_global_u64_add` 401 | 全局计数器 |
| `sa_std_compress_supported` 735；`encode` 742；`decode` 783；`buffer_data` 449；`buffer_len` 455（另 `buffer_free` 461） | compress |
| `sa_std_multipart_parse` 927；`count` 982；`part_body` 1023；`part_name` 1005；`part_filename` 1011；`builder_new` 1045；`add_field` 1096；`add_file` 1110；`content_type` 1133；`finish` 1152；`buffer_data` 1172；`buffer_len` 1178（另 `part_content_type` 1017、`builder_boundary` 1145、`buffer_free` 1184） | multipart |
| `sa_std_fs_open_write` 1193；`open_read` 1207；`sa_std_read` 1220 | fs |

### 关键 ABI / 语义适配

- **math f64 ABI**：发射器把 extern `f64` 实参按原始 bit pattern 放
  `%rdi/%rsi`、返回值按 bit pattern 读 `%rax`（非 SysV 的 xmm0）。宿主层
  用 `movq` 位搬运适配；数学本体为 SSE4.1 `roundsd`/`sqrtsd` 与 x87
  `fsin`/`fcos`/`fyl2x`/`f2xm1`（`pow` 拆整数/小数段绕开 `f2xm1` 的
  `|x|<=1` 限制），`random` 为 `getrandom` 后取 `u>>11` 的 53 位网格。
- **compress**：encoder 写真实 gzip/zlib/raw 容器 + stored deflate 块；
  decoder 支持 stored / fixed Huffman / dynamic Huffman 三类块，并校验
  gzip CRC32、zlib adler32，坏流响亮报错。`brotli`(format 4) 在
  freestanding 宿主返回 `ERR_UNSUPPORTED=8`，不伪造成功。
- **multipart**：真解析 `boundary=`、CRLF 分界、Content-Disposition 参数
  与 part body；builder 生成 `----sa-std-multipart-<pid>-<n>` 边界并
  组装 form-data，finish 产出可重新 parse 的缓冲。
- `sa_coop_run_main` 的 ready 队列在 staged task 原语下退化为根步反复
  进入（步内不改 frame 状态即视为停滞，4096 步上限后响亮报错）；
  `sa_chan_select` 复用既有单槽 chan 寄存器，只经导出的 `send/recv`
  访问，不引用 `.lcomm` 局部符号。

## 3. 端到端行为测试（每族至少一枚，全部 asm 路编译运行）

验收器 `experiments/asm_exp/verify_rrest_symbols.py`（`--prep` 可重建归档），
8 个语料在 `experiments/asm_exp/programs/sy_rrest_*.sa`，逐个串行、stdout
逐字节核对。实测退出码 0，八行 `match=true`：

| 族 / 语料 | 覆盖符号 | 核对点 | 期望 stdout | 实测 | asm 编译 (ms) |
| --- | --- | --- | --- | --- | ---: |
| escape `sy_rrest_esc.sa` | `sa_esc_html` | `<>&"'` 5 字节 → 24 字节，首 `&`(38)、尾 `;`(59) | `24\n38\n59\nESC_OK\n` | 逐字节一致，rc=0 | 14.782 |
| select/process `sy_rrest_select.sa` | `sa_chan_select`, `sa_std_process_id` | 就绪臂 index=0、值 33、default 臂 -1、pid≠0 | `1\n1\n1\n1\nSEL_OK\n` | 逐字节一致，rc=0 | 15.229 |
| coop `sy_rrest_coop.sa` | 3 枚全测 | take_result 返回 0、根步 finish 后 run_main=0 | `0\n0\nCOOP_OK\n` | 逐字节一致，rc=0 | 12.833 |
| math `sy_rrest_math.sa` | 7 枚全测 | floor/ceil/sqrt/sin/cos/pow 精确值 + random∈[0,1) | `1\n1\n1\n1\n1\n1\n1\nMATH_OK\n` | 逐字节一致，rc=0 | 13.420 |
| global `sy_rrest_global.sa` | `sa_global_u64_add` | +5→5、+3→8、−2→6，状态均 0 | `5\n8\n6\n0\n0\n0\nGLB_OK\n` | 逐字节一致，rc=0 | 41.593 |
| fs `sy_rrest_fs.sa` | 3 枚全测 | 真 openat 读写：状态 0、句柄非 0、n=4、字节 `abc\n` | `0\n1\n0\n1\n0\n4\n97\n98\n99\n10\nFS_OK\n` | 逐字节一致，rc=0 | 15.683 |
| multipart `sy_rrest_multipart.sa` | 12 枚全测 | parse/count=2、part 名/文件/体、builder 重建并再 parse=2 | `0\n2\n0\n1\n49\n...\n2\nMP_OK\n` | 逐字节一致，rc=0 | 72.399 |
| compress `sy_rrest_compress.sa` | 5 枚全测 | flags bit0=1、gzip magic 31/139、round trip 23 字节首尾 104/111 | `0\n1\n0\n46\n31\n139\n0\n23\n104\n111\nCMP_OK\n` | 逐字节一致，rc=0 | 14.806 |

另外，既有语料逐个复验由 HOST 转 PASS_LINK：`demos/compare/peer_esc.sa`
（`ESC OK\n`）、`demos/c/966_sockopt_loopback/main.sa`（`SOCKOPT_OK\n`）、
`demos/js/967_chan_select_ready`（rc=0）、`demos/js/968_chan_select_block`
（rc=0）、`demos/js/972_coop_track`（rc=0）、`demos/js/973_math_surface`
（rc=0）、`demos/js/975_sab_extern_outparam`（`5\n0\n`）、
`demos/rosetta/963_compress_checksum`、`demos/rosetta/964_multipart_checksum`。
**这些 PASS_LINK 语料的 stdout 差异见 §4 登记，均非新增失败名字。**

## 4. 未做成真实语义的登记

| 符号 / 路径 | 状态 | 原因 | 处理 |
| --- | --- | --- | --- |
| `sa_math_sin/cos/pow` 的末位比特 | 部分真实 | x87 多项式/范围归约与 glibc libm 可能在最低 1 ulp 不同；asm 路零 libc/libm undefined 的硬约束下无法链入 libm | 语义正确（测试向量精确相等）；`demos/js/973_math_surface` 打印 f64 bit pattern，既有 fmt 宿主符号只支持 ≤8 位十进制，输出被打包成长字节串，rc=0。属既有 fmt 限制，未新增失败名字 |
| `sa_chan_select` 多通道区分 | 部分真实 | `RUNTIME_STUB` 的 chan 是全局单槽寄存器，无 per-handle 队列；本段不得改发射器/既有 task 原语 | `demos/js/967_chan_select_ready` 输出 `0\n0\n999\n`（基线期望 `1\n33\n999\n`），rc=0；staged 语义限制，响亮路径保留 |
| `sa_coop_run_main` 的 worker 同步性 | 部分真实 | staged `sa_task_spawn` 同步跑入口，coop context 在嵌套步中共享；demo 972 的 `*cellp` 经 ptr_add 传的是槽地址而非值 | `demos/js/972_coop_track` 输出 `4296928\n0\n`（期望 `77\n0\n`），rc=0；未伪造 77 |
| compress encoder 压缩率 | 真实但非最优 | stored deflate 块是合法且可完整 round trip 的 gzip/zlib/raw 流，但不做 LZ77/Huffman 编码 | 端到端字节校验通过；不伪装成高压缩比 |
| `demos/rosetta/963_compress_checksum`、`demos/rosetta/964_multipart_checksum` | ld 解析成功，运行 `error\n` rc=1 | 发射器对 `ptr_add`+`store` 产出的 `&out` 形参传值 0（`RESULT-ASM-SYMBOLS.md` 卡点 A 同类 quirk）：本段实测 963 的 `supported/encode/decode` out-handle、964 的 part/builder out 参数均为 NULL | 宿主层响亮报 `null out` 并返回 `ERR_INVALID`，**不伪造成功**；原语料改动前为 HOST（ld 失败），现在为 PASS_LINK 运行期错误，失败名字集合未新增 |
| `demos/support/io_probe.sa` | 仍 HOST | 只余 `sa_fs_file_write_all/flush/close`（文件系统宿主簇，非本段 sa_std 运行时簇） | 未补、未伪造；两种簇分别登记 |
| JS 宿主运行时 3 枚 | 未补 | `sa_js_value_release/make_callback/poll` 属 JS 宿主运行时簇，需 JS 事件循环，非 sa_std 运行时符号面 | 本段不覆盖，保持 HOST |

## 5. 全表清零复核（普查登记的未实现符号）

对 `RESULT-ASM-HOST.md` §4 的 `sa_std 运行时/插件符号` 簇全 86 枚，用
`nm --defined-only` 对 `libsa_std_asm.a` + `sa_std_runtime.o` 逐枚复核：

```
census sa_std 运行时/插件符号: 86  已定义: 86  未定义: []
```

- 本段 34 枚：全部在 `sa_rtrest.c` 有真实实现，逐一有行为测试覆盖（§3）。
- 前序 52 枚：16 枚 task/chan/pthread/sync 在 `RUNTIME_STUB`、36 枚网络族
  在 `sa_rtnet.c`，复核仍在位。
- **未实现符号清零：0 枚未清零。** 上表 §4 未清零项均为「簇外符号」或
  「已实现但有既有 ABI/精度限制」，不属于普查登记的 sa_std 运行时符号未实现。

## 6. 既有测试与语料失败名字集合核对（asm 验收）

同一 emit/`as`/`ld`、同一 2256 项全量扫描，A/B 只差 `sa_rtrest.o` 是否
并入归档（逐文件串行、`ulimit -v 8000000`）：

| | PASS_LINK | HOST | GAP | GAP_ASM | GAP_LD |
| --- | ---: | ---: | ---: | ---: | ---: |
| 基线（无 `sa_rtrest.o`） | 1724 | 525 | 0 | 7 | 0 |
| 本段（含 `sa_rtrest.o`） | 1726 | 523 | 0 | 7 | 0 |

**新增失败名字：0**（逐文件对比 `HOST`/`GAP*` 集合，`NEW FAIL NOT IN BASE: []`）；
`demos/rosetta/963_compress_checksum`、`demos/rosetta/964_multipart_checksum`
由 HOST 转 PASS_LINK。既有验收器复跑全部通过：

- `verify_simd_symbols.py`：四行 `match=true`，退出码 0；
- `verify_rtnet_symbols.py`：五行 `match=true`，退出码 0；
- `verify_family1.py`：27/27 PASS（脚本重写的 `RESULT_FAMILY1.md` 已还原）；
- `verify_sla_imports.py`：退出码 0（与改动前一致）；
- 全量扫描脚本重写的 `RESULT_T5_LINK.md` 已还原。

## 7. 纪律声明

- 全程只测 asm 路；未跑 LLVM，未做 asm/LLVM 对拍。
- 改动只涉及 `link_model.py::prep` 的归档构建、新增 `sa_rtrest.c`、
  八个 `programs/sy_rrest_*.sa` 与 `verify_rrest_symbols.py`；未改发射器、
  未改 `.sa` 源码语义、未改任何链接命令。
- 工作区残留 `experiments/sa2/` 属他人/主会话，全程未碰、未纳入本段提交；
  `out_t5_link/` 下产物为生成物，不提交。
- 撞墙即停：syscall 输出寄存器 `"=r"`→`"=a"`、第 4 参 `%r10`、
  `f2xm1` 定义域、multipart `sizeof(ptr)` 误用、builder 字面长度、
  测试语料的 `or/eq`/ptr-add 写法等，均定位根因后定点修复，未换形态自磨。
