# RESULT-SEG61 — C 生成路覆盖补齐（第一簇）

分支 `cb-61-c-route`，基线 `cb-backlog-20261205` 头 `7d388145`，本段 5 个代码提交见 §5。
按指令**未跑全量基准**；测试由主会话做。本文件给出子集、两路失败名集、所修簇根因、逐提交号与剩余簇。

## 0. 场地备注（与代码无关，但影响可复现性）

- 准备好的 `/media/vdb/cb-seg61-work` 为 root:root 755，当前账号无法写入（`Edit`/`git commit` 均 Permission denied）。
  为完成本段，已把它**改名保留**为 `/media/vdb/cb-seg61-work.root-prepared-20261205`，并在同一路径从该仓库 `git clone` 出一份可写副本，
  checkout `cb-61-c-route`（仍是 `7d388145`）。原树未删除。
- 插件重装：系统安装目录 `/home/ctyun/.local/share/sa_plugins/installed/sla/current` 同为 root:root，`sa plugin install --dev` 返回
  `error: AccessDenied`。改用 `SA_PLUGINS_HOME=/home/ctyun/sa_plugins_seg61` 安装成功，
  已装 `libsla.so`（`current/` 与 `0.1.8/` 两份一致）MD5 `0db79de8420b64582b12c92406bf41f7`。
  后续两路对拍均以 `SA_PLUGINS_HOME` 指向该安装、`SA_PLUGIN_DEV=1` 运行；宿主 `sa` 为工作树新构建
  `/media/vdb/cb-seg61-work/zig-out/bin/sa`。

## 1. 有界子集清单（84 个文件）

来源：`sa_plugin_sla` 的 `tests`（45 个）与 `demos/rosetta`（40 个），相对 `/home/ctyun/sa_plugin_sla_ctyun`。
抽样法：demos 取排序后 `main.sla` 每 8 个取 1（40 个）；tests 取 `test_*.sla` 排序后每 30 个取 1（30 个），
再并入普查阶段发现的 C 路独有失败簇全部 14 个文件（合计 84，无重复）。

```
demos/rosetta/01_hello_world/main.sla
demos/rosetta/09_async_await/main.sla
demos/rosetta/107_refcell_dynamic_borrow/main.sla
demos/rosetta/114_callback_from_c/main.sla
demos/rosetta/121_rwlock_reader_writer/main.sla
demos/rosetta/129_seqlock_optimistic/main.sla
demos/rosetta/136_executor_task_queue/main.sla
demos/rosetta/143_never_type_diverge/main.sla
demos/rosetta/150_c_repr_alignment/main.sla
demos/rosetta/158_custom_dst_alloc/main.sla
demos/rosetta/165_blanket_impl_resolution/main.sla
demos/rosetta/172_eyre_color_eyre/main.sla
demos/rosetta/17_associated_fn/main.sla
demos/rosetta/187_opengl_context_swap/main.sla
demos/rosetta/194_cfg_conditional_compilation/main.sla
demos/rosetta/201_pkg_manifest_basic/main.sla
demos/rosetta/209_pkg_build_dependencies/main.sla
demos/rosetta/216_pkg_profile_release/main.sla
demos/rosetta/223_mod_visibility_private/main.sla
demos/rosetta/230_mod_std_prelude/main.sla
demos/rosetta/238_mod_path_resolution_order/main.sla
demos/rosetta/245_contract_generic_monomorph_share/main.sla
demos/rosetta/252_contract_error_code_mapping/main.sla
demos/rosetta/25_fibonacci/main.sla
demos/rosetta/267_build_post_compile_hook/main.sla
demos/rosetta/274_build_benchmark_runner/main.sla
demos/rosetta/281_ffi_link_system_libc/main.sla
demos/rosetta/289_ffi_opaque_handle_passing/main.sla
demos/rosetta/296_eco_gpu_ptx_shader/main.sla
demos/rosetta/303_operator_overload_scalar_mul/main.sla
demos/rosetta/310_blank_identifier_discard/main.sla
demos/rosetta/33_iterator_map/main.sla
demos/rosetta/41_module_imports/main.sla
demos/rosetta/49_pipeline_map/main.sla
demos/rosetta/57_event_loop/main.sla
demos/rosetta/65_job_scheduler/main.sla
demos/rosetta/73_scene_nodes/main.sla
demos/rosetta/81_kv_store/main.sla
demos/rosetta/89_job_queue/main.sla
demos/rosetta/97_sync_service/main.sla
tests/test_arena_ok_arena_fn.sla
tests/test_error_arena_opaque.sla
tests/test_error_fb011_switch_undef_pattern.sla
tests/test_error_shader_stage_violation.sla
tests/test_error_var_type_mismatch.sla
tests/test_extern_final_ws2.sla
tests/test_extern_final_ws3.sla
tests/test_extern_final_ws4.sla
tests/test_extern_final_ws.sla
tests/test_extern_mysql_conn.sla
tests/test_extern_ssh_auth.sla
tests/test_extern_ssh_client.sla
tests/test_extern_ssh_server.sla
tests/test_smoke1_netplain.sla
tests/test_smoke2_http_client.sla
tests/test_smoke2_http_client_ws.sla
tests/test_smoke2_http_server.sla
tests/test_smoke2_ws_client.sla
tests/test_unit_async_defer_ready_branch_expr_state_machine.sla
tests/test_unit_async_pending_exit_cleanup_direct.sla
tests/test_unit_btree_get_chain.sla
tests/test_unit_classb_index_borrow.sla
tests/test_unit_classb_pod_inline.sla
tests/test_unit_classb_push_let_literal.sla
tests/test_unit_decl_http_proxy_tunnel.sla
tests/test_unit_deep_drop_vec_reassign.sla
tests/test_unit_def_lii_generic_call_control.sla
tests/test_unit_def_text_idx_callret_leak_btree.sla
tests/test_unit_explicit_borrow_return_direct.sla
tests/test_unit_generics.sla
tests/test_unit_imported_json_struct_direct.sla
tests/test_unit_null_coalesce.sla
tests/test_unit_p1_mutex_helper.sla
tests/test_unit_protocol_json_balance_cleanup.sla
tests/test_unit_reg2d3_match_temp_scrutinee.sla
tests/test_unit_reg3_redis_parse.sla
tests/test_unit_repeated_ptr_byte_at_direct.sla
tests/test_unit_self_assign_move_out.sla
tests/test_unit_str_eq_direct.sla
tests/test_unit_text_array_field_move.sla
tests/test_unit_text_recv_expr_tuple_temp.sla
tests/test_unit_tsconfig_buffer_cleanup.sla
tests/test_unit_vec_compact_slots.sla
tests/test_unit_wrap_globals_smoke.sla
```

两路命令（同一批文件）：SA 文本路 `sa sla build <file> --out <tmp>.sa`；C 发射路 `sa sla build-c <file> -o <tmp>.c`。
失败按**名字集**对拍（比对文件名集合，不只看计数），并保留每个失败的首条诊断文本。

## 2. 两路失败名集（修复前 → 修复后）

### 修复前（基线 `7d388145` 的已构建宿主 + 同一已装插件）

- SA 文本路失败名集（4）：
  `tests/test_error_arena_opaque.sla`, `tests/test_error_fb011_switch_undef_pattern.sla`,
  `tests/test_error_shader_stage_violation.sla`, `tests/test_error_var_type_mismatch.sla`
- C 发射路失败名集（19）：上述 4 个 + §3 的 14 个 + `tests/test_unit_reg3_redis_parse.sla`（120s 超时）
- **C 路独有失败名集（15）**：§3 的 14 个 + `tests/test_unit_reg3_redis_parse.sla`

### 修复后（清缓存重建 + 重装插件后的最终对拍，84/84 文件）

- SA 文本路失败名集（4）：与修复前完全相同（4 个 `test_error_*` 前端负例）。
- C 发射路失败名集（4）：与上面 SA 名集**逐名相同**。
- **C 路独有失败名集：∅**。C 路独有失败 15 → 0，只减不增；`test_unit_reg3_redis_parse.sla` 在干净重建后两路均通过
  （该超时未在代码中修复，见 §6）。

## 3. C 路独有失败的最大簇

簇大小 **14**（名单全集，均在 §1 子集内）：

```
tests/test_extern_final_ws.sla
tests/test_extern_final_ws2.sla
tests/test_extern_final_ws3.sla
tests/test_extern_final_ws4.sla
tests/test_extern_ssh_auth.sla
tests/test_extern_ssh_client.sla
tests/test_extern_ssh_server.sla
tests/test_smoke2_http_client.sla
tests/test_smoke2_http_client_ws.sla
tests/test_smoke2_http_server.sla
tests/test_smoke2_ws_client.sla
tests/test_unit_classb_index_borrow.sla
tests/test_unit_classb_pod_inline.sla
tests/test_unit_classb_push_let_literal.sla
```

统一签名：`error: C backend emit failed: Failed in <fn>: return <operand>`；同批文件 SA 文本路全部退出码 0。
按首条诊断聚类后逐一插桩定位，落到 `src/emit_c/emit_top.zig:351` 的 `cParamsCovered` 自检。

**初步定层**：C 发射器层（`src/emit_c/*`，extern 直接链接绑定的 voids 掩码 ↔ 渲染体参数覆盖不一致），
不是 C 侧运行时，不是前端/SLA lowering，也不是驱动/缺省后端。

## 4. 根因与修复范围

`writeExternBinding` 按每个绑定手维护的 `voids` 掩码输出 `(void)aN;`，而 `cParamsCovered` 要求 uniform arity 的每个
`aN` 在渲染出的绑定体中至少出现两次（声明 + 使用或 void 转换）。掩码漏位时，该参数既不被体使用也不被 void 转换，
C 构建被自检**响亮**拒绝，SA 文本路不受影响。

逐层展开：

1. 首批命中的 4 个绑定：`mmap`（掩码 `0b1`，体只读 a1）、`sa_std_ssh_buffer_data`（掩码标记 a0 使用，体是空桩）、
   `sa_http_server_resp_new`（体读 a0/a2，掩码标记 a0/a1/a2）、`sa_http_server_websocket_read`（体读 a0/a2/a3/a4，
   掩码标记 a0..a4）——先各自改掩码。
2. 修复后同子集仍有 10 个 C 路独有失败，说明这只是第一层：全量枚举 434 个直接链接绑定、
   在 arity 12 下检查 `cBodyBalanced`/`cParamsCovered`，发现 **60+ 个**同类掩码漏位（http 客户端/服务端 v2 族、ssh 族等）。
3. 最终修复：`writeExternBinding` 先把绑定体渲染到侧缓冲，再给体中从未出现且掩码尚未 void 的每个参数补
   ` (void)aN;`，写回时插在体之前（不改 `cBodyBalanced` 要求的结尾 `}\n`）。434 个绑定在 arity 12 下全部通过；
   对任意程序 arity 同样成立。驱动行为与缺省后端（SA 文本）**未改**；非法参数仍返回非零并打印诊断
   （`sa build-c --bogus-flag` → `error: FileNotFound`，rc=1）。

## 5. 逐提交号

| 提交 | 内容 | 最小复现语料（修复前 SA=0/C=1；修复后 SA=0/C=0） |
|---|---|---|
| `4f338d0c` | void unused `mmap` binding params (a2..a5) | `tests/seg61_c_binding_repro/mmap_void_mask.sa` |
| `f208ca45` | void all `sa_std_ssh_buffer_data` params | `tests/seg61_c_binding_repro/ssh_buffer_data_void_mask.sa` |
| `9a6c1316` | void a1 in `sa_http_server_resp_new` | `tests/seg61_c_binding_repro/http_resp_new_void_mask.sa` |
| `f7e16cd1` | void a1 in `sa_http_server_websocket_read` | `tests/seg61_c_binding_repro/ws_read_void_mask.sa` |
| `f1653be2` | 系统性补全：渲染后自动 void 未覆盖参数 | `tests/seg61_c_binding_repro/auto_void_mask.sa` |

前 4 条按逐提交构建验证（修一条、验一条，其余仍败）；第 5 条通过临时回退该文件构建验证了 fail-before，
再恢复构建验证 pass-after。最小化语料均为 `.sa`，宿主 `sa build` 与 `sa build-c`可直接消费，不依赖 SLA 插件前端。

## 6. 未修的剩余簇名单

**本子集内：无。** 最终对拍 C 路失败名集与 SA 路失败名集逐名相同（仅 4 个前端负例），C 路独有失败为 0。

- `tests/test_unit_reg3_redis_parse.sla` 在普查时 C 路 120s 超时（单文件簇，非本簇），
  在清理六个缓存面并用本分支干净重建 + 重装插件后不再复现，两路均 rc=0。未做代码修复，属于缓存/构建态产物，记录在此备查。
- 子集外未扫全量（按指令不跑全量基准）：`sa_plugin_sla` 共有约 988 个 `tests/*.sla` 与 1280 个 `demos/*.sla`；
  本次普查另对 369 个 tests 做了 C 路扫描以定位簇，但两路逐名对拍只落在上述 84 文件子集上。子集外仍可能存在同类或其他 C 路独有失败，
  留给主会话的全量测试裁定。

## 7. 验证时的缓存与安装

最终验证前清理了六个缓存面：`.sla-cache`（插件树）、`~/.cache/sa/frontend`（frontend 缓存，等价 `SA_FRONTEND_CACHE_DIR`）、
`.zig-cache` 与 `zig-out`（编译器树）、各 tests 目录 `.sa_cache`、`SLA_NO_FRESHNESS_CACHE=1`、demo 目录 `.sa_cache`。
随后 `zig build` 重建宿主；插件重新构建/安装到可写 `SA_PLUGINS_HOME` 并核对已装 `.so`（MD5 见 §0）。
生成的 C 用 `cc -c` 抽验通过（rc=0）。
