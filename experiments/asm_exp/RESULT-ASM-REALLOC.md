# ASM 优先段 41c：真实 `sa_mem_realloc`（分支 `asm-host`，基点 `8d585ec1`）

纪律：只走 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM**。
实现只改 `experiments/asm_exp/link_model.py::RUNTIME_STUB`（→ `sa_std_runtime.o`），
与上一段补 HOST 符号同一位置，不新开模块、不改发射器、不改 `.sa` 语义。
发射器为 asm-host 分支 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建的
`/tmp/asm_emit_host`（mtime `2026-12-03 18:42:48`，对应本段基点 `8d585ec1`
的发射器状态）。注意：本段验证完成后，工作区出现**另一会话未提交的**
`src/emit_x86/mod.zig` 改动（mtime `23:14`，修 pointer 形参/槽位降级，
即卡点 A 方向）；该二进制早于这份改动，故本段所有读数与 §5 根因均为
**改动前**口径，且该改动未纳入本段提交。全部 `ms` 为单次墙钟计时，含 emit+as+ld。

## 1. 动手前的证据核对（`RESULT-ASM-SYMBOLS.md` 卡点 B）

卡点 B 原文：`RUNTIME_STUB::sa_mem_realloc` 为 `movq %rdi, %rax; ret`，
`962 run_rc=181 stdout=b''`、`963 stdout=b'0\n777\n'`（应为 `1600\n777\n`）。
本段先以 `--prep` 用当前发射器重建 `libsa_std_asm.a` 与运行时，再复测，得到：

| 语料 | 预期 stdout | 本段基线（旧空操作 realloc，新鲜归档） | 备注 |
| --- | --- | --- | --- |
| `demos/js/962_vec_mem_free/main.sa` | `19900\n` | `run_rc=-11 stdout=b''`，20~117 ms | 归档陈旧时复现到 `run_rc=181`；新鲜归档为 SIGSEGV |
| `demos/js/963_stringbuf_mem_free/main.sa` | `1600\n777\n` | `run_rc=0 stdout=b'0\n777\n'`，13~84 ms | 与卡点 B 签名一致 |
| `demos/js/964_growvec_mem_free/main.sa` | `1999000\n777\n` | `HOST`（ld 失败），216~702 ms | `_Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC` |

基线复测命令：
`ASM_EMIT_BIN=/tmp/asm_emit_host python3 verify_host_symbols.py --prep`，
再 `python3 verify_host_symbols.py --rel <语料> <期望>`（`experiments/asm_exp/` 下）。

## 2. 现有实现调查（决定做法的依据）

- **ABI**：`sa_std/core/memory/raw.sa:223` 声明
  `@export sa_mem_realloc(^old: ptr, size: u64) -> ptr`，原生绑定 libc `realloc`。
  新鲜发射产出的库对象 `out_t5_link/lib_sa_std__alloc__vec.s:769-771` 为
  `movq -32(%rbp), %rdi; movq -136(%rbp), %rsi; call sa_mem_realloc`，
  即 **rdi = 旧指针值、rsi = 新字节数、rax = 返回指针**（不是「指向指针的指针」）。
- **发射器 bump 堆**：`src/emit_x86/mod.zig:1494-1495`
  `.lcomm __sa_heap, 65536` / `.lcomm __sa_heap_off, 8`；
  `alloc N` 在 `:963-966` 发为取 `__sa_heap+__sa_heap_off`、再把
  `__sa_heap_off += N`。**没有逐块头部、没有大小记账、没有对齐**，`free` 为 no-op。
  `nm` 显示 `__sa_heap`/`__sa_heap_off` 为小写 `b`（本地符号），
  **跨对象不可见**：宿主层 `sa_std_runtime.o` 无法直接引用它们。
  实测同一可执行文件里出现两份 `__sa_heap`（程序对象与各库对象各一份），
  地址 `0x416078` 与 `0x4260b0`。
- **旧块大小记账先例**：`src/emit_js/runtime_header_memory.zig:100-140` 的
  `__sa_alloc/__sa_free/__sa_realloc` 用 **8 字节头**保存块长、`ptr = base + 8`，
  realloc 读 `p-8` 的旧长、拷贝 `min(old, new)` 后 free 旧块；对 foreign 指针
  不拷贝不释放。本段沿用这一记账形态。

## 3. 实现（`experiments/asm_exp/link_model.py:104-173`）

在 `RUNTIME_STUB` 内自建与发射器 bump 堆**同纪律**的竞技场
（`.lcomm __sa_realloc_arena, 65536` + `__sa_realloc_off`，`:114-115`），
不复用发射器本地符号：

1. `new_size == 0 → 1`，不返回 NULL（原生包装层对 NULL 会 `panic(1704)`）。
2. 把新长度与当前 arena 偏移各按 **8 字节对齐**，新总偏移 `off = off+8+aligned`；
   超过 64 KiB 返回 NULL（标准 realloc 失败语义）。
3. 写 8 字节头：`(magic 0x5a414c4c << 32) | 请求长度`，返回 `base+8`。
4. 旧指针非 0 时，先做 **arena 范围检查 + magic 校验**；只对归属本竞技场的块
   读 `old-8` 的旧长度，`rep movsb` 拷贝 `min(old_size, new_size)` 字节。
   发射器 `alloc` 出来的块 / 外来指针按 foreign 处理：不拷贝、不释放，
   避免越界读头。
5. `free` 仍是 no-op：旧块不回收也不复用，不会产生悬垂别名。
   `old == new` 时也走「新块 + 拷贝」路径（本段语料未触发同尺寸场景）。

## 4. 最小复现（扩容后数据完整）

手写汇编 harness（`/tmp/realloc_min.s`，不入库）只链
`sa_std_runtime.o -lc`，直接调用宿主 `sa_mem_realloc`，三个用例：

| 用例 | 操作 | 断言 | 结果 |
| --- | --- | --- | --- |
| 扩容 | `realloc(NULL,8)` → 填 `0x11..0x18` → `realloc(p,64)` | 指针改变；前 8 字节逐字节相等；偏移 63 可写 | 通过 |
| 收缩 | `realloc(p,64)` → `realloc(p,4)` | 前 4 字节逐字节相等 | 通过 |
| foreign | `realloc(&stack_buf,16)` | 不崩溃，返回新块 | 通过 |

`/tmp/realloc_min.exe` 退出码 **0**（asm 编译约 15 ms）。
这证明真实语义（分配新块 + 按旧长拷贝 + 释放旧块）已在宿主运行时层生效。

## 5. 962/963/964 对预期输出（实现后）

| 语料 | 预期 | 实测 | 状态 |
| --- | --- | --- | --- |
| 962 | `19900\n` | `run_rc=-11 stdout=b''`，20.006 ms | 仍失败 |
| 963 | `1600\n777\n` | `run_rc=0 stdout=b'0\n777\n'`，84.497 ms | 仍失败 |
| 964 | `1999000\n777\n` | `HOST`（ld 失败），216.187 ms | 仍失败 |

**逐项根因（都有本段实测证据，均不是 realloc 可修）：**

- **962**：gdb 断在 `sa_mem_realloc` 显示首次调用参数
  `old=0x4260b0`（vec 库对象的 `__sa_heap` 基址，非空）、
  `size=0x4260b00`（约 69 MB，垃圾值）。新实现按 OOM 返回 NULL，随后
  `sa_vec_push_L_GROW_W8` 写空指针 SIGSEGV。参数来源是 `lib_sa_std__alloc__vec.s:616-624`
  把 `load buf+Vec_len`/`load buf+Vec_cap` 降级成 `buf` 本身（与
  `RESULT-ASM-SYMBOLS.md` 卡点 A 同签名），属发射器缺陷；cap/len 是垃圾值时
  任何 realloc 实现都无法让 962 输出 `19900`。
- **963**：新鲜发射的 `out_t5_link/demos__js__963_stringbuf_mem_free__main.s`
  调用集为 `sa_fmt_* / sa_mem_copy / sa_mem_free / print_u64`，**没有 realloc 调用**。
  输出 `0` 来自 `main_L_FIN` 的 `movq 0(%rbp), %rdi`（读 caller rbp，在 `_start`
  直接 call `main` 时为 0），与 realloc 无关。
- **964**：`sa_std/alloc/growvec.sa` 只有 `sa_mem_free`（`:69,329`），
  新鲜发射的调用集也没有 realloc。失败在 ld：`_Unwind_Resume` /
  `__gcc_personality_v0` / `_init` / `_fini` / `_DYNAMIC`，来自链接行 `-lc`
  拉入的 `libc.a` 与缺失的 crt 对象，属链接层依赖，非宿主符号缺口。
  试加 `crti.o/crtn.o/libgcc_eh.a` 仍卡 `_DYNAMIC`；加 `crt1.o` 又与发射器
  `_start` 多重定义。该问题超出「只改 `RUNTIME_STUB`」授权，未改链接模型。

注：卡点 B 的语料签名的确来自空操作 realloc 时代，但按当前发射器 + 新鲜归档
复测，三条失败分别落在上述三个独立根因；本段按授权范围实现了真实 realloc，
不越权改发射器或链接模型，因此这三条未被修复，如实登记。

## 6. asm 语料失败名集不新增（全量对照）

对 `collect(None)` 的 **2256** 个语料（sa_std 285 / rosetta 1276 / tests 695），
同一 emit+as 产物分别用「旧空操作 realloc 的 `sa_std_runtime_baseline.o`」与
「本段真实 realloc 的 `sa_std_runtime.o`」各链一次、各跑一次，比较
`(verdict, run_rc, stdout[:80])`（脚本 `/tmp/compare_realloc.py`，
原始 `/tmp/compare_realloc.json`，均不入库）：

| 倒退指标 | 数量 |
| --- | ---: |
| 基线 `rc=0` → 本段 `rc!=0` | **0** |
| 两边都 `rc=0` 但 stdout 变化 | **0** |
| `rc` 有任何变化 | **0** |
| 基线 ld 成功 → 本段 ld 失败 | **0** |

`demos/rosetta/171_anyhow_dynamic_error/main.sa` 有一次 `stdout` 抖动
（两边都 `rc=-11`：`b'0\n'` vs `b'error\n'`），两边同属失败名集，不计新增。
结论：**既有 asm 语料失败名集未新增**。

## 7. 纪律与交付

- 实现只改 `experiments/asm_exp/link_model.py::RUNTIME_STUB`；
  新增本报告 `experiments/asm_exp/RESULT-ASM-REALLOC.md`。
- 未改发射器、未改 `.sa` 语义、未改链接模型、未新开宿主符号模块。
- 残留 `experiments/sa2/`（未跟踪）、`experiments/asm_exp/RESULT_ALL_DEMOS.md`
  属他人/主会话，全程未碰、未纳入本段提交；`out_t5_link/` 为 gitignore 产物。
- 全程只测 asm 路，未跑 LLVM，未做 asm/LLVM 对拍。
- 本地提交信息：`asm: implement real sa_mem_realloc in the asm runtime`（未 push）。
