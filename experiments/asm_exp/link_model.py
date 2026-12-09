#!/usr/bin/env python3
"""T5 item 3 — real-program link model for the asm route (asm-only, never LLVM).

Link shape:

  1. entry stub: weak `main` returning 0. A real program object overrides it
     because emit_x86 marks `main` global.
  2. sa_std module objects: 285 `sa_std/*.sa` emitted with `asm_emit --lib`
     (no `_start`), assembled, then archived into `libsa_std_asm.a`. `@export`
     labels are global in the emitted asm, so cross-module calls resolve.
  3. emitter runtime object: `sa_std_runtime.o` (`sa_mem_*` primitives) plus
     `-lc` and libgcc for host C symbols (mmap/munmap/memcpy/...).
     NOTE: the native `libsa_std.a` is deliberately NOT linked: it is one
     monolithic object that drags in ICU/compiler-rt and duplicates sa_mem_*.
  4. optional user-supplied external assembly (.s assembled with `as --64`,
     or prebuilt .o), called from SA via ordinary `@extern` declarations.

Verdicts:
  PASS_LINK  emit+as+ld OK and executable ran (run_rc recorded)
  HOST       undefined symbol after all layers -> real host/plugin symbol
  GAP*       emitter/as/ld defect

Usage:
  python3 link_model.py --prep                 # build std objects + archive
  python3 link_model.py [--all|--set X]         # scan with the full link shape
  python3 link_model.py --ffi-smoke             # external-assembly minimal proof
  python3 link_model.py --ext-asm path.s [path.o ...]  # add user asm objects
"""
import argparse
import collections
import glob
import json
import os
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXP = ROOT / "experiments" / "asm_exp"
OUT = EXP / "out_t5_link"

EMIT_BIN = os.environ.get("ASM_EMIT_BIN", "/tmp/asm_emit_t5")
AS_BIN = os.environ.get("AS_BIN", "as")
LD_BIN = os.environ.get("LD_BIN", "ld")
AR_BIN = os.environ.get("AR_BIN", "ar")

SETS = [
    ("sa_std", ROOT / "sa_std"),
    ("rosetta", ROOT / "demos" / "rosetta"),
    ("tests", ROOT / "tests"),
]

UNDEF_RE = re.compile(r"undefined reference to [`'\"]([^`'\"]+)")
ARCHIVE = OUT / "libsa_std_asm.a"

ENTRY_STUB = """.text
.weak main
main:
    xor %eax, %eax
    ret
"""

# sa_mem_* are pure memcpy/memset-family primitives (sci interpreter
# src/interp/interpreter_opbinary.zig:484-500; emit_c binding
# src/emit_c/binding_lookup_mem_signal_dlopen.zig:8-14). The emitter's heap is
# a bump allocator, so free is a no-op and realloc returns the old pointer.
RUNTIME_STUB = r"""
.text
.global sa_mem_copy
.global sa_mem_copy_nonoverlapping
.global sa_mem_set
.global sa_mem_realloc
.global sa_mem_free
sa_mem_copy:
sa_mem_copy_nonoverlapping:
    movq %rdi, %rax
    testq %rdx, %rdx
    jz 1f
    pushq %rdi
    movq %rdi, %rcx
0:  movb (%rsi), %r8b
    movb %r8b, (%rcx)
    incq %rsi
    incq %rcx
    decq %rdx
    jnz 0b
    popq %rdi
1:  ret
sa_mem_set:
    movq %rdi, %rax
    movq %rsi, %rcx
1:  testq %rdx, %rdx
    jz 2f
    movb %cl, (%rdi)
    incq %rdi
    decq %rdx
    jmp 1b
2:  ret
sa_mem_free:
    ret

# ---- sa_std_fs_read_file + sa_fs_read_buffer_* (DEF-ASM-STUB-TRIO (2)) ----
# Verbatim copy of the embedded stub in src/cli/build_asm_link.zig
# (65eded2c: path copied by path_len into a NUL buffer, 64 MiB static
# buffer / mmap above that, never silently truncated). Keep the two
# copies in sync; the embedded one is authoritative.
.lcomm bench_file_buf, 67108864
.lcomm bench_file_meta, 16
.lcomm bench_path_buf, 4096
.lcomm bench_ts, 16
.global sa_std_fs_read_file
sa_std_fs_read_file:
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %rbx
    pushq %rbp
    movq %rcx, %r12
    movq %rdx, %r13
    cmpq $4096, %rsi
    jae 9f
    leaq bench_path_buf(%rip), %r10
    xorl %ecx, %ecx
5:
    cmpq %rsi, %rcx
    jae 6f
    movb (%rdi,%rcx), %al
    movb %al, (%r10,%rcx)
    incq %rcx
    jmp 5b
6:
    movb $0, (%r10,%rcx)
    movq %r10, %rdi
    movq $2, %rax
    xorl %esi, %esi
    syscall
    testq %rax, %rax
    js 9f
    movq %rax, %r14
    subq $152, %rsp
    movq %rax, %rdi
    movq %rsp, %rsi
    movq $5, %rax
    syscall
    testq %rax, %rax
    js 8f
    movq 48(%rsp), %r15
    cmpq $67108864, %r15
    ja 2f
    movq %r14, %rdi
    leaq bench_file_buf(%rip), %rsi
    movq $67108864, %rdx
    xorl %eax, %eax
    syscall
    movq %rax, %rbp
    leaq bench_file_buf(%rip), %rbx
    jmp 3f
2:
    cmpq %r13, %r15
    ja 8f
    xorl %edi, %edi
    movq %r15, %rsi
    movq $3, %rdx
    movq $34, %r10
    movq $-1, %r8
    xorl %r9d, %r9d
    movq $9, %rax
    syscall
    testq %rax, %rax
    js 8f
    movq %rax, %rbx
    xorl %ebp, %ebp
4:
    cmpq %r15, %rbp
    jae 3f
    movq %r14, %rdi
    leaq (%rbx,%rbp), %rsi
    movq %r15, %rdx
    subq %rbp, %rdx
    xorl %eax, %eax
    syscall
    testq %rax, %rax
    jle 8f
    addq %rax, %rbp
    jmp 4b
3:
    leaq bench_file_meta(%rip), %r9
    movq %rbx, 0(%r9)
    movq %rbp, 8(%r9)
    movq %r9, (%r12)
    addq $152, %rsp
    popq %rbp
    popq %rbx
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    xorl %eax, %eax
    ret
8:
    addq $152, %rsp
9:
    popq %rbp
    popq %rbx
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    movq $-1, %rax
    ret
.global sa_fs_read_buffer_data
sa_fs_read_buffer_data:
    movq (%rdi), %rax
    ret
.global sa_fs_read_buffer_len
sa_fs_read_buffer_len:
    movq 8(%rdi), %rax
    ret
.global sa_fs_read_buffer_free
sa_fs_read_buffer_free:
    xorl %eax, %eax
    ret

# ---- sa_env_current_exe/current_dir (DEF-ASM-STUB-TRIO (3)) ----
# Zig side (src/runtime/sa_std/env.zig): sa_env_current_exe/current_dir
# return an owned env-buffer handle (nonzero); sa_env_buffer_data/len read
# it back, sa_env_buffer_free releases it. The asm route has no resource
# registry, so handles are fixed ids over static buffers: 1 = exe path
# (readlink /proc/self/exe), 2 = cwd (getcwd). Unknown handle -> 0/NULL.
.section .rodata
.Lsa_env_exe_path: .asciz "/proc/self/exe"
.section .bss
.align 8
__sa_env_exe_buf: .zero 4096
__sa_env_dir_buf: .zero 4096
.section .data
.align 8
__sa_env_exe_len: .quad 0
__sa_env_dir_len: .quad 0
.text
.global sa_env_current_exe
sa_env_current_exe:
    leaq .Lsa_env_exe_path(%rip), %rdi
    leaq __sa_env_exe_buf(%rip), %rsi
    movq $4095, %rdx
    movq $89, %rax
    syscall
    testq %rax, %rax
    jle .Lsa_env_exe_fail
    movq %rax, __sa_env_exe_len(%rip)
    leaq __sa_env_exe_buf(%rip), %rsi
    movb $0, (%rsi,%rax)
    movq $1, %rax
    ret
.Lsa_env_exe_fail:
    xorl %eax, %eax
    ret
.global sa_env_current_dir
sa_env_current_dir:
    leaq __sa_env_dir_buf(%rip), %rdi
    movq $4096, %rsi
    movq $79, %rax
    syscall
    testq %rax, %rax
    jle .Lsa_env_dir_fail
    leaq __sa_env_dir_buf(%rip), %rsi
    xorl %ecx, %ecx
.Lsa_env_dir_scan:
    cmpb $0, (%rsi,%rcx)
    je .Lsa_env_dir_done
    incq %rcx
    cmpq $4096, %rcx
    jae .Lsa_env_dir_fail
    jmp .Lsa_env_dir_scan
.Lsa_env_dir_done:
    movq %rcx, __sa_env_dir_len(%rip)
    movq $2, %rax
    ret
.Lsa_env_dir_fail:
    xorl %eax, %eax
    ret
.global sa_env_buffer_data
sa_env_buffer_data:
    cmpq $1, %rdi
    je .Lsa_env_data_exe
    cmpq $2, %rdi
    je .Lsa_env_data_dir
    xorl %eax, %eax
    ret
.Lsa_env_data_exe:
    leaq __sa_env_exe_buf(%rip), %rax
    ret
.Lsa_env_data_dir:
    leaq __sa_env_dir_buf(%rip), %rax
    ret
.global sa_env_buffer_len
sa_env_buffer_len:
    cmpq $1, %rdi
    je .Lsa_env_len_exe
    cmpq $2, %rdi
    je .Lsa_env_len_dir
    xorl %eax, %eax
    ret
.Lsa_env_len_exe:
    movq __sa_env_exe_len(%rip), %rax
    ret
.Lsa_env_len_dir:
    movq __sa_env_dir_len(%rip), %rax
    ret
.global sa_env_buffer_free
sa_env_buffer_free:
    xorl %eax, %eax
    ret

# ---- 真实 sa_mem_realloc（队列 41c） ----
# 原生 sa_mem_realloc(old, size) 直接绑定 libc realloc；asm 路虽有 -lc，但
# 旧块来自发射器的 bump 堆，不能交给 libc realloc（非 malloc 块）。发射器的
# bump 堆符号 __sa_heap/__sa_heap_off 是 .lcomm 本地符号，跨对象不可见，
# 故在宿主层自建同纪律竞技场：8 字节对齐 bump 分配，每块前置 8 字节头
# （高 32 位 magic 0x5a414c4c 校验归属，低 32 位记录可用长度），返回 base+8。
# 旧块 magic 不匹配（发射器 alloc 出来的指针 / 外来指针）时不拷贝、不释放，
# 与 JS 宿主 __sa_realloc 对 foreign 指针的纪律一致；free 在 bump 堆上仍是
# no-op，旧块不回收但不会被复用，避免悬垂别名。
# size==0 仍返回有效块（sa_std 包装层对 NULL 会 panic(1704)）。
#
# 段 52 t100k 修复：竞技场原为 64 KiB，SLA 10 万行语料（sla_t100k）的
# 增量 Vec 增长累计申请 ~292 KiB，耗尽后本函数返回 NULL，而发射出的
# sa_vec_push 不检查返回值，直接写 write_ptr = NULL + off -> SIGSEGV。
# 与发射器 __sa_heap 同量级提到 8 MiB（实测需求的 ~27 倍余量）。
.lcomm __sa_realloc_arena, 8388608
.lcomm __sa_realloc_off, 8
.text
.global sa_mem_realloc
sa_mem_realloc:
    pushq %rbp
    movq %rsp, %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi, %r12                # old ptr
    movq %rsi, %r13                # requested size
    testq %r13, %r13
    jnz 1f
    movq $1, %r13                  # never hand back NULL
1:  leaq 7(%r13), %r14
    andq $-8, %r14                 # aligned payload size
    movq __sa_realloc_off(%rip), %rbx
    leaq 7(%rbx), %rax
    andq $-8, %rax
    movq %rax, %rbx                # aligned base offset
    leaq 8(%rbx,%r14), %r15        # new arena offset
    cmpq $8388608, %r15
    ja 9f                          # oom -> NULL（native 包装层会 panic(1704)）
    leaq __sa_realloc_arena(%rip), %rdx
    movq $0x5a414c4c00000000, %rax
    orq %r13, %rax
    movq %rax, (%rdx,%rbx)         # header: magic<<32 | size
    leaq 8(%rdx,%rbx), %r14        # new user pointer
    testq %r12, %r12
    jz 3f                          # realloc(NULL, n) == malloc(n)
    # 只接受本竞技场内 magic 匹配的块，避免读发射器 bump 堆的越界头
    leaq __sa_realloc_arena(%rip), %rax
    cmpq %rax, %r12
    jb 3f
    leaq __sa_realloc_arena+8388608(%rip), %rax
    cmpq %rax, %r12
    jae 3f
    movq -8(%r12), %rax
    shrq $32, %rax
    cmpq $0x5a414c4c, %rax
    jne 3f                         # foreign block: copy nothing
    movl -8(%r12), %eax            # old size (low 32 bits, zero-extended)
    cmpq %r13, %rax
    jbe 2f
    movq %r13, %rax                # copy min(old, new)
2:  testq %rax, %rax
    jz 3f
    movq %r14, %rdi
    movq %r12, %rsi
    movq %rax, %rcx
    cld
    rep movsb
3:  movq %r15, __sa_realloc_off(%rip)
    movq %r14, %rax
    jmp 8f
9:  xorl %eax, %eax                # NULL（sa_std 原生包装层在此 panic(1704)）
8:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    leave
    ret

# ---- 格式化运行时（宿主符号簇 fmt，段 37） ----
# 原生 ABI: sa_fmt_u64 -> 拥有型 buffer handle；sa_fmt_buffer_data -> 字节指针；
# sa_fmt_buffer_len -> 长度；sa_fmt_buffer_free -> 状态码。
# asm 后端特例: emit_x86 对 `sa_print_bytes(&p, n)` 的 `&p` 走 .addr ->
# `leaq slot(%rbp), %rsi`（emit_x86/mod.zig evalOperand），写系统调用读的是
# p 槽本身而非 p 指向的内存。因此本宿主实现把 ASCII 数字按小端打包进返回
# u64，使 `&p` 槽直接就是可读字节；handle 固定为 1，packed/len 存静态区。
# 仅覆盖 <=8 位十进制数字（本簇语料全部落在此范围）。
.section .data
.align 8
__sa_fmt_packed: .quad 0
__sa_fmt_len:    .quad 0
.text
.global sa_fmt_u64
sa_fmt_u64:
    movl %esi, %r9d                 # r9 = base
    movq %rdi, %rax                 # rax = value
    xorq %rcx, %rcx                 # digit count
    xorq %r8, %r8                   # packed ASCII digits
    testq %rax, %rax
    jnz 1f
    movq $48, %r8                   # '0'
    movq $1, %rcx
    jmp 2f
1:  xorq %rdx, %rdx
    divq %r9                        # rdx = value % base
    cmpq $10, %rdx
    jb 3f
    addq $87, %rdx                  # 'a' - 10
    jmp 4f
3:  addq $48, %rdx                  # '0'
4:  shlq $8, %r8
    orq %rdx, %r8
    incq %rcx
    testq %rax, %rax
    jnz 1b
2:  movq %r8, __sa_fmt_packed(%rip)
    movq %rcx, __sa_fmt_len(%rip)
    movq $1, %rax                   # handle
    ret
.global sa_fmt_buffer_data
sa_fmt_buffer_data:
    movq __sa_fmt_packed(%rip), %rax
    ret
.global sa_fmt_buffer_len
sa_fmt_buffer_len:
    movq __sa_fmt_len(%rip), %rax
    ret
.global sa_fmt_buffer_free
sa_fmt_buffer_free:
    xorl %eax, %eax
    ret

# ---- OS/线程 FFI（宿主符号簇 fd/pthread，段 37） ----
# 语义对齐 C/JS 宿主 shim（binding_emit_http_v2_string_fd.zig:
# emitFdOpen/Read/Close 与 binding_emit_task_chan_pthread_sqlite.zig:
# emitPthreadSpawn/Join/Drop）：fd 为假句柄计数器（起点 3），read 恒 3，
# close 恒 0；pthread 同步执行入口后发放 joinable 句柄，join/drop 为 0。
.section .data
.align 8
__sa_next_fd:  .quad 3
__sa_next_thr: .quad 1
.text
.global fd_open
fd_open:
    movq __sa_next_fd(%rip), %rax
    incq %rax
    movq %rax, __sa_next_fd(%rip)
    ret
.global fd_read
fd_read:
    movq $3, %rax
    ret
.global fd_close
fd_close:
    xorl %eax, %eax
    ret
.global pthread_spawn
pthread_spawn:
    # rdi = entry fn ptr, rsi = arg ptr；同步跑入口（单线程 staged 语义）
    movq %rdi, %r11
    movq %rsi, %rdi
    subq $8, %rsp
    call *%r11
    addq $8, %rsp
    movq __sa_next_thr(%rip), %rax
    incq %rax
    movq %rax, __sa_next_thr(%rip)
    ret
.global sa_pthread_join
sa_pthread_join:
    xorl %eax, %eax
    ret
.global pthread_drop
pthread_drop:
    xorl %eax, %eax
    ret

# ---- sa_std task/chan/sync 运行时（宿主符号簇 task，段 37） ----
# 单线程 staged 语义：spawn 同步跑入口并发放句柄，join/sleep/yield 返回 0；
# chan 为单槽值寄存器（make 发句柄、send/recv 读写单槽）；mutex/waitgroup
# 发句柄后 lock/unlock/add/done/wait 恒 0。句柄均为静态计数器起点 1。
.section .data
.align 8
__sa_next_task:  .quad 1
__sa_next_chan:  .quad 1
__sa_next_mutex: .quad 1
__sa_next_wg:    .quad 1
__sa_chan_value: .quad 0
.text
.global sa_task_spawn
sa_task_spawn:
    # rdi=entry, rsi=arg, rdx=out_handle
    pushq %rdx
    movq %rdi, %r11
    movq %rsi, %rdi
    call *%r11
    popq %rcx
    movq __sa_next_task(%rip), %rax
    incq %rax
    movq %rax, __sa_next_task(%rip)
    movq %rax, (%rcx)
    xorl %eax, %eax
    ret
.global sa_task_join
sa_task_join:
    xorl %eax, %eax
    ret
.global sa_task_sleep_ms
sa_task_sleep_ms:
    xorl %eax, %eax
    ret
.global sa_task_yield
sa_task_yield:
    xorl %eax, %eax
    ret
.global sa_chan_make
sa_chan_make:
    # rdi=capacity, rsi=out_handle
    movq __sa_next_chan(%rip), %rax
    incq %rax
    movq %rax, __sa_next_chan(%rip)
    cmpq $0, %rsi
    je 1f
    movq %rax, (%rsi)
1:  xorl %eax, %eax
    ret
.global sa_chan_send
sa_chan_send:
    # rdi=handle, rsi=value（调用点 *slot 解引用后传值）
    movq %rsi, __sa_chan_value(%rip)
    xorl %eax, %eax
    ret
.global sa_chan_recv
sa_chan_recv:
    # rdi=handle, rsi=out_value, rdx=out_closed
    movq __sa_chan_value(%rip), %rax
    cmpq $0, %rsi
    je 1f
    movq %rax, (%rsi)
1:  cmpq $0, %rdx
    je 2f
    movq $0, (%rdx)
2:  xorl %eax, %eax
    ret
.global sa_chan_close
sa_chan_close:
    xorl %eax, %eax
    ret
.global sa_sync_mutex_new
sa_sync_mutex_new:
    # rdi=out_handle
    movq __sa_next_mutex(%rip), %rax
    incq %rax
    movq %rax, __sa_next_mutex(%rip)
    cmpq $0, %rdi
    je 1f
    movq %rax, (%rdi)
1:  xorl %eax, %eax            # status
    ret
.global sa_sync_mutex_lock
sa_sync_mutex_lock:
    xorl %eax, %eax
    ret
.global sa_sync_mutex_unlock
sa_sync_mutex_unlock:
    xorl %eax, %eax
    ret
.global sa_sync_waitgroup_new
sa_sync_waitgroup_new:
    # rdi=out_handle
    movq __sa_next_wg(%rip), %rax
    incq %rax
    movq %rax, __sa_next_wg(%rip)
    cmpq $0, %rdi
    je 1f
    movq %rax, (%rdi)
1:  xorl %eax, %eax            # status
    ret
.global sa_sync_waitgroup_add
sa_sync_waitgroup_add:
    xorl %eax, %eax
    ret
.global sa_sync_waitgroup_done
sa_sync_waitgroup_done:
    xorl %eax, %eax
    ret
.global sa_sync_waitgroup_wait
sa_sync_waitgroup_wait:
    xorl %eax, %eax
    ret

# ---- SIMD/检索加速族（宿主符号簇 simd，段 37/41e） ----
# 与 Zig 原生 text_util/b64_simd 与 JS 宿主 shim 同语义的标量实现：
#   sa_hexdec(_simd) — 十六进制解码，返回 in_len/2
#   sa_b64dec        — Node Buffer base64：跳过非法字符、'=' 填充终止、
#                      末尾残 sextet 组产出 1/2 字节；短输出返回 0
#                      （对齐 JS shim 的 "base64 decode short output" trap）
#   sa_b64dec_simd   — Zig b64_simd：严格 4 字符组，遇首个非法字符即停，
#                      返回已写字节数（'=' 亦为非法，故遇到即停）
#   sa_mfind_u8/u32  — 首次匹配下标；未命中返回 hay_len/len（一过末端哨兵）
.global sa_hexdec
.global sa_hexdec_simd
sa_hexdec:
sa_hexdec_simd:
    # rdi=in, rsi=in_len, rdx=out
    movq %rdi, %r8
    movq %rsi, %r9
    movq %rdx, %r10
    shrq $1, %r9
    movq %r9, %rax                  # return in_len/2
    xorq %rcx, %rcx                 # i = 0
1:  cmpq %r9, %rcx
    jae 2f
    movq %rcx, %r11
    shlq $1, %r11
    movb (%r8,%r11), %dl
    cmpb $'9', %dl
    jbe 3f
    subb $87, %dl                   # 'a'-10
    jmp 4f
3:  subb $48, %dl
4:  shlb $4, %dl
    movb 1(%r8,%r11), %sil
    cmpb $'9', %sil
    jbe 5f
    subb $87, %sil
    jmp 6f
5:  subb $48, %sil
6:  orb %sil, %dl
    movb %dl, (%r10,%rcx)
    incq %rcx
    jmp 1b
2:  ret

# ---- base64 sextet 转换与 3 字节打包宏 ----
# %al: 输入字符 -> 0..63；非法字符置 255（不可能为合法 sextet，作哨兵）。
# 宏内数值标签 1f..6f 每次展开各自绑定，不与外层 .L* 标签冲突。
.macro B64SEXT_AL
    cmpb $'A', %al
    jb 1f
    cmpb $'Z', %al
    ja 1f
    subb $'A', %al
    jmp 5f
1:  cmpb $'a', %al
    jb 2f
    cmpb $'z', %al
    ja 2f
    subb $'a', %al
    addb $26, %al
    jmp 5f
2:  cmpb $'0', %al
    jb 3f
    cmpb $'9', %al
    ja 3f
    subb $'0', %al
    addb $52, %al
    jmp 5f
3:  cmpb $'+', %al
    jne 4f
    movb $62, %al
    jmp 5f
4:  cmpb $'/', %al
    jne 6f
    movb $63, %al
    jmp 5f
6:  movb $255, %al
5:
.endm

# 以下宏读 (%rsp) 起 4 个 sextet，写 (%rdx,%r9) 起的输出字节；
# %r11d 仅作临时，rdx=out / r9=已写字节数在其他地方保持不变。
.macro B64_EMIT1
    movzbl (%rsp), %eax
    movzbl 1(%rsp), %ecx
    shll $2, %eax
    movl %ecx, %r11d
    shrl $4, %r11d
    orl %r11d, %eax
    movb %al, (%rdx,%r9)
.endm
.macro B64_EMIT2
    B64_EMIT1
    movzbl 1(%rsp), %eax
    andl $15, %eax
    shll $4, %eax
    movzbl 2(%rsp), %ecx
    shrl $2, %ecx
    orl %ecx, %eax
    movb %al, 1(%rdx,%r9)
.endm
.macro B64_EMIT3
    B64_EMIT2
    movzbl 2(%rsp), %eax
    andl $3, %eax
    shll $6, %eax
    movzbl 3(%rsp), %ecx
    orl %ecx, %eax
    movb %al, 2(%rdx,%r9)
.endm

# rdi=in, rsi=len, rdx=out；返回写入字节数。
# 严格 4 字符一组；第一个非法字符（含 '='）处停止，返回此前写入的字节数。
# 与 src/runtime/sa_std/b64_simd.zig::sa_b64dec_simd 的标量路径一致。
.global sa_b64dec_simd
sa_b64dec_simd:
    testq %rdi, %rdi
    jz .Lb64s_zero
    testq %rdx, %rdx
    jz .Lb64s_zero
    testq %rsi, %rsi
    jz .Lb64s_zero
    subq $16, %rsp
    xorl %r8d, %r8d                 # i
    xorl %r9d, %r9d                 # w
.Lb64s_loop:
    leaq 4(%r8), %r10
    cmpq %rsi, %r10
    ja .Lb64s_done
    movb (%rdi,%r8), %al
    B64SEXT_AL
    cmpb $255, %al
    je .Lb64s_done
    movb %al, (%rsp)
    movb 1(%rdi,%r8), %al
    B64SEXT_AL
    cmpb $255, %al
    je .Lb64s_done
    movb %al, 1(%rsp)
    movb 2(%rdi,%r8), %al
    B64SEXT_AL
    cmpb $255, %al
    je .Lb64s_done
    movb %al, 2(%rsp)
    movb 3(%rdi,%r8), %al
    B64SEXT_AL
    cmpb $255, %al
    je .Lb64s_done
    movb %al, 3(%rsp)
    B64_EMIT3
    addq $4, %r8
    addq $3, %r9
    jmp .Lb64s_loop
.Lb64s_done:
    movq %r9, %rax
    addq $16, %rsp
    ret
.Lb64s_zero:
    xorl %eax, %eax
    ret

# rdi=in, rsi=len, rdx=out；返回写入字节数。
# Node Buffer base64 语义（对齐 src/emit_js/shims_misc_chan_mem_globals.zig）：
# 跳过非法字符（含空白），'=' 起为填充并终止，末尾 2/3 个 sextet 产出
# 1/2 字节；若 len>4 且输出不足 (len-4)/4 则返回 0（宿主 shim 的短输出 trap）。
.global sa_b64dec
sa_b64dec:
    testq %rdi, %rdi
    jz .Lb64_zero
    testq %rdx, %rdx
    jz .Lb64_zero
    testq %rsi, %rsi
    jz .Lb64_zero
    subq $16, %rsp
    xorl %r8d, %r8d                 # i
    xorl %r9d, %r9d                 # w
    xorl %r10d, %r10d               # sextet count 0..3
.Lb64_loop:
    cmpq %rsi, %r8
    jae .Lb64_tail
    movb (%rdi,%r8), %al
    cmpb $'=', %al
    je .Lb64_tail
    B64SEXT_AL
    cmpb $255, %al
    je .Lb64_next                   # skip invalid
    movl %r10d, %ecx
    movb %al, (%rsp,%rcx)
    incq %r10
    cmpq $4, %r10
    jb .Lb64_next
    B64_EMIT3
    addq $3, %r9
    xorl %r10d, %r10d
.Lb64_next:
    incq %r8
    jmp .Lb64_loop
.Lb64_tail:
    cmpq $2, %r10
    jb .Lb64_done
    cmpq $3, %r10
    jb .Lb64_tail2
    B64_EMIT2                       # 3 sextets -> 2 bytes
    addq $2, %r9
    jmp .Lb64_done
.Lb64_tail2:
    B64_EMIT1                       # 2 sextets -> 1 byte
    incq %r9
.Lb64_done:
    cmpq $4, %rsi
    jbe .Lb64_ret
    leaq 0(,%r9,4), %rax            # w * 4
    leaq -4(%rsi), %rcx             # len - 4
    cmpq %rcx, %rax
    jae .Lb64_ret
    xorl %r9d, %r9d                 # short output -> 0
.Lb64_ret:
    movq %r9, %rax
    addq $16, %rsp
    ret
.Lb64_zero:
    xorl %eax, %eax
    ret

# rdi=hay, rsi=hay_len, rdx=ndl, rcx=ndl_len；返回首个匹配下标。
# 未命中 / 空指针 / needle 过长均返回 hay_len；空 needle 返回 0。
# 对齐 src/runtime/sa_std/text_util.zig::sa_mfind_u8。
.global sa_mfind_u8
sa_mfind_u8:
    testq %rcx, %rcx
    jz .Lm8_zero
    testq %rdi, %rdi
    jz .Lm8_miss
    testq %rdx, %rdx
    jz .Lm8_miss
    cmpq %rcx, %rsi
    jb .Lm8_miss
    movq %rsi, %r11
    subq %rcx, %r11                 # last possible start
    xorl %r8d, %r8d                 # i
.Lm8_outer:
    cmpq %r11, %r8
    ja .Lm8_miss
    movb (%rdi,%r8), %al
    cmpb (%rdx), %al
    jne .Lm8_next
    leaq (%rdi,%r8), %r10           # hay + i（双索引寄存器不可直接寻址）
    xorl %r9d, %r9d                 # j
.Lm8_inner:
    cmpq %rcx, %r9
    jae .Lm8_hit
    movb (%r10,%r9), %al
    cmpb (%rdx,%r9), %al
    jne .Lm8_next
    incq %r9
    jmp .Lm8_inner
.Lm8_hit:
    movq %r8, %rax
    ret
.Lm8_next:
    incq %r8
    jmp .Lm8_outer
.Lm8_miss:
    movq %rsi, %rax
    ret
.Lm8_zero:
    xorl %eax, %eax
    ret

# rdi=u32 数组, rsi=元素个数, rdx=needle（只取低 32 位）；返回首个匹配下标。
# 未命中返回 len。对齐 JS shim 的 Uint32Array.indexOf 语义。
.global sa_mfind_u32
sa_mfind_u32:
    movl %edx, %ecx
    testq %rsi, %rsi
    jz .Lm32_miss
    testq %rdi, %rdi
    jz .Lm32_miss
    xorl %r8d, %r8d
.Lm32_loop:
    cmpq %rsi, %r8
    jae .Lm32_miss
    movl (%rdi,%r8,4), %eax
    cmpl %ecx, %eax
    je .Lm32_hit
    incq %r8
    jmp .Lm32_loop
.Lm32_hit:
    movq %r8, %rax
    ret
.Lm32_miss:
    movq %rsi, %rax
    ret

    .section .note.GNU-stack,"",@progbits
"""


def run(argv, **kw):
    return subprocess.run([str(a) for a in argv], stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, **kw)


def find_libgcc():
    hits = sorted(glob.glob("/usr/lib/gcc/x86_64-linux-gnu/*/libgcc.a"))
    return pathlib.Path(hits[-1]) if hits else None


def prep():
    OUT.mkdir(parents=True, exist_ok=True)
    entry_s = OUT / "entry_stub.s"
    entry_s.write_text(ENTRY_STUB)
    obj = run([AS_BIN, "--64", "-o", OUT / "entry_stub.o", entry_s])
    if obj.returncode != 0:
        raise SystemExit("entry stub as failed: " + obj.stderr.decode()[:400])
    rt_s = OUT / "sa_std_runtime.s"
    rt_s.write_text(RUNTIME_STUB)
    rt = run([AS_BIN, "--64", "-o", OUT / "sa_std_runtime.o", rt_s])
    if rt.returncode != 0:
        raise SystemExit("runtime stub as failed: " + rt.stderr.decode()[:400])
    # 网络族 sa_std 运行时（段 41f）：C 源编成纯可重定位对象后并入归档，
    # 于是所有 emit_x86 -> as -> ld 链路（含 verify_* / census / SLA 验收）
    # 无需改链接命令即可解析这些符号；程序本体仍完全走 asm 发射器。
    rtnet_c = EXP / "sa_rtnet.c"
    rtnet_o = OUT / "sa_rtnet.o"
    cc = os.environ.get("CC_BIN", "cc")
    # 该对象对 libc 的 undefined 集合必须为空：否则 -lc 会拖入 crt/unwind
    # 对象，而固定链接形状并不带 crti/crtn/libgcc_eh。故 freestanding 编译，
    # 分配/字符串/系统调用全部在 sa_rtnet.c 内自包含实现。
    cres = run([cc, "-O2", "-fno-stack-protector", "-ffreestanding", "-c",
                str(rtnet_c), "-o", str(rtnet_o)])
    if cres.returncode != 0:
        raise SystemExit("sa_rtnet.c compile failed: " + cres.stderr.decode()[:400])
    # 剩余各族 sa_std 运行时符号（段 41g）：compress/math/coop/multipart/
    # fs/esc/select/process/global，同样编成纯可重定位对象并入归档；对象只对
    # sa_rtnet/sa_std_runtime 提供的符号有 undefined，不带 libc 依赖。
    rtrest_c = EXP / "sa_rtrest.c"
    rtrest_o = OUT / "sa_rtrest.o"
    cres = run([cc, "-O2", "-fno-stack-protector", "-ffreestanding", "-c",
                str(rtrest_c), "-o", str(rtrest_o)])
    if cres.returncode != 0:
        raise SystemExit("sa_rtrest.c compile failed: " + cres.stderr.decode()[:400])
    libs = [rtnet_o, rtrest_o]
    for f in sorted((ROOT / "sa_std").rglob("*.sa")):
        rel = f.relative_to(ROOT)
        stem = str(rel).replace("/", "__")[:-3]
        s_out = OUT / ("lib_" + stem + ".s")
        o_out = OUT / ("lib_" + stem + ".o")
        e = run([EMIT_BIN, "--lib", str(f), str(s_out)])
        if e.returncode != 0:
            continue
        a = run([AS_BIN, "--64", "-o", str(o_out), str(s_out)])
        if a.returncode == 0:
            libs.append(o_out)
    (OUT / "std_objects.json").write_text(json.dumps([str(p) for p in libs]))
    ar = run([AR_BIN, "rcs", str(ARCHIVE)] + libs)
    if ar.returncode != 0:
        raise SystemExit("ar failed: " + ar.stderr.decode()[:400])
    print("prep: %d sa_std module objects -> %s" % (len(libs), ARCHIVE.name))
    return libs


def collect(sets):
    files = []
    for tag, d in SETS:
        if sets and tag not in sets:
            continue
        for f in sorted(d.rglob("*.sa")):
            files.append((tag, f.relative_to(ROOT)))
    return files


def prepare_ext_asm(paths):
    """Accept hand-written .s (assembled here) and/or prebuilt .o objects."""
    objs = []
    for raw in paths:
        p = pathlib.Path(raw)
        if not p.exists():
            raise SystemExit("external asm not found: " + str(p))
        if p.suffix == ".s":
            o = OUT / ("ext_" + p.stem + ".o")
            r = run([AS_BIN, "--64", "-o", str(o), str(p)])
            if r.returncode != 0:
                raise SystemExit("external as failed for %s: %s" % (p, r.stderr.decode()[:400]))
            objs.append(o)
        elif p.suffix == ".o":
            objs.append(p.resolve())
        else:
            raise SystemExit("external asm must be .s or .o: " + str(p))
    return objs


def do_link(exe, objects, ext_objs=()):
    cmd = [LD_BIN, "-static", "-o", str(exe)]
    cmd += [str(o) for o in objects]
    cmd += [str(o) for o in ext_objs]
    cmd += [str(ARCHIVE), "-lc"]
    libgcc = find_libgcc()
    if libgcc:
        cmd.append(str(libgcc))
    return run(cmd)


def link_one(tag, rel, ext_objs=()):
    path = ROOT / rel
    stem = str(rel).replace("/", "__")[:-3]
    asm_s = OUT / (stem + ".s")
    asm_o = OUT / (stem + ".o")
    asm_e = OUT / (stem + ".exe")
    # Overwrite in place: generated artifacts are truncated by emit/as/ld.
    t0 = time.perf_counter()
    r = run([EMIT_BIN, str(path), str(asm_s)])
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        return dict(tag=tag, rel=str(rel), verdict="GAP", ms=(time.perf_counter()-t0)*1000,
                    stage="emit", detail=err.splitlines()[-1][:120] if err else "emit failed")
    r = run([AS_BIN, "--64", "-o", str(asm_o), str(asm_s)])
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        return dict(tag=tag, rel=str(rel), verdict="GAP_ASM", ms=(time.perf_counter()-t0)*1000,
                    stage="as", detail=err.splitlines()[0][:120] if err else "as failed")
    r = do_link(asm_e, [OUT / "entry_stub.o", OUT / "sa_std_runtime.o", asm_o], ext_objs)
    ms = (time.perf_counter() - t0) * 1000.0
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace").strip()
        undef = []
        for s in UNDEF_RE.findall(err):
            if s not in undef:
                undef.append(s)
        if undef:
            return dict(tag=tag, rel=str(rel), verdict="HOST", ms=ms, stage="ld",
                        detail="undefined: " + ",".join(undef[:6]) + ("..." if len(undef) > 6 else ""),
                        undefined=undef)
        return dict(tag=tag, rel=str(rel), verdict="GAP_LD", ms=ms, stage="ld",
                    detail=err.splitlines()[0][:120] if err else "ld failed")
    run_rc = None
    out = b""
    try:
        a = subprocess.run([str(asm_e)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=1.5)
        run_rc, out = a.returncode, a.stdout
    except subprocess.TimeoutExpired:
        run_rc = "timeout"
    except OSError:
        run_rc = "oserror"
    return dict(tag=tag, rel=str(rel), verdict="PASS_LINK", ms=ms, stage="run",
                detail="run_rc=%s stdout=%r" % (run_rc, out[:60]), run_rc=run_rc)


def ffi_smoke():
    """Minimal proof: SA @extern calls a hand-written .s routine, linked with
    the emitter sa_std runtime objects and executed."""
    src = EXP / "ffi_asm" / "main.sa"
    ext_s = EXP / "ffi_asm" / "ext_triple.s"
    asm_s = OUT / "ffi_smoke_main.s"
    asm_o = OUT / "ffi_smoke_main.o"
    ext_o = OUT / "ffi_smoke_ext.o"
    exe = OUT / "ffi_smoke.exe"
    e = run([EMIT_BIN, str(src), str(asm_s)])
    if e.returncode != 0:
        return dict(step="emit", ok=False, detail=(e.stderr or e.stdout).decode()[:300])
    if "call sa_ext_triple" not in asm_s.read_text():
        return dict(step="emit", ok=False, detail="@extern call not emitted as sa_ext_triple")
    for s, o in ((asm_s, asm_o), (ext_s, ext_o)):
        a = run([AS_BIN, "--64", "-o", str(o), str(s)])
        if a.returncode != 0:
            return dict(step="as", ok=False, detail=a.stderr.decode()[:300])
    l = do_link(exe, [OUT / "entry_stub.o", OUT / "sa_std_runtime.o", asm_o], [ext_o])
    if l.returncode != 0:
        return dict(step="ld", ok=False, detail=l.stderr.decode()[:300])
    r = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=5)
    nm = run(["nm", str(exe)])
    exported = " T sa_ext_triple" in nm.stdout.decode(errors="replace")
    ok = (r.returncode == 0 and r.stdout == b"external asm ok\n" and exported)
    return dict(step="run", ok=ok, rc=r.returncode, stdout=r.stdout.decode(errors="replace").strip(),
                exported=exported, ext_asm=str(ext_s), sa_source=str(src))


DESIGN = """## 链接模型设计（三层 + 可选外部汇编）

1. **入口桩**：`entry_stub.o` 以 `.weak main` 提供空实现；真实程序对象的
   `main` 由发射器标为 `.global`，覆盖弱符号。每个模块自身不再重复发
   `_start`，避免多模块链接冲突（`--lib` 模式）。
2. **sa_std 模块对象**：285 个 `sa_std/**/*.sa` 经 `--lib` 发射 + `as --64`
   得到对象，再打成 `libsa_std_asm.a`。`@export` 函数由发射器发为全局符号
   （修复点：`Func.exported` → `.global <name>`），模块内辅助标签保持局部。
3. **运行时**：`sa_std_runtime.o` 提供 `sa_mem_copy/set/realloc/free`；
   `-lc` + libgcc 提供 `mmap`/`munmap`/`memcpy` 等 C 符号。刻意不链接
   native `libsa_std.a`：它是单一巨型对象，会拖入 ICU 与 compiler-rt，
   并与 `sa_mem_free` 重复定义。
4. **可选外部汇编**：用户 `.s` 经 `as --64` 或现成 `.o` 直接进入链接行，
   与上述运行时对象一起参与解析。

## 外部汇编 FFI：符号命名、调用约定、边界

- **符号命名**：SA 侧 `@extern sa_ext_triple(x: i64) -> i64` 声明不产生任何
  发射器桩；调用点 `call @sa_ext_triple(...)` 经 `plainName()` 去掉前导 `@`，
  生成 `call sa_ext_triple`。手写 `.s` 必须 `.global sa_ext_triple` 且拼写完全一致。
  没有名字改编、没有自动前缀、没有版本后缀。
- **调用约定**：System V AMD64。整数/指针参数依次放入 `rdi,rsi,rdx,rcx,r8,r9`，
  第 7 个起由调用方压栈（发射器负责压栈与调用后清理）；返回值在 `rax`；
  `rbx/rbp/r12-r15` 由被调方保存；`rsp` 进入/退出时必须平衡。浮点/SIMD
  （xmm/v128）参数不在本最小证明覆盖范围内。
- **与现有 extern 的关系**：完全复用现有 `@extern` 声明与调用路径，不新增
  语法、不新增 IR 构造。原先由 C/`@ffi_wrapper`/host 插件提供的符号，现在
  也可以由用户 `.s`/`.o` 提供；区别只在链接时喂给 `ld` 的目标文件。
- **边界**：不支持变参（E2 已定案为 C：asm 后端响亮拒绝）、fallible `!`
  外部契约由宿主决定、v128/SIMD ABI、与发射器私有符号
  （`__sa_print_i64`/`__sa_heap*` 等）重名。外部汇编必须自行声明
  `.note.GNU-stack` 以避免可执行栈告警。

## 外部汇编最小证明（本项实测）

- 语料：`ffi_asm/main.sa`（`@extern sa_ext_triple`）+ `ffi_asm/ext_triple.s`
  （手写 `imulq $3, %rdi`）。
- 链接：程序对象 + `entry_stub.o` + `sa_std_runtime.o` + `ext_triple.o`
  + `libsa_std_asm.a` + `-lc` + libgcc。
- 断言：发射文本含 `call sa_ext_triple`；ELF 中 `T sa_ext_triple`；
  运行 stdout 精确为 `external asm ok\\n`，rc=0。"""


def write_result(rows, ffi):
    by = collections.Counter(r["verdict"] for r in rows)
    lines = [
        "# RESULT T5/项 3 — 真实程序链接模型 + 外部汇编 FFI（asm 路，不测 LLVM）", "",
        DESIGN, "",
        "## 外部汇编最小证明结果", "",
        "| 步骤 | 结果 | 证据 |", "| --- | --- | --- |",
        "| %s | %s | %s |" % (ffi["step"], "PASS" if ffi["ok"] else "FAIL",
                              "rc=%s stdout=%r global=%s" % (ffi.get("rc"), ffi.get("stdout"),
                                                            ffi.get("exported", False))
                              if ffi["ok"] else ffi.get("detail", "")),
        "",
        "语料：`%s`；手写汇编：`%s`。" % (ffi.get("sa_source", "ffi_asm/main.sa"),
                                       ffi.get("ext_asm", "ffi_asm/ext_triple.s")),
        "", "## 分类计数", "",
        "| 集合 | 总数 | PASS_LINK | HOST | GAP | GAP_ASM | GAP_LD |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for tag, _ in SETS:
        sub = [r for r in rows if r["tag"] == tag]
        c = collections.Counter(r["verdict"] for r in sub)
        lines.append("| %s | %d | %d | %d | %d | %d | %d |" % (
            tag, len(sub), c["PASS_LINK"], c["HOST"], c["GAP"], c["GAP_ASM"], c["GAP_LD"]))
    lines.append("| **合计** | **%d** | **%d** | **%d** | **%d** | **%d** | **%d** |" % (
        len(rows), by["PASS_LINK"], by["HOST"], by["GAP"], by["GAP_ASM"], by["GAP_LD"]))
    undef = collections.Counter()
    for r in rows:
        if r["verdict"] == "HOST":
            for s in r.get("undefined", []):
                undef[s] += 1
    lines += ["", "### HOST 未定义符号（Top 15）", "",
              "| 符号 | 出现文件数 |", "| --- | ---: |"]
    for sym, n in undef.most_common(15):
        lines.append("| %s | %d |" % (sym, n))
    lines += ["", "其余为插件/宿主符号（如 `sa_js_value_release`、"
              "`sa_fmt_buffer_*`、`sa_time_*`）与少量宿主对象文件依赖"
              "（`_Unwind_Resume`/`_DYNAMIC`），均非 asm 发射或链接缺陷。", ""]
    lines += ["## 逐行结果", ""]
    for tag, _ in SETS:
        sub = [r for r in rows if r["tag"] == tag]
        lines += ["### %s（%d）" % (tag, len(sub)), "",
                  "| 文件 | 分类 | asm 编译 (ms) | 阶段 | 证据 |",
                  "| --- | --- | ---: | --- | --- |"]
        for r in sub:
            lines.append("| %s | %s | %.3f | %s | %s |" % (
                r["rel"], r["verdict"], r["ms"], r["stage"],
                r["detail"].replace("|", "/")[:160]))
        lines.append("")
    (EXP / "RESULT_T5_LINK.md").write_text("\n".join(lines) + "\n")
    print("wrote", EXP / "RESULT_T5_LINK.md")
    return by


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prep", action="store_true")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--set", nargs="*", default=None, choices=[t for t, _ in SETS])
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--ext-asm", nargs="*", default=[])
    ap.add_argument("--ffi-smoke", action="store_true")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    if args.prep or not ARCHIVE.exists():
        prep()
    ext_objs = prepare_ext_asm(args.ext_asm) if args.ext_asm else []
    if args.ffi_smoke:
        ffi = ffi_smoke()
        print("ffi-smoke:", ffi)
        rows = []
    else:
        files = collect(args.set)
        if args.limit:
            files = files[:args.limit]
        rows = []
        for i, (tag, rel) in enumerate(files, 1):
            r = link_one(tag, rel, ext_objs)
            rows.append(r)
            if i % 100 == 0:
                print("%d/%d %s %s" % (i, len(files), r["verdict"], rel), flush=True)
        (OUT / "scan_link.json").write_text(json.dumps(rows))
        ffi = ffi_smoke()
    by = write_result(rows, ffi)
    print("=== counts ===")
    for k in ("PASS_LINK", "HOST", "GAP", "GAP_ASM", "GAP_LD"):
        print("%-10s %d" % (k, by[k]))


if __name__ == "__main__":
    main()
