# RESULT — family-1 HOST 多文件链接验证

## 结论

`src_package_value` 的 27 个 HOST 入口（9 个 pkg demo × c/rosetta/js 三个后端）是 **demo 自身的跨文件符号**（定义在同 demo 的 `src/index.sa`、`src/helpers/index.sa` 等），不是宿主符号。

单文件链接模型只把 `main.sa` 发射成一个对象，未内联其 `@import` 链，因此这些符号在 ld 阶段 undefined —— 属扫描模型的假象。

把每个 demo 的 `@import` 链递归内联成一个 SA 文本后，走完全相同的 asm-only emit → as → ld → run 链路，18 个源码完整的文件（c/rosetta 两后端）全部通过。

另 9 个 `demos/js/` 文件是**源码本身不完整**：它们的 `main.sa` import 了不存在的 `src/index.sa`（js 后端 demo 只有 `main.mjs`），`sa build-exe` 同样报 `PackageNotResolved`，与 asm 后端无关，不计为缺陷。

未往 `libsa_std_asm.a` 添加任何假实现，未改源码语义；这些 HOST 无需也不能通过往标准库加符号来收。

## 统计

| 判定 | 数量 |
| --- | ---: |
| PASS | 18 |
| INCOMPLETE_SOURCE | 9 |
| STILL_HOST | 0 |
| GAP | 0 |
| GAP_ASM | 0 |
| GAP_LD | 0 |

## 逐文件

| 文件 | 判定 | 耗时(ms) | rc | stdout | 证据 |
| --- | --- | ---: | ---: | --- | --- |
| demos/c/208_pkg_dev_dependencies/main.sa | PASS | 80.556 | 0 | 208
 | - |
| demos/c/209_pkg_build_dependencies/main.sa | PASS | 71.589 | 0 | 209
 | - |
| demos/c/212_pkg_feature_flags/main.sa | PASS | 58.444 | 0 | 212
 | - |
| demos/c/213_pkg_default_features/main.sa | PASS | 61.275 | 0 | 213
 | - |
| demos/c/214_pkg_target_specific_deps/main.sa | PASS | 59.179 | 0 | 214
 | - |
| demos/c/215_pkg_patch_override/main.sa | PASS | 61.229 | 0 | 215
 | - |
| demos/c/216_pkg_profile_release/main.sa | PASS | 60.147 | 0 | 216
 | - |
| demos/c/217_pkg_profile_debug/main.sa | PASS | 57.314 | 0 | 217
 | - |
| demos/c/218_pkg_metadata_custom/main.sa | PASS | 74.975 | 0 | 218
 | - |
| demos/js/208_pkg_dev_dependencies/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/209_pkg_build_dependencies/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/212_pkg_feature_flags/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/213_pkg_default_features/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/214_pkg_target_specific_deps/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/215_pkg_patch_override/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/216_pkg_profile_release/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/217_pkg_profile_debug/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/js/218_pkg_metadata_custom/main.sa | INCOMPLETE_SOURCE | 0.000 | - | - | @import target missing; sa build-exe also fails (PackageNotResolved) |
| demos/rosetta/208_pkg_dev_dependencies/main.sa | PASS | 56.770 | 0 | 208
 | - |
| demos/rosetta/209_pkg_build_dependencies/main.sa | PASS | 69.104 | 0 | 209
 | - |
| demos/rosetta/212_pkg_feature_flags/main.sa | PASS | 68.663 | 0 | 212
 | - |
| demos/rosetta/213_pkg_default_features/main.sa | PASS | 59.703 | 0 | 213
 | - |
| demos/rosetta/214_pkg_target_specific_deps/main.sa | PASS | 50.158 | 0 | 214
 | - |
| demos/rosetta/215_pkg_patch_override/main.sa | PASS | 55.591 | 0 | 215
 | - |
| demos/rosetta/216_pkg_profile_release/main.sa | PASS | 66.693 | 0 | 216
 | - |
| demos/rosetta/217_pkg_profile_debug/main.sa | PASS | 64.596 | 0 | 217
 | - |
| demos/rosetta/218_pkg_metadata_custom/main.sa | PASS | 67.510 | 0 | 218
 | - |
