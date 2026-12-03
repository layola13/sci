# ASM 队列 41b 续段：指针间接写修复收尾（分支 `asm-host`，基点 `c70c6de4`）

本段是上一轮被 OOM 连带杀掉的 agent 的接续。按「先盘点再续、不从零重做」执行：
上一轮成果均在 sci 树中——`src/emit_x86/mod.zig` 未提交发射器改动（+16 行）、
`experiments/asm_exp/ptr_repro/` 的两个 minim 与验证脚本、扫到一半的 `verify_ptr.json`。
本段只做复跑确认、扫完剩余语料、写结果、提交。

纪律：只走 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM**。
发射器为当前工作区未提交改动以 `-O ReleaseFast` 重建的 `/tmp/asm_emit_ptr_41b`
（mtime `2026-12-04 00:04`），确保二进制与本段 diff 一致（旧的 `/tmp/asm_emit_ptr`
早于改动，不用于本段读数）。

## 1. 修复内容（`src/emit_x86/mod.zig`，两处卡点）

- **卡点 A（指针形参）**：`parseFuncs` 识别 `: ptr` 形参并登记到 `Func.heap_vars`，
  使 `store p+off, v` / `load p+off` 解引用指针值，而不是写持有指针的本地栈槽。
- **卡点 B（SLA 指针槽）**：`emitFunction` 中 `load dest = ... as ptr` 时把 `dest`
  登记为指针值，使后续 `store q+off` / `load q+off` 按指针间接寻址，而不是对
  `q` 的帧槽加偏移。

## 2. 两个 minim 复跑（均通过）

| minim | 预期 rc | 实测 rc | 结论 |
| --- | ---: | ---: | --- |
| `min_param_ptr` | 42 | 42 | PASS（103.874 ms） |
| `min_ptr_slot` | 7 | 7 | PASS（12.777 ms） |

## 3. 受影响语料扫完（14 项，逐个串行）

10 项链接并运行成功，rc=0 且输出与语义预期一致；4 项报宿主符号未定义，
属**已知未补符号类，不是本缺陷**，照实登记。基线 `RESULT_ALL_DEMOS.md` 中这 14 项
均为 `HOST`（ld undefined）；本段用完整链接模型补入 `libsa_std_asm.a` 后，
可运行项全部得到正确输出。

| 语料 | 实测 | 备注 |
| --- | --- | --- |
| `demos/js/965_task_spawn_join/main.sa` | rc=0 `42\n0\n` | 指针形参回写生效 |
| `demos/js/966_chan_rendezvous/main.sa` | rc=0 `7\n0\n` | 指针槽回写生效 |
| `demos/js/969_task_sleep_order/main.sa` | rc=0 `111\n0\n` | |
| `demos/js/970_sync_mutex_contention/main.sa` | rc=0 `1\n3\n` | |
| `demos/js/971_sync_waitgroup/main.sa` | rc=0 `0\n` | |
| `demos/c/974_sab_call_dest/main.sa` | rc=0 `42\n0\n` | |
| `demos/js/974_sab_call_dest/main.sa` | rc=0 `42\n0\n` | |
| `demos/c/184_pthread_spawn_join/main.sa` | rc=0 `5\n` | |
| `demos/js/184_pthread_spawn_join/main.sa` | rc=0 `5\n` | |
| `demos/rosetta/184_pthread_spawn_join/main.sa` | rc=0 `5\n` | |
| `demos/c/965_tls_config/main.sa` | ld 失败 | `sa_std_tls_client_config_{add_ca_memory,free,new}` 未定义（已知未补符号） |
| `demos/rosetta/965_npm_handle_ctor_method/main.sa` | ld 失败 | `ee_max_listeners,ee_new,sa_js_value_release` 未定义（已知未补符号） |
| `demos/c/966_sockopt_loopback/main.sa` | ld 失败 | `sa_std_net_{getsockopt_int,setsockopt_int,udp_bind},sa_std_process_id` 未定义（已知未补符号） |
| `demos/rosetta/966_npm_handle_string_out/main.sa` | ld 失败 | `os_user_info,sa_js_value_release,ui_username` 未定义（已知未补符号） |

逐项原始读数见 `ptr_repro/verify_ptr.json`。

## 4. SLA 大语料运行值对照（预期 238 / 240）

| 语料 | 预期 rc | 实测 rc | emit+as+ld 墙钟 | 结论 |
| --- | ---: | ---: | ---: | --- |
| `sla_val/main.sa` | 240 | **-11**（SIGSEGV） | 19.3 ms | 未达预期（既有失败） |
| `sla_t100k/main.sa` | 238 | **-11**（SIGSEGV） | 24400.8 ms | 未达预期（既有失败） |

定性依据（均为修复前已存在的失败，非本指针修复引入）：

- gdb 回溯：`sla_val` 的 SIGSEGV 落在 `sla__vec_0_2_L_VEC_INDEX_OK_11`（sa_std vec
  索引助手），与 `RESULT-ASM-REALLOC.md` 记录的 vec 空指针 SIGSEGV 同类。
- A/B 对照：用修复前发射器 `/tmp/asm_emit_host`（`RESULT-ASM-REALLOC.md` 已确认早于
  本改动）跑 `sla_val` 同样 `run_rc=-11`；`sla_val` 目录自带的预编译 `app` 亦 SIGSEGV。
- 链接链本身正常：`RESULT_T5_LINK.md` 记录 t100k 全链 emit/as/ld PASS；本段 emit 24.4 s
  未出现内存异常。
- 解释器侧 `sa run sla_val/main.sa` 亦 `rc=1 InvalidAddress`，说明该 SLA 生成语料在
  当前树/环境下本就不可正常运行。

按「照实登记」口径，两项记为 MISMATCH，不调整预期值，也不把本缺陷算作原因。

## 5. 内存纪律执行

- 全部语料逐个串行，未并行扫；每个批次前后 `free -m` 记录。
- SLA 运行加 `ulimit -v 8000000`（8 GB）地址空间护栏，避免重演上一轮
  `asm_emit_defs2` 涨到约 11 GB 带下线服务的 OOM。
- 全程可用内存始终 > 3.5 GB，未见进程异常膨胀，未触发护栏。

## 6. 交付与提交

提交信息：`asm: fix indirect store through pointer params and pointer slots`。
纳入提交：`src/emit_x86/mod.zig`、`experiments/asm_exp/ptr_repro/`、`RESULT-ASM-PTR.md`。
不纳入：工作区残留的 `experiments/sa2/`（他人/主会话内容）。
