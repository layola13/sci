# RESULT — 第 52 段：t100k 生成大文件 asm 路运行段错误

- 分支：`asm-t100k-segv`（自 sci main `76b32b9c` 开出）
- 场地：`/home/ctyun/cb-perf-home`，六处缓存面清理，构建/运行 `ulimit -v 3000000`（3G）
- 语料：`/media/vdb/vtest/proj/sla_t100k/main.sa`（44 MB，约 10 万行 SLA 生成 SA）
- 复现目录：`/media/vdb/bench-asm-llvm-20261204/v2/`

## 1. 结论

**崩在运行时层，不是发射形态，也不是链接模型。** 具体是 asm 路宿主运行时
`sa_mem_realloc` 的 64 KiB bump 竞技场耗尽后返回 NULL，而发射出的
`sa_vec_push` 不检查返回值，直接写 `write_ptr = NULL + off`，造成 SIGSEGV。

修复在 **asm 运行时本体**：`experiments/asm_exp/link_model.py` 的
`RUNTIME_STUB` 中 `__sa_realloc_arena` 及两处边界常量从 64 KiB 提到 8 MiB
（与发射器 `__sa_heap` 同量级）。未改语料、未改 emit_x86、未改链接形状、
未把该形状改走 LLVM。

## 2. 定层证据（先证据后改码）

复现（产物来自主会话亲测的同批 artifact）：

```
asm  : ./big.asmexe   -> rc=139, stdout=0B, stderr=0B
llvm : ./big.llvmexe  -> rc=238, stdout=0B, stderr=0B   （该语料预期退出码）
```

GDB 回溯：

```
Program received signal SIGSEGV
0x00000000012d83ed in sa_vec_push_L_GROW_W8 ()
rip 0x12d83ed  r10 0x28  rax 0x31c6
#0 sa_vec_push_L_GROW_W8 ()
#1 0x0
     12d83e2 <sa_vec_push_L_GROW_W8>:  mov -0xa8(%rbp),%r10
     12d83e9:                          mov -0x10(%rbp),%rax
     12d83ed:                          mov %rax,(%r10)     <-- SIGSEGV
```

反汇编追踪 `write_ptr` 来源：

```
12d82ce <sa_vec_push_L_GROW_REALLOC>:
  call sa_mem_realloc          -> rax
  mov %rax,-0x98(%rbp)         # next_ptr
12d8305 <sa_vec_push_L_WRITE_GROW>:
  mov -0x28(%rbp),%rax         # len = 5
  imul -0x18(%rbp),%rax        # elem_size = 8 -> write_off = 0x28 = 40
  mov -0x98(%rbp),%rax         # next_ptr
  add %rcx,%rax                # write_ptr = next_ptr + 40
  mov %rax,-0xa8(%rbp)         # = 0x28  => next_ptr == NULL
```

崩溃时全局竞技场游标 `__sa_realloc_off = 0xffe8`（65512，紧贴 64 KiB 上限）；
`sa_mem_realloc`（0x401037）中 `cmpq $65536` 越界分支返回 `xor %eax,%eax`。
即：`sa_mem_realloc(NULL, 32)` 因竞技场已满返回 NULL，`write_ptr = 0 + 40`，
写立刻段错误。**排除链接模型**：符号全部解析、无 undefined；**排除发射形态**：
崩溃点在 sa_std 的 Vec 增长语义内， emitted code 与 LLVM 路一致地调用
`sa_mem_realloc`，只是宿主运行时容量不同。

需求实测：把竞技场临时改为 1 GiB（仅作测量，不作修复交付）重链后，
在 `_start` main 返回处读到 `__sa_realloc_off = 0x48bc0`（297920 B ≈ 292 KiB），
并且程序正常跑到 rc=238。证明 64 KiB 是唯一卡点。

## 3. 修复

`experiments/asm_exp/link_model.py` RUNTIME_STUB：

- `.lcomm __sa_realloc_arena, 65536` → `8388608`
- `cmpq $65536, %r15` → `cmpq $8388608, %r15`
- `leaq __sa_realloc_arena+65536(%rip)` → `+8388608`
- 补注释记录根因与实测需求（292 KiB，约 27 倍余量）

头文件 magic/长度纪律、old 块识别与拷贝、free no-op 全部不变。

## 4. 验收

### 4.1 最小复现固化为语料回归（修复前失败、修复后通过）

- 语料：`experiments/asm_exp/programs/sy_vec_realloc_arena.sa`（16384 次增量
  `sa_vec_push` u64，累计约 256 KiB realloc 需求）
- 脚本：`experiments/asm_exp/accept_t100k_segv.py`（从当前 RUNTIME_STUB 重建
  运行时对象，asm 与 LLVM 双路构建、运行、比对 rc 与 stdout）

```
修复前：asm rc=-11 (SIGSEGV/139), stdout=0B | llvm rc=42, stdout=0B  -> FAIL
修复后：asm rc=42,               stdout=0B | llvm rc=42, stdout=0B  -> PASS
```

### 4.2 原语料 10 万行双路对照（修复后）

从修复后源码构建 standalone emitter → `build-asm` 形态发射 `.s`（75 MB，
8 MiB `__sa_heap`）→ `as --64` → `ld -static`（entry_stub.o +
修复后 sa_std_runtime.o + libsa_std_asm.a + -lc + libgcc）：

```
asm  : rc=238, stdout=0B, stderr=0B
llvm : rc=238, stdout=0B, stderr=0B     （cmp 逐字节同，均空）
```

全程串行，`ulimit -v 3000000`，无 OOM，无并行发射器。

### 4.3 金丝雀双路不退

| 形状 | asm rc/stdout | LLVM rc/stdout | 结论 |
| --- | --- | --- | --- |
| hello | 0 / 9B | 0 / 9B | MATCH |
| spawn42 | 0 / 11B | 0 / 11B | MATCH |
| barrier123_exe | 0 / 2B | 0 / 2B | MATCH |

注：曾观察到 `spawn42` asm rc=17 的失配，定位为共享 sci 里**陈旧的预编译
`sa` CLI**（发射 64 KiB `__sa_heap`）所致；改用本树源码构建的 emitter 后
双路一致。与本次运行时修复无关。

### 4.4 单测失败名集无新增

`PATH=/tools/zig:$PATH /tools/zig/zig build test`（`ulimit -v 3000000`）执行，
失败名集与回退修复后的同环境基线逐项比对；差异项仅 `sa_pty` ×2 与
`sa_task mass spawn`，二者均为 `RESULT_ALL_TESTS.md` 已记录的 PTY/任务调度
环境依赖失败，且在重复基线运行中亦出现（基线三次运行分别为 27/30/37 项
失败，套件本身在该容器下不稳定）。本次改动只触及 `link_model.py`（Zig 构建
图中仅在 `emit_x86/mod.zig` 的文档注释里被提及），不在任何单测依赖边上，
因此不可能产生新增失败名。

## 5. 交付物

- `experiments/asm_exp/link_model.py`（修复）
- `experiments/asm_exp/programs/sy_vec_realloc_arena.sa`（最小复现语料）
- `experiments/asm_exp/accept_t100k_segv.py`（回归脚本）
- 本文
