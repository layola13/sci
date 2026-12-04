# 51d — 超大函数响亮拒绝守卫（fn-size-guard）

分支：`fn-size-guard`，基线：`origin/main` `112842a63485b6613a872af4263cee49c1bfce5a`。独立 clone 于 `asm-exp-work/sci-fnsize`；未触碰 `sci-memext` 树，未触碰 SAB（封存中）。

## 1. 结论与告警（需主会话裁定）

默认三档按用户 2026-12-04 16:14 亲定固定为 **2000 info / 3000 warning / 5000 error**，未自行放宽。
普查在合法语料中发现 **26 个单函数超过 5000 条展开后指令**（最大 44030）。按 16:11 的口径「若有合法函数超 5000，把普查表先写进 RESULT 等主会话裁定，不许自行放宽」，本段不改默认值；这些函数在新守卫下会被拒绝，见 §7。

## 2. 计数口径与测量点

- **口径**：flattener 展开完成后的单函数指令数（不是源文件行数）。每个 `function_sigs` 项的跨度为 `[entry_inst_idx, next_entry_inst_idx)`，末函数延到 `instructions.len`，含自身的 `func_decl` 指令。宏（含 `EXPAND`）在 flattener `emitrange` 阶段已展开完毕。
- **测量点**：`src/flattener.zig` 的 `flattenFileWithContextAndPackages` 返回之后，`proof_elim` / 内容哈希 / referee 校验 / 任何后端发射之前。纯文本路径在 `src/cli/compile_core.zig:171` 与 `src/cli/check.zig:95`、fragment 路径在 `src/cli/encode.zig:104`；`.sab` 载入路径在 `compile_core.zig` 的 load/prune 之后。
- **共用实现**：`src/fn_size_guard.zig` 的 `measure()` 既供守卫也供普查工具 `fn_size_census.zig`，两者口径完全一致。
- **每文件总语句数**（追加维度）：`FlattenResult.instructions.len`，只测不设限，作为后续「全局宏展开预算」定数证据。

## 3. CLI 形态与留痕

- `--fn-size-info N`、`--fn-size-warn N`、`--fn-size-error N`（支持 `=` 形式），分别覆盖三档，默认 2000/3000/5000。
- 阈值必须为正整数且严格递增 `info < warn < error`；非法值立即拒绝，不回退默认：`SA-CLI-024`（缺值）、`SA-CLI-025`（非正整数）、`SA-CLI-026`（非单调递增）。
- 任一阈值非默认时，每次检查先在诊断流打 `fn-size-guard: effective thresholds info=.../warn=.../error=... (custom)`，且每条档位诊断都带生效三阈值；不做环境变量后门（已验证 `FN_SIZE_*` 环境变量无效）。
- info/warning 不中断编译，error 生成 `TrapReport`（`trap=FnSizeLimitExceeded`, code=1063, stable code SA-FLAT-008），含函数名、实际规模、上限、修复提示，rc 非 0。

## 4. 普查方法与覆盖

- 语料：sci `tests`、sci `sa_std`、sa_plugin_sla `tests`/`demos` 下全部 `.sa/.sla/.sal`。
- `.sla` 先用 `sa sla build` 生成 SA 文本（`SA_PLUGIN_DEV=1`, `SLA_NO_FRESHNESS_CACHE=1`），再与 `.sa` 一起送普查工具。
- 串行执行、逐块运行（每块 450 文件）、`ulimit -v 8000000` 地址空间护栏；无并行扫。
- 源文件 4211；`.sla` 成功生成 2200、生成失败 193；flatten 成功 3989、flatten 错误 29；共统计 220015 个函数。生成/展开失败的文件不计入峰值，但在 `census_summary.json` 中留痕。

完整机器可读数据：`experiments/asm_exp/fnsize/census_summary.json` 与 `/tmp/fnsize_census/census.jsonl`。

## 5. 最大 10 个单函数（展开后指令数）

| # | 规模 | 函数名 | 文件 |
|---:|---:|---|---|
| 1 | 44030 | `"deep_add_chain_sums_1000_terms"` | `gen:sa_plugin_sla/tests/test_unit_deep_add_chain.sla` |
| 2 | 30090 | `"sab lit format cache dedups repeated format calls"` | `gen:sa_plugin_sla/tests/test_unit_sab_lit_format_cache.sla` |
| 3 | 28004 | `sla____push_n` | `sci/tests/test_regression_def_buildexe_mem_push1000.sa` |
| 4 | 20896 | `"sa_std string splitn char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5 | 15253 | `"sa_std string split terminator char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6 | 13332 | `"sa_std string split and matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7 | 11868 | `"sa_std string prefix suffix char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8 | 10083 | `"sa_std net rust parity address macros"` | `sci/tests/unit_framework/std_net_addr_macro_surface.sa` |
| 9 | 9997 | `"sa_std string match indices char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 10 | 9978 | `"sa_std path rust parity macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |

## 6. 最大 10 个源文件/模块（宏展开后总指令数，只测不设限）

| # | 总指令 | 文件/模块 |
|---:|---:|---|
| 1 | 268378 | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2 | 53431 | `gen:sci/tests/redis_client_loopback.sla` |
| 3 | 46000 | `gen:sa_plugin_sla/tests/test_unit_deep_add_chain.sla` |
| 4 | 39319 | `gen:sci/tests/http_proxy_loopback.sla` |
| 5 | 36962 | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial.sla` |
| 6 | 36859 | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial_proxy.sla` |
| 7 | 32421 | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_live.sla` |
| 8 | 32060 | `gen:sa_plugin_sla/tests/test_unit_sab_lit_format_cache.sla` |
| 9 | 31105 | `gen:sci/tests/dns_wire_codec.sla` |
| 10 | 30835 | `gen:sci/tests/net_info.sla` |

## 7. 三档命中清单

### > 2000（info） — 113 个函数

| 规模 | 函数名 | 文件 |
|---:|---|---|
| 44030 | `"deep_add_chain_sums_1000_terms"` | `gen:sa_plugin_sla/tests/test_unit_deep_add_chain.sla` |
| 30090 | `"sab lit format cache dedups repeated format calls"` | `gen:sa_plugin_sla/tests/test_unit_sab_lit_format_cache.sla` |
| 28004 | `sla____push_n` | `sci/tests/test_regression_def_buildexe_mem_push1000.sa` |
| 20896 | `"sa_std string splitn char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 15253 | `"sa_std string split terminator char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 13332 | `"sa_std string split and matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 11868 | `"sa_std string prefix suffix char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 10083 | `"sa_std net rust parity address macros"` | `sci/tests/unit_framework/std_net_addr_macro_surface.sa` |
| 9997 | `"sa_std string match indices char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 9978 | `"sa_std path rust parity macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 9067 | `"sa_std string split needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8387 | `"sa_std string splitn aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8106 | `"sa_std string split once char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7441 | `"sa_std string split inclusive needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7018 | `"sa_std string char pattern aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6961 | `"sa_std char escape_default write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 6927 | `"sa_std string split inclusive char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6682 | `"sa_std char escape_debug write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 6056 | `"sa_std string trim matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5832 | `"reg1 dns records of type"` | `gen:sa_plugin_sla/tests/test_unit_reg1_dns_codec_a.sla` |
| 5734 | `"sa_std string ascii and split once macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5667 | `"sa_std vec convenience macros"` | `sci/tests/unit_framework/std_vec_macro_surface.sa` |
| 5378 | `"sa_std num narrow signed next_multiple_of macro surface"` | `sci/tests/unit_framework/std_num_narrow_signed_next_multiple_macro_surface.sa` |
| 5119 | `"decode mixed record types"` | `gen:sci/tests/dns_wire_codec.sla` |
| 5018 | `"sa_std char escape_unicode write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 5004 | `"sa_std string escape aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4936 | `"sa_std string split terminator needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4692 | `"sa_std string splitn count aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4666 | `"sa_std binary_heap into_iter_sorted comparison macro surface"` | `sci/tests/unit_framework/std_binary_heap_into_iter_sorted_comparison_macro_surface.sa` |
| 4597 | `"sa_std string buffer default add and from-char macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4594 | `"sa_std path try option-style query macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 4333 | `"sa_std string escape debug aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4174 | `"sa_std path query and ancestor macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 4006 | `"sa_std path hash_one macro surface"` | `sci/tests/unit_framework/std_path_hash_one_macro_surface.sa` |
| 3678 | `"sa_std num signed rust named parity macros"` | `sci/tests/unit_framework/std_num_macro_surface.sa` |
| 3587 | `"sa_std string replace_first_last char within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3573 | `"sa_std string match indices needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3530 | `"sa_std vec_deque iterator comparison macro surface"` | `sci/tests/unit_framework/std_vec_deque_iter_comparison_macro_surface.sa` |
| 3340 | `"sa_std string owned buffer utf8 and replace macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3143 | `"sa_std path PathBuf method alias macro surface"` | `sci/tests/unit_framework/std_path_buf_method_alias_macro_surface.sa` |
| 3097 | `"loopback CNAME and SRV and PTR"` | `gen:sci/tests/dns_client_loopback.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_tunnel.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_live.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial_proxy.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sci/tests/http_proxy_loopback.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sci/sa_std/http/client/http_proxy.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_tunnel.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_live.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial_proxy.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sci/tests/http_proxy_loopback.sla` |
| 3028 | `"sa_std string buffer from and extend chars macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3016 | `"sa_std binary_heap into_iter comparison macro surface"` | `sci/tests/unit_framework/std_binary_heap_into_iter_comparison_macro_surface.sa` |
| 2968 | `sla__url_relativize` | `gen:sa_plugin_sla/tests/test_unit_reg4_url_resolve.sla` |
| 2968 | `sla__url_relativize` | `gen:sci/sa_std/http/url.sla` |
| 2968 | `sla__url__url_relativize` | `gen:sa_plugin_sla/tests/test_unit_reg4_url_resolve.sla` |
| 2960 | `"sa_std string buffer utf16 endian lossy macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2908 | `"sa_std string convenience macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2845 | `"sa_std path PathBuf owned macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 2775 | `"decl sse retry lifecycle"` | `gen:sa_plugin_sla/tests/test_unit_decl_sse_state.sla` |
| 2696 | `"sa_std num narrow signed ilog macro surface"` | `sci/tests/unit_framework/std_num_narrow_signed_ilog_macro_surface.sa` |
| 2693 | `"sa_std string replace_range char within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2650 | `"sa_std primitive checked strict pow macro surface"` | `sci/tests/unit_framework/std_num_checked_strict_pow_macro_surface.sa` |
| 2642 | `sla__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_value_full.sla` |
| 2642 | `sla__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_session.sla` |
| 2642 | `sla__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_parse.sla` |
| 2642 | `sla__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_client.sla` |
| 2642 | `sla__redis_parse_value` | `gen:sci/tests/redis_client_loopback.sla` |
| 2642 | `sla__redis_parse_value` | `gen:sci/sa_std/db/query/redis.sla` |
| 2642 | `sla__redis__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_value_full.sla` |
| 2642 | `sla__redis__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_session.sla` |
| 2642 | `sla__redis__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_parse.sla` |
| 2642 | `sla__redis__redis_parse_value` | `gen:sa_plugin_sla/tests/test_unit_reg3_redis_client.sla` |
| 2642 | `sla__redis__redis_parse_value` | `gen:sci/tests/redis_client_loopback.sla` |
| 2622 | `"sa_std string replace char first last range aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2584 | `"sa_std string owned buffer unicode char macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2529 | `"sa_std vec into_iter comparison macro surface"` | `sci/tests/unit_framework/std_vec_into_iter_comparison_macro_surface.sa` |
| 2524 | `"sa_std string buffer try split aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2487 | `"sa_std num nonzero bit and byte macros"` | `sci/tests/unit_framework/std_num_macro_surface.sa` |
| 2483 | `"sa_std ascii escape_default macro"` | `sci/tests/unit_framework/std_ascii_macro_surface.sa` |
| 2452 | `sla__dns_decode_message` | `gen:sa_plugin_sla/tests/test_unit_decl_dns_readers.sla` |
| 2452 | `sla__dns_decode_message` | `gen:sa_plugin_sla/tests/test_unit_decl_dns_query.sla` |
| 2452 | `sla__dns_decode_message` | `gen:sci/tests/dns_wire_codec.sla` |
| 2452 | `sla__dns_decode_message` | `gen:sci/tests/dns_client_loopback.sla` |
| 2452 | `sla__dns_decode_message` | `gen:sci/sa_std/net/dns/dns.sla` |
| 2452 | `sla__dns__dns_decode_message` | `gen:sa_plugin_sla/tests/test_unit_decl_dns_readers.sla` |
| 2452 | `sla__dns__dns_decode_message` | `gen:sa_plugin_sla/tests/test_unit_decl_dns_query.sla` |
| 2452 | `sla__dns__dns_decode_message` | `gen:sci/tests/dns_wire_codec.sla` |
| 2452 | `sla__dns__dns_decode_message` | `gen:sci/tests/dns_client_loopback.sla` |
| 2446 | `"decl sse process line field case and event type"` | `gen:sa_plugin_sla/tests/test_unit_decl_sse_core.sla` |
| 2436 | `"sa_std string chars bare alias macro surface"` | `sci/tests/unit_framework/std_string_chars_bare_alias_macro_surface.sa` |
| 2404 | `"sa_std string buffer from_utf16 lossy macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2378 | `"sa_std nonzero checked and saturating pow macro surface"` | `sci/tests/unit_framework/std_num_nonzero_pow_macro_surface.sa` |
| 2373 | `"sa_std array into_iter comparison macro surface"` | `sci/tests/unit_framework/std_array_into_iter_comparison_macro_surface.sa` |
| 2346 | `"full smtp session against stub"` | `gen:sci/tests/smtp_client_loopback.sla` |
| 2331 | `"sa_std string splice within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2320 | `"sa_std string split ascii whitespace aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2311 | `"sa_std narrow unsigned primitive bit position macro surface"` | `sci/tests/unit_framework/std_num_narrow_bit_position_macro_surface.sa` |
| 2267 | `"sa_std string buffer utf16 endian byte macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2185 | `"sa_std slice mutation and search macros"` | `sci/tests/unit_framework/std_slice_vec_macro_surface.sa` |
| 2183 | `"sa_std string trim matches aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2178 | `"sa_std string insert_n within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2175 | `"sa_std binary_heap into_iter_sorted fold aggregate macro surface"` | `sci/tests/unit_framework/std_binary_heap_into_iter_sorted_fold_aggregate_macro_surface.sa` |
| 2153 | `"decl sse dispatch clears type and accumulates data"` | `gen:sa_plugin_sla/tests/test_unit_decl_sse_core.sla` |
| 2151 | `"multi exec and discard"` | `gen:sci/tests/redis_client_loopback.sla` |
| 2136 | `"sa_std string extend_from_within_n within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 2107 | `"sa_std primitive checked and strict euclidean div rem macro surface"` | `sci/tests/unit_framework/std_num_checked_strict_euclid_macro_surface.sa` |
| 2098 | `"sa_std num u64 primitive macros"` | `sci/tests/unit_framework/std_num_macro_surface.sa` |
| 2097 | `"bit reader round trip cross order align bool"` | `gen:sci/tests/bitpack_ops.sla` |
| 2075 | `"decl sse id lifecycle"` | `gen:sa_plugin_sla/tests/test_unit_decl_sse_state.sla` |
| 2049 | `"sa_std rust parity checked view macros"` | `sci/tests/unit_framework/std_slice_vec_macro_surface.sa` |
| 2013 | `"sa_std string replace_first_last within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |

### > 3000（warning） — 54 个函数

| 规模 | 函数名 | 文件 |
|---:|---|---|
| 44030 | `"deep_add_chain_sums_1000_terms"` | `gen:sa_plugin_sla/tests/test_unit_deep_add_chain.sla` |
| 30090 | `"sab lit format cache dedups repeated format calls"` | `gen:sa_plugin_sla/tests/test_unit_sab_lit_format_cache.sla` |
| 28004 | `sla____push_n` | `sci/tests/test_regression_def_buildexe_mem_push1000.sa` |
| 20896 | `"sa_std string splitn char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 15253 | `"sa_std string split terminator char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 13332 | `"sa_std string split and matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 11868 | `"sa_std string prefix suffix char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 10083 | `"sa_std net rust parity address macros"` | `sci/tests/unit_framework/std_net_addr_macro_surface.sa` |
| 9997 | `"sa_std string match indices char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 9978 | `"sa_std path rust parity macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 9067 | `"sa_std string split needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8387 | `"sa_std string splitn aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8106 | `"sa_std string split once char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7441 | `"sa_std string split inclusive needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7018 | `"sa_std string char pattern aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6961 | `"sa_std char escape_default write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 6927 | `"sa_std string split inclusive char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6682 | `"sa_std char escape_debug write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 6056 | `"sa_std string trim matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5832 | `"reg1 dns records of type"` | `gen:sa_plugin_sla/tests/test_unit_reg1_dns_codec_a.sla` |
| 5734 | `"sa_std string ascii and split once macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5667 | `"sa_std vec convenience macros"` | `sci/tests/unit_framework/std_vec_macro_surface.sa` |
| 5378 | `"sa_std num narrow signed next_multiple_of macro surface"` | `sci/tests/unit_framework/std_num_narrow_signed_next_multiple_macro_surface.sa` |
| 5119 | `"decode mixed record types"` | `gen:sci/tests/dns_wire_codec.sla` |
| 5018 | `"sa_std char escape_unicode write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 5004 | `"sa_std string escape aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4936 | `"sa_std string split terminator needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4692 | `"sa_std string splitn count aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4666 | `"sa_std binary_heap into_iter_sorted comparison macro surface"` | `sci/tests/unit_framework/std_binary_heap_into_iter_sorted_comparison_macro_surface.sa` |
| 4597 | `"sa_std string buffer default add and from-char macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4594 | `"sa_std path try option-style query macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 4333 | `"sa_std string escape debug aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 4174 | `"sa_std path query and ancestor macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 4006 | `"sa_std path hash_one macro surface"` | `sci/tests/unit_framework/std_path_hash_one_macro_surface.sa` |
| 3678 | `"sa_std num signed rust named parity macros"` | `sci/tests/unit_framework/std_num_macro_surface.sa` |
| 3587 | `"sa_std string replace_first_last char within capacity aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3573 | `"sa_std string match indices needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3530 | `"sa_std vec_deque iterator comparison macro surface"` | `sci/tests/unit_framework/std_vec_deque_iter_comparison_macro_surface.sa` |
| 3340 | `"sa_std string owned buffer utf8 and replace macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3143 | `"sa_std path PathBuf method alias macro surface"` | `sci/tests/unit_framework/std_path_buf_method_alias_macro_surface.sa` |
| 3097 | `"loopback CNAME and SRV and PTR"` | `gen:sci/tests/dns_client_loopback.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_tunnel.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_live.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial_proxy.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sci/tests/http_proxy_loopback.sla` |
| 3089 | `sla__http_proxy_tunnel_socks5` | `gen:sci/sa_std/http/client/http_proxy.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_tunnel.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_live.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial_proxy.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sa_plugin_sla/tests/test_unit_decl_http_proxy_dial.sla` |
| 3089 | `sla__http_proxy__http_proxy_tunnel_socks5` | `gen:sci/tests/http_proxy_loopback.sla` |
| 3028 | `"sa_std string buffer from and extend chars macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 3016 | `"sa_std binary_heap into_iter comparison macro surface"` | `sci/tests/unit_framework/std_binary_heap_into_iter_comparison_macro_surface.sa` |

### > 5000（error） — 26 个函数

| 规模 | 函数名 | 文件 |
|---:|---|---|
| 44030 | `"deep_add_chain_sums_1000_terms"` | `gen:sa_plugin_sla/tests/test_unit_deep_add_chain.sla` |
| 30090 | `"sab lit format cache dedups repeated format calls"` | `gen:sa_plugin_sla/tests/test_unit_sab_lit_format_cache.sla` |
| 28004 | `sla____push_n` | `sci/tests/test_regression_def_buildexe_mem_push1000.sa` |
| 20896 | `"sa_std string splitn char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 15253 | `"sa_std string split terminator char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 13332 | `"sa_std string split and matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 11868 | `"sa_std string prefix suffix char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 10083 | `"sa_std net rust parity address macros"` | `sci/tests/unit_framework/std_net_addr_macro_surface.sa` |
| 9997 | `"sa_std string match indices char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 9978 | `"sa_std path rust parity macros"` | `sci/tests/unit_framework/std_path_macro_surface.sa` |
| 9067 | `"sa_std string split needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8387 | `"sa_std string splitn aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 8106 | `"sa_std string split once char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7441 | `"sa_std string split inclusive needle aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 7018 | `"sa_std string char pattern aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6961 | `"sa_std char escape_default write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 6927 | `"sa_std string split inclusive char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 6682 | `"sa_std char escape_debug write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 6056 | `"sa_std string trim matches char aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5832 | `"reg1 dns records of type"` | `gen:sa_plugin_sla/tests/test_unit_reg1_dns_codec_a.sla` |
| 5734 | `"sa_std string ascii and split once macros"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |
| 5667 | `"sa_std vec convenience macros"` | `sci/tests/unit_framework/std_vec_macro_surface.sa` |
| 5378 | `"sa_std num narrow signed next_multiple_of macro surface"` | `sci/tests/unit_framework/std_num_narrow_signed_next_multiple_macro_surface.sa` |
| 5119 | `"decode mixed record types"` | `gen:sci/tests/dns_wire_codec.sla` |
| 5018 | `"sa_std char escape_unicode write macro"` | `sci/tests/unit_framework/std_char_macro_surface.sa` |
| 5004 | `"sa_std string escape aliases"` | `sci/tests/unit_framework/std_string_macro_surface.sa` |

## 8. 验收记录

1. minim 成对（`experiments/asm_exp/fnsize/accept_fn_size_guard.sh`，9/9 PASS）：pre-guard 二进制接受 5104 指令函数（rc 0）；新二进制 2104 info 编过、3104 warning 编过、5104 拒绝且诊断含 `fnsize_huge`/5104/5000/修复提示；自定义 10/50/100 下 154 指令被拒且打出生效阈值；三种非法阈值规格均 rc 非 0；环境变量不能绕过。
2. 金丝雀：`PATH=/tools/zig:$PATH zig build core asm-backend-test` rc 0（全绿）。
3. 单测名集：改前/改后 `zig build test` 失败名对照，改前 5 个失败名、改后 6 个；唯一新增名 `sa_std process group signal macros` 为运行时进程信号偶发失败（panic 10206），两版二进制对该用例 `--compile-only` 均通过，非守卫引入。项目名：`/tmp/fnsize_baseline_test.log` vs `/tmp/fnsize_after_test.log`。
4. 回归测试与工具：`experiments/asm_exp/fnsize/`（生成器、minim、验收脚本、普查脚本与结果）、`fn_size_census.zig`、`build/steps_fnsize.zig` 一并提交。

## 9. 已知冲突 / 待主会话裁定

默认 5000 error 会拒绝上述 26 个现有合法函数。实测 `zig build test` 中 macro-surface 用例 runner 因这些拒绝而大面积跳过（改后 `macro surface files ... files=2`，改前 `files=632`），虽然失败名集未增加，但测试覆盖显著下降。按用户「不许自行放宽 / 不许降级绕行」要求，本段不修改默认值、不给测试 runner 开后门；请主会话裁定是调整这些语料函数、还是另设阈值/白名单机制。

## 10. 避让记录

开工前查 beacon relay：G31 全量进程 16:31 起（PID 2179917），16:36 时其 `sa build-exe` 已退、`esa-check` CPU 0%，load ~2，无 HEAVY-RUN.lock；本段全程串行/分块，无并行发射器扫描。
## 11. 提交与推送记录

- 本地提交：`2bee00383460ba0ce6e2f1954207a852d814e857`（分支 `fn-size-guard`，基线 `112842a6`）。
- 推送目标：`/media/vdb/sa_all/sci` 的 `refs/heads/fn-size-guard`，已验证远端 HEAD = `2bee0038`。该树 `.git/objects` 扇出目录 root 拥有，按既定绕行：本地 `git pack-objects --revs --stdout --no-thin` 生成 pack → 远端 `git index-pack --stdin` → 正常 push 仅更新 ref。
- GitHub `origin`（`https://github.com/layola13/sci.git`）推送失败：`could not read Username for 'https://github.com'`，本会话无凭据；未做任何绕过或重试。

## 12. 51d2 后续衔接（默认 error 5000 → 10000）

用户 2026-12-04 17:47 裁定 / 主会话执行：默认 error 档由 5000 放宽到 10000（info 2000 / warning 3000 不变），以消除本 RESULT §7 中 26 个合法超 5000 函数里的 18 个。上面 §1/§5/§7/§9 是 5000 档当时的历史记录，保留不动；51d2 的改动清单、minim 9/9、名集零新增对照，以及剩余 8 个超 10000 函数的逐名定性/处置建议见同目录 `RESULT-FNSIZE-GUARD-10K.md`（§8）。本段未给测试 runner 开后门、未引入白名单豁免机制。
