# ASM 队列 38b 段：js demo 支撑文件补齐（丑小鸭分类段的执行半段）

分支 `asm-host`，基点 `3b373802`（`RESULT-ASM-FULLOUT.md` 之后）。

## 0. 前置卫生与边界

- 拷贝前 `git status --short` 为空（树干净），分支 `asm-host`。
- 改动范围仅 `demos/js/` 下这 55 个 demo 目录新增支撑文件；未修改任何既有文件。
- 未改 `@import` 指向兄弟目录，未改源码语义，未改发射器/链接脚本。
- 全程按 36 段（`RESULT-ASM-HOST.md` §7）口径，未扩大拷贝范围：本段只补 `main.sa` 的**直接** `@import` 目标。

## 1. 缺失目标清单与核对结果

从 `RESULT-ASM-HOST.md` §7 取 55 行 `INCOMPLETE_SOURCE`，其 `missing @import` 合计 **60 个目标**
（55 项各 1 个；`220_pkg_lib_dynamic` 2 个；`228_mod_iface_separation`、`229_mod_layout_injection` 各 3 个）。

核对：60/60 个目标在 `demos/c/<demo>/` 与 `demos/rosetta/<demo>/` 同名相对路径下**均存在**，
两处 `sha256` **全部一致**；无不一致项，未触发停项，无“只在一侧存在”的项。
源取 `demos/c/<demo>/<rel>`（已与 rosetta 等价件核过），保持相对路径与文件名复制到 `demos/js/<demo>/<rel>`。

## 2. 拷贝清单（60 项）

| # | 原行号 | 目标路径（js） | 源路径（c） | rosetta 等价件 | sha256 | 结果 |
| ---: | ---: | --- | --- | --- | --- | --- |
| 1 | 329 | `demos/js/201_pkg_manifest_basic/src/entry.sa` | `demos/c/201_pkg_manifest_basic/src/entry.sa` | `demos/rosetta/201_pkg_manifest_basic/src/entry.sa` | `c514310ae83d1735c9d33be8ee98fa6741f8411f23436e4fd90c253b79a8b33e` | 已复制并回读校验 |
| 2 | 330 | `demos/js/202_pkg_dependencies_local/src/lib.sa` | `demos/c/202_pkg_dependencies_local/src/lib.sa` | `demos/rosetta/202_pkg_dependencies_local/src/lib.sa` | `ced1157fe864834707bcca89931336d2177c68b456bd335b23cbaf2807e103fe` | 已复制并回读校验 |
| 3 | 331 | `demos/js/203_pkg_dependencies_git/src/lib.sa` | `demos/c/203_pkg_dependencies_git/src/lib.sa` | `demos/rosetta/203_pkg_dependencies_git/src/lib.sa` | `94532e5e4f1e039eb3054437143eceddd899c1b5cbe4872378bd23df540456d4` | 已复制并回读校验 |
| 4 | 332 | `demos/js/204_pkg_dependencies_registry/src/lib.sa` | `demos/c/204_pkg_dependencies_registry/src/lib.sa` | `demos/rosetta/204_pkg_dependencies_registry/src/lib.sa` | `9eb27772717250ba80f70e9d4b3d434733689a41370bda84b220b0d8ff3a61bc` | 已复制并回读校验 |
| 5 | 333 | `demos/js/206_pkg_version_resolution/resolver/index.sa` | `demos/c/206_pkg_version_resolution/resolver/index.sa` | `demos/rosetta/206_pkg_version_resolution/resolver/index.sa` | `f6d4e812e5ae3b5e41c81214d67677ee8d2637c9e9cb3a855e5af2c53e688d71` | 已复制并回读校验 |
| 6 | 334 | `demos/js/208_pkg_dev_dependencies/src/index.sa` | `demos/c/208_pkg_dev_dependencies/src/index.sa` | `demos/rosetta/208_pkg_dev_dependencies/src/index.sa` | `fcae340b4b1ba6ba2a8a94513f4d6ff226d62b61904d3d081a11f2becd0a1fe8` | 已复制并回读校验 |
| 7 | 335 | `demos/js/209_pkg_build_dependencies/src/index.sa` | `demos/c/209_pkg_build_dependencies/src/index.sa` | `demos/rosetta/209_pkg_build_dependencies/src/index.sa` | `3b8cb526e00cf0f6f410b0300a34b3cd41863371f2cf8c7744d294fffb932a5e` | 已复制并回读校验 |
| 8 | 336 | `demos/js/210_pkg_workspace_root/workspace/index.sa` | `demos/c/210_pkg_workspace_root/workspace/index.sa` | `demos/rosetta/210_pkg_workspace_root/workspace/index.sa` | `a5b54945d965a8dffb2eae6a6aa0461654b27147c37e03bd24a6950c51ee26a4` | 已复制并回读校验 |
| 9 | 337 | `demos/js/211_pkg_workspace_inheritance/workspace/index.sa` | `demos/c/211_pkg_workspace_inheritance/workspace/index.sa` | `demos/rosetta/211_pkg_workspace_inheritance/workspace/index.sa` | `5c59984605268ec70520d256bfd5153991a5ad8d3766fa02ccc2300cbd313be1` | 已复制并回读校验 |
| 10 | 338 | `demos/js/212_pkg_feature_flags/src/index.sa` | `demos/c/212_pkg_feature_flags/src/index.sa` | `demos/rosetta/212_pkg_feature_flags/src/index.sa` | `77c016af0eb1ef3d457c09dd72b0596f6f861a0ccb9db0f9a451b3883d8a540a` | 已复制并回读校验 |
| 11 | 339 | `demos/js/213_pkg_default_features/src/index.sa` | `demos/c/213_pkg_default_features/src/index.sa` | `demos/rosetta/213_pkg_default_features/src/index.sa` | `4b3bf3655c76a9174937aa468676973a979bfcd8190dce125c215d74bdd2fb7f` | 已复制并回读校验 |
| 12 | 340 | `demos/js/214_pkg_target_specific_deps/src/index.sa` | `demos/c/214_pkg_target_specific_deps/src/index.sa` | `demos/rosetta/214_pkg_target_specific_deps/src/index.sa` | `7f04101394859a8c26c0246d16b2c345caf97b11e534fda3100b9faf176935c9` | 已复制并回读校验 |
| 13 | 341 | `demos/js/215_pkg_patch_override/src/index.sa` | `demos/c/215_pkg_patch_override/src/index.sa` | `demos/rosetta/215_pkg_patch_override/src/index.sa` | `4d516010f28b095e8bb410e80a014f283e458df3eef8dd9fe9ca50801ff3d075` | 已复制并回读校验 |
| 14 | 342 | `demos/js/216_pkg_profile_release/src/index.sa` | `demos/c/216_pkg_profile_release/src/index.sa` | `demos/rosetta/216_pkg_profile_release/src/index.sa` | `03e7b10d3cccecc8a266c0abf4c2e7a3fd19523a982edfde8036584d9ee4fcff` | 已复制并回读校验 |
| 15 | 343 | `demos/js/217_pkg_profile_debug/src/index.sa` | `demos/c/217_pkg_profile_debug/src/index.sa` | `demos/rosetta/217_pkg_profile_debug/src/index.sa` | `589774f7b9e221cd88bce0bf3e1df1fbdb9ab8b28470770c839fb7423011a1d4` | 已复制并回读校验 |
| 16 | 344 | `demos/js/218_pkg_metadata_custom/src/index.sa` | `demos/c/218_pkg_metadata_custom/src/index.sa` | `demos/rosetta/218_pkg_metadata_custom/src/index.sa` | `42fa8e95b438a1e25dde5429293224ce6881224bd545b6417a8307e27c304b71` | 已复制并回读校验 |
| 17 | 345 | `demos/js/219_pkg_bin_multiple/bin/index.sa` | `demos/c/219_pkg_bin_multiple/bin/index.sa` | `demos/rosetta/219_pkg_bin_multiple/bin/index.sa` | `3f2fdfa01acd914f60d96ea4f5916a175c5aab8cb68d56d49d5d489dd88afb40` | 已复制并回读校验 |
| 18 | 346 | `demos/js/220_pkg_lib_dynamic/host/index.sa` | `demos/c/220_pkg_lib_dynamic/host/index.sa` | `demos/rosetta/220_pkg_lib_dynamic/host/index.sa` | `fb24869c77012d92aead15a65d441bdb773c8fece03f8d6fd1e8c45bd4ed678c` | 已复制并回读校验 |
| 19 | 346 | `demos/js/220_pkg_lib_dynamic/lib/index.sa` | `demos/c/220_pkg_lib_dynamic/lib/index.sa` | `demos/rosetta/220_pkg_lib_dynamic/lib/index.sa` | `86d29c53df5b2c7ee7278bb6f417d33135f6a757be6e37f5720b79f76abafbba` | 已复制并回读校验 |
| 20 | 347 | `demos/js/221_mod_relative_import/helper.sa` | `demos/c/221_mod_relative_import/helper.sa` | `demos/rosetta/221_mod_relative_import/helper.sa` | `f2853425232c08a37d7884d31b4ceb6025c67a8180b5849de0533947b7ee2d0e` | 已复制并回读校验 |
| 21 | 348 | `demos/js/222_mod_absolute_import/shared/root/index.sa` | `demos/c/222_mod_absolute_import/shared/root/index.sa` | `demos/rosetta/222_mod_absolute_import/shared/root/index.sa` | `0fd18943ba3854084cdeb6c40ffc3d4fd11c49beb4d925db2d8525a5ccb6d4fc` | 已复制并回读校验 |
| 22 | 349 | `demos/js/223_mod_visibility_private/public/index.sa` | `demos/c/223_mod_visibility_private/public/index.sa` | `demos/rosetta/223_mod_visibility_private/public/index.sa` | `415694e5074e70b5857a63171654102a5df6070f8d2324c4c3e7918c43127c22` | 已复制并回读校验 |
| 23 | 350 | `demos/js/224_mod_reexport_pub_use/bridge/index.sa` | `demos/c/224_mod_reexport_pub_use/bridge/index.sa` | `demos/rosetta/224_mod_reexport_pub_use/bridge/index.sa` | `08962ce387569398f909128649079df7c10ff6f42e305de8d0c06778ef113296` | 已复制并回读校验 |
| 24 | 351 | `demos/js/225_mod_namespace_prefix/ns/prefix/index.sa` | `demos/c/225_mod_namespace_prefix/ns/prefix/index.sa` | `demos/rosetta/225_mod_namespace_prefix/ns/prefix/index.sa` | `e462d934a21d6dfcf69c60d513bf14c103de9c01e5bbf503e2882d609625ab37` | 已复制并回读校验 |
| 25 | 352 | `demos/js/228_mod_iface_separation/api/contract.sai` | `demos/c/228_mod_iface_separation/api/contract.sai` | `demos/rosetta/228_mod_iface_separation/api/contract.sai` | `35606559569a0dcc47b26d572d037fdce7226f5b46483721cf1cd936d4bf0c44` | 已复制并回读校验 |
| 26 | 352 | `demos/js/228_mod_iface_separation/layout/contract.sal` | `demos/c/228_mod_iface_separation/layout/contract.sal` | `demos/rosetta/228_mod_iface_separation/layout/contract.sal` | `08353e74976653fddf669296b202a81e4791c9653110ffd379835c717d9e5a35` | 已复制并回读校验 |
| 27 | 352 | `demos/js/228_mod_iface_separation/impl/contract.sa` | `demos/c/228_mod_iface_separation/impl/contract.sa` | `demos/rosetta/228_mod_iface_separation/impl/contract.sa` | `9aba7586d68baf42e07e374a06844e632c4e0039721a23e9497a7a5ae3367204` | 已复制并回读校验 |
| 28 | 353 | `demos/js/229_mod_layout_injection/api/record.sai` | `demos/c/229_mod_layout_injection/api/record.sai` | `demos/rosetta/229_mod_layout_injection/api/record.sai` | `9439f7af05496e21f40e575b72a8ecfdaa4d7b580ccc6ddeff19dfdf94431212` | 已复制并回读校验 |
| 29 | 353 | `demos/js/229_mod_layout_injection/layout/record.sal` | `demos/c/229_mod_layout_injection/layout/record.sal` | `demos/rosetta/229_mod_layout_injection/layout/record.sal` | `4ddd0c28ac227a8f2e628a3ffa62ff23cdd453479efaad03b48c4dfe4852ccb1` | 已复制并回读校验 |
| 30 | 353 | `demos/js/229_mod_layout_injection/bridge/record.sa` | `demos/c/229_mod_layout_injection/bridge/record.sa` | `demos/rosetta/229_mod_layout_injection/bridge/record.sa` | `5b9e7ede59230c5178cc4141814200db2b286919ff42acaa0793e7378821e4b0` | 已复制并回读校验 |
| 31 | 354 | `demos/js/230_mod_std_prelude/prelude/index.sa` | `demos/c/230_mod_std_prelude/prelude/index.sa` | `demos/rosetta/230_mod_std_prelude/prelude/index.sa` | `c07974ee98257af71710163174ec1101c1737eb3a68078d10a2e562a03eff5d7` | 已复制并回读校验 |
| 32 | 355 | `demos/js/231_mod_directory_module/module/index.sa` | `demos/c/231_mod_directory_module/module/index.sa` | `demos/rosetta/231_mod_directory_module/module/index.sa` | `2d3879c2bf8ea2aa3513ef79b2e34ec580c256b26f2bf979aa52e76328389944` | 已复制并回读校验 |
| 33 | 356 | `demos/js/232_mod_conditional_import/profiles/index.sa` | `demos/c/232_mod_conditional_import/profiles/index.sa` | `demos/rosetta/232_mod_conditional_import/profiles/index.sa` | `aa0b5e57acc282b00c858bbdc2ad39814c311b26a9d58351e9eac3e5645555ac` | 已复制并回读校验 |
| 34 | 357 | `demos/js/233_mod_alias_import/alias/index.sa` | `demos/c/233_mod_alias_import/alias/index.sa` | `demos/rosetta/233_mod_alias_import/alias/index.sa` | `d57835a22353f7e4abd342ce12ebc1a043543e0432dfdf65777fd731a8a7b22a` | 已复制并回读校验 |
| 35 | 358 | `demos/js/234_mod_unused_import_lint/lint/index.sa` | `demos/c/234_mod_unused_import_lint/lint/index.sa` | `demos/rosetta/234_mod_unused_import_lint/lint/index.sa` | `43b9b7cd4b89f461ec1156df13df3d502460ae6c41947d8af50aa678fc924f1a` | 已复制并回读校验 |
| 36 | 359 | `demos/js/235_mod_transitive_dependency/dep/index.sa` | `demos/c/235_mod_transitive_dependency/dep/index.sa` | `demos/rosetta/235_mod_transitive_dependency/dep/index.sa` | `cec411d30bd4487cf75e2c4f2fe104182b7948a0f4d89a99ce4ff5a9ba5848be` | 已复制并回读校验 |
| 37 | 360 | `demos/js/236_mod_extern_block_grouping/ffi/group/index.sa` | `demos/c/236_mod_extern_block_grouping/ffi/group/index.sa` | `demos/rosetta/236_mod_extern_block_grouping/ffi/group/index.sa` | `873983ac98d3edc16829693c43210b02203b2e00e83c78e30fecb8392eb7825f` | 已复制并回读校验 |
| 38 | 361 | `demos/js/237_mod_inline_submodule/submodule/index.sa` | `demos/c/237_mod_inline_submodule/submodule/index.sa` | `demos/rosetta/237_mod_inline_submodule/submodule/index.sa` | `0977371d9f51edfadb68298f9d5e15097014d1f2cd356b46cac0604d9017d4b5` | 已复制并回读校验 |
| 39 | 362 | `demos/js/238_mod_path_resolution_order/paths/index.sa` | `demos/c/238_mod_path_resolution_order/paths/index.sa` | `demos/rosetta/238_mod_path_resolution_order/paths/index.sa` | `642e304f96a95ddbf74de2d6de8efc1af29dca418fa7b20d74e0157c2b5faeeb` | 已复制并回读校验 |
| 40 | 363 | `demos/js/239_mod_version_suffix_isolation/versions/index.sa` | `demos/c/239_mod_version_suffix_isolation/versions/index.sa` | `demos/rosetta/239_mod_version_suffix_isolation/versions/index.sa` | `3f46d60a039a7ba6821fb87e1cf928fc5ee16ea7aa222264ca990365d9324fc6` | 已复制并回读校验 |
| 41 | 364 | `demos/js/240_mod_entry_point_override/entry/index.sa` | `demos/c/240_mod_entry_point_override/entry/index.sa` | `demos/rosetta/240_mod_entry_point_override/entry/index.sa` | `8b2de5fc07a3f4ea219a653f6c2f63634784a3a69140982d651508b59d3b6b1c` | 已复制并回读校验 |
| 42 | 365 | `demos/js/241_contract_layout_stability/consumer/point_consumer.sa` | `demos/c/241_contract_layout_stability/consumer/point_consumer.sa` | `demos/rosetta/241_contract_layout_stability/consumer/point_consumer.sa` | `46b35cdcb9ddceb1f6c322f08754e0e735990070d92ad9d41e93c927f6c0e461` | 已复制并回读校验 |
| 43 | 366 | `demos/js/242_contract_opaque_struct/consumer/opaque_consumer.sa` | `demos/c/242_contract_opaque_struct/consumer/opaque_consumer.sa` | `demos/rosetta/242_contract_opaque_struct/consumer/opaque_consumer.sa` | `364a913e2ae85a3b09bef8a7c8b20737103f490668b33926f7f7c6232ff658d7` | 已复制并回读校验 |
| 44 | 367 | `demos/js/244_contract_vtable_export/consumer/vtable_consumer.sa` | `demos/c/244_contract_vtable_export/consumer/vtable_consumer.sa` | `demos/rosetta/244_contract_vtable_export/consumer/vtable_consumer.sa` | `f554617ecda6446c05f75ac420fee2f3c2e477228626bebdb2bdb8b26ca35e8e` | 已复制并回读校验 |
| 45 | 368 | `demos/js/245_contract_generic_monomorph_share/consumer/generic_consumer.sa` | `demos/c/245_contract_generic_monomorph_share/consumer/generic_consumer.sa` | `demos/rosetta/245_contract_generic_monomorph_share/consumer/generic_consumer.sa` | `a2ffb78df556a15cfb8de07a557296e906001ebc09b9923f91fabb8e293e8ff4` | 已复制并回读校验 |
| 46 | 369 | `demos/js/246_contract_semver_minor_update/consumer/minor_consumer.sa` | `demos/c/246_contract_semver_minor_update/consumer/minor_consumer.sa` | `demos/rosetta/246_contract_semver_minor_update/consumer/minor_consumer.sa` | `560c11d7fda009e15e790e8de4d8e8d890c40d172c865478808f23a8ace1ed94` | 已复制并回读校验 |
| 47 | 370 | `demos/js/247_contract_semver_major_break/consumer/major_consumer.sa` | `demos/c/247_contract_semver_major_break/consumer/major_consumer.sa` | `demos/rosetta/247_contract_semver_major_break/consumer/major_consumer.sa` | `3d7da2a8f4354ad5087c62ba01fe1883a0d9fb0d0865f5cf79fe2f8e2c4ebb21` | 已复制并回读校验 |
| 48 | 371 | `demos/js/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa` | `demos/c/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa` | `demos/rosetta/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa` | `5fcfd78654c0237fec5278f071e6f8fba7f1f7b0acc40959c5ddac4efa00e727` | 已复制并回读校验 |
| 49 | 372 | `demos/js/249_contract_macro_export/consumer/macro_consumer.sa` | `demos/c/249_contract_macro_export/consumer/macro_consumer.sa` | `demos/rosetta/249_contract_macro_export/consumer/macro_consumer.sa` | `a51f4fa689de6d9779893e02562d13a567f7a3f3b3a9d39d6bdbd57383a8518f` | 已复制并回读校验 |
| 50 | 373 | `demos/js/250_contract_const_export/consumer/const_consumer.sa` | `demos/c/250_contract_const_export/consumer/const_consumer.sa` | `demos/rosetta/250_contract_const_export/consumer/const_consumer.sa` | `6712b2c877f30e6f3e7f3a3666a5398daee217622f518b375c0b9fbb1619eafb` | 已复制并回读校验 |
| 51 | 374 | `demos/js/251_contract_resource_ownership/consumer/ownership_consumer.sa` | `demos/c/251_contract_resource_ownership/consumer/ownership_consumer.sa` | `demos/rosetta/251_contract_resource_ownership/consumer/ownership_consumer.sa` | `8c2af8cb1304ce0fa20fd1292f9145e99dc6dd103f53c135cf70434baf3f2554` | 已复制并回读校验 |
| 52 | 375 | `demos/js/252_contract_error_code_mapping/consumer/error_consumer.sa` | `demos/c/252_contract_error_code_mapping/consumer/error_consumer.sa` | `demos/rosetta/252_contract_error_code_mapping/consumer/error_consumer.sa` | `a51b8721e1d7dfbe5ad7b62025725d9e8477414e4c139d6bb3e997436817b320` | 已复制并回读校验 |
| 53 | 376 | `demos/js/253_contract_callback_registration/consumer/callback_consumer.sa` | `demos/c/253_contract_callback_registration/consumer/callback_consumer.sa` | `demos/rosetta/253_contract_callback_registration/consumer/callback_consumer.sa` | `6c124e6d850a56eed3b1101ebafaae47490b3c1384ea7452f114a55e336bc11a` | 已复制并回读校验 |
| 54 | 377 | `demos/js/254_contract_plugin_system/consumer/plugin_consumer.sa` | `demos/c/254_contract_plugin_system/consumer/plugin_consumer.sa` | `demos/rosetta/254_contract_plugin_system/consumer/plugin_consumer.sa` | `2cc44eb1550199b2195d2168062c3a8dac00206be1a9080fa642330ffd14d8e4` | 已复制并回读校验 |
| 55 | 378 | `demos/js/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa` | `demos/c/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa` | `demos/rosetta/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa` | `e96122f411d3ad429ae83eacdda6c86e3d12dc3fb941f2f5943314daee286fc9` | 已复制并回读校验 |
| 56 | 379 | `demos/js/256_contract_panic_handler_propagate/consumer/panic_consumer.sa` | `demos/c/256_contract_panic_handler_propagate/consumer/panic_consumer.sa` | `demos/rosetta/256_contract_panic_handler_propagate/consumer/panic_consumer.sa` | `0eb91979f00ff7783d3cf29cfa20553ee49452cbffb5df832a02384c0f22424b` | 已复制并回读校验 |
| 57 | 380 | `demos/js/257_contract_log_facade/consumer/log_consumer.sa` | `demos/c/257_contract_log_facade/consumer/log_consumer.sa` | `demos/rosetta/257_contract_log_facade/consumer/log_consumer.sa` | `beb74ebe0e6128e52a84e646adf97fa95e9ab9d7fed2c6f0ecf77aa331b1dc43` | 已复制并回读校验 |
| 58 | 381 | `demos/js/258_contract_thread_local_isolation/consumer/tls_consumer.sa` | `demos/c/258_contract_thread_local_isolation/consumer/tls_consumer.sa` | `demos/rosetta/258_contract_thread_local_isolation/consumer/tls_consumer.sa` | `0cb1bd2bccd0b966ae8afd0381ed7769dd035cafaee11cfeae6fd5fed563a418` | 已复制并回读校验 |
| 59 | 382 | `demos/js/259_contract_static_init_order/consumer/init_consumer.sa` | `demos/c/259_contract_static_init_order/consumer/init_consumer.sa` | `demos/rosetta/259_contract_static_init_order/consumer/init_consumer.sa` | `a1666db873f3cf47402d8a0861f2bc5205bdbb63bdb3b21ac0953a629d0b7917` | 已复制并回读校验 |
| 60 | 383 | `demos/js/260_contract_deprecated_warning/consumer/deprecated_consumer.sa` | `demos/c/260_contract_deprecated_warning/consumer/deprecated_consumer.sa` | `demos/rosetta/260_contract_deprecated_warning/consumer/deprecated_consumer.sa` | `ded50611efff0095790480a16b0acd2ef47c46286e70ff98a3c37735e9d2edb4` | 已复制并回读校验 |

其中 `demos/js/219_pkg_bin_multiple/bin/index.sa` 命中 `.gitignore:50: demos/**/bin/`，
提交时需 `git add -f`；其余 59 项为常规新增。

## 3. 复跑判定（36 段同一口径）

口径完全沿用 36 段：`census_host814.verify_same_dir(rel, mode="all")` — 取该 demo 目录下全部
`.sa`/`.sal`（`main.sa` 在前、`@import` 行去掉、每份定义只含一次），走同一条
asm-only emit → `as --64` → `ld -static` → run 链；**仅有缺失 `@import` 时先于发射直接判 INCOMPLETE_SOURCE**。
发射器为 `asm-host` 分支 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建的 `/tmp/asm_emit_host`（未用 LLVM）。

| 新判定 | 数量 |
| --- | ---: |
| 转 PASS | 2 |
| 转 STILL_HOST | 0 |
| 仍 INCOMPLETE_SOURCE | 53 |
| **合计** | **55** |

逐项表（“原缺失目标”来自 §7；剩余缺失为复跑实测的完整列表，未截断）：

| 原行号 | 文件 | 原缺失目标 | 新判定 | 剩余缺失 `@import` | 证据 / ms |
| ---: | --- | --- | --- | --- | --- |
| 329 | `demos/js/201_pkg_manifest_basic/main.sa` | `src/entry.sa` | **INCOMPLETE_SOURCE** | `src/../pkg/manifest.sa` | missing @import: src/../pkg/manifest.sa / 0.000 |
| 330 | `demos/js/202_pkg_dependencies_local/main.sa` | `src/lib.sa` | **INCOMPLETE_SOURCE** | `src/../pkg/local_dep.sa` | missing @import: src/../pkg/local_dep.sa / 0.000 |
| 331 | `demos/js/203_pkg_dependencies_git/main.sa` | `src/lib.sa` | **INCOMPLETE_SOURCE** | `src/../vendor/git_dep.sa` | missing @import: src/../vendor/git_dep.sa / 0.000 |
| 332 | `demos/js/204_pkg_dependencies_registry/main.sa` | `src/lib.sa` | **INCOMPLETE_SOURCE** | `src/../registry/codec.sa` | missing @import: src/../registry/codec.sa / 0.000 |
| 333 | `demos/js/206_pkg_version_resolution/main.sa` | `resolver/index.sa` | **INCOMPLETE_SOURCE** | `resolver/../versions/v1_2_3/index.sa`, `resolver/../versions/v1_4_0/index.sa` | missing @import: resolver/../versions/v1_2_3/index.sa,resolver/../versions/v1_4_0/index.sa / 0.000 |
| 334 | `demos/js/208_pkg_dev_dependencies/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/helpers/index.sa` | missing @import: src/helpers/index.sa / 0.000 |
| 335 | `demos/js/209_pkg_build_dependencies/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/helpers/index.sa`, `src/../build/generated/index.sa` | missing @import: src/helpers/index.sa,src/../build/generated/index.sa / 0.000 |
| 336 | `demos/js/210_pkg_workspace_root/main.sa` | `workspace/index.sa` | **INCOMPLETE_SOURCE** | `workspace/members/alpha/index.sa`, `workspace/members/beta/index.sa` | missing @import: workspace/members/alpha/index.sa,workspace/members/beta/index.sa / 0.000 |
| 337 | `demos/js/211_pkg_workspace_inheritance/main.sa` | `workspace/index.sa` | **INCOMPLETE_SOURCE** | `workspace/shared/index.sa`, `workspace/members/app/index.sa`, `workspace/members/tool/index.sa` | missing @import: workspace/shared/index.sa,workspace/members/app/index.sa,workspace/members/tool/index.sa / 0.000 |
| 338 | `demos/js/212_pkg_feature_flags/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/flags/index.sa` | missing @import: src/flags/index.sa / 0.000 |
| 339 | `demos/js/213_pkg_default_features/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/defaults/index.sa` | missing @import: src/defaults/index.sa / 0.000 |
| 340 | `demos/js/214_pkg_target_specific_deps/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/targets/index.sa` | missing @import: src/targets/index.sa / 0.000 |
| 341 | `demos/js/215_pkg_patch_override/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/patches/index.sa` | missing @import: src/patches/index.sa / 0.000 |
| 342 | `demos/js/216_pkg_profile_release/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/profiles/release/index.sa` | missing @import: src/profiles/release/index.sa / 0.000 |
| 343 | `demos/js/217_pkg_profile_debug/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/profiles/debug/index.sa` | missing @import: src/profiles/debug/index.sa / 0.000 |
| 344 | `demos/js/218_pkg_metadata_custom/main.sa` | `src/index.sa` | **INCOMPLETE_SOURCE** | `src/metadata/index.sa` | missing @import: src/metadata/index.sa / 0.000 |
| 345 | `demos/js/219_pkg_bin_multiple/main.sa` | `bin/index.sa` | **INCOMPLETE_SOURCE** | `bin/alpha/index.sa`, `bin/beta/index.sa` | missing @import: bin/alpha/index.sa,bin/beta/index.sa / 0.000 |
| 346 | `demos/js/220_pkg_lib_dynamic/main.sa` | `host/index.sa,lib/index.sa` | **INCOMPLETE_SOURCE** | `host/../lib/iface.sai`, `host/helpers/index.sa`, `lib/impl/index.sa` | missing @import: host/../lib/iface.sai,host/helpers/index.sa,lib/impl/index.sa / 0.000 |
| 347 | `demos/js/221_mod_relative_import/main.sa` | `helper.sa` | **INCOMPLETE_SOURCE** | `chain/step.sa` | missing @import: chain/step.sa / 0.000 |
| 348 | `demos/js/222_mod_absolute_import/main.sa` | `shared/root/index.sa` | **INCOMPLETE_SOURCE** | `shared/root/codec/index.sa` | missing @import: shared/root/codec/index.sa / 0.000 |
| 349 | `demos/js/223_mod_visibility_private/main.sa` | `public/index.sa` | **INCOMPLETE_SOURCE** | `public/../internal/bridge.sa` | missing @import: public/../internal/bridge.sa / 0.000 |
| 350 | `demos/js/224_mod_reexport_pub_use/main.sa` | `bridge/index.sa` | **INCOMPLETE_SOURCE** | `bridge/deep/value.sa` | missing @import: bridge/deep/value.sa / 0.000 |
| 351 | `demos/js/225_mod_namespace_prefix/main.sa` | `ns/prefix/index.sa` | **INCOMPLETE_SOURCE** | `ns/prefix/alpha.sa`, `ns/prefix/beta.sa` | missing @import: ns/prefix/alpha.sa,ns/prefix/beta.sa / 0.000 |
| 352 | `demos/js/228_mod_iface_separation/main.sa` | `api/contract.sai,layout/contract.sal,impl/contract.sa` | **PASS** | — | run_rc=1 stdout='error\n' / 19.945 |
| 353 | `demos/js/229_mod_layout_injection/main.sa` | `api/record.sai,layout/record.sal,bridge/record.sa` | **PASS** | — | run_rc=1 stdout='error\n' / 15.156 |
| 354 | `demos/js/230_mod_std_prelude/main.sa` | `prelude/index.sa` | **INCOMPLETE_SOURCE** | `prelude/index.sai`, `prelude/index.sal`, `prelude/core/seed.sa` | missing @import: prelude/index.sai,prelude/index.sal,prelude/core/seed.sa / 0.000 |
| 355 | `demos/js/231_mod_directory_module/main.sa` | `module/index.sa` | **INCOMPLETE_SOURCE** | `module/tree/index.sa` | missing @import: module/tree/index.sa / 0.000 |
| 356 | `demos/js/232_mod_conditional_import/main.sa` | `profiles/index.sa` | **INCOMPLETE_SOURCE** | `profiles/native/index.sa`, `profiles/portable/index.sa` | missing @import: profiles/native/index.sa,profiles/portable/index.sa / 0.000 |
| 357 | `demos/js/233_mod_alias_import/main.sa` | `alias/index.sa` | **INCOMPLETE_SOURCE** | `alias/deep/index.sa` | missing @import: alias/deep/index.sa / 0.000 |
| 358 | `demos/js/234_mod_unused_import_lint/main.sa` | `lint/index.sa` | **INCOMPLETE_SOURCE** | `lint/used/index.sa`, `lint/unused/index.sa` | missing @import: lint/used/index.sa,lint/unused/index.sa / 0.000 |
| 359 | `demos/js/235_mod_transitive_dependency/main.sa` | `dep/index.sa` | **INCOMPLETE_SOURCE** | `dep/mid.sa` | missing @import: dep/mid.sa / 0.000 |
| 360 | `demos/js/236_mod_extern_block_grouping/main.sa` | `ffi/group/index.sa` | **INCOMPLETE_SOURCE** | `ffi/group/index.sai`, `ffi/group/layout.sal`, `ffi/group/bridge.sa` | missing @import: ffi/group/index.sai,ffi/group/layout.sal,ffi/group/bridge.sa / 0.000 |
| 361 | `demos/js/237_mod_inline_submodule/main.sa` | `submodule/index.sa` | **INCOMPLETE_SOURCE** | `submodule/inline/index.sa` | missing @import: submodule/inline/index.sa / 0.000 |
| 362 | `demos/js/238_mod_path_resolution_order/main.sa` | `paths/index.sa` | **INCOMPLETE_SOURCE** | `paths/first/index.sa`, `paths/second/index.sa` | missing @import: paths/first/index.sa,paths/second/index.sa / 0.000 |
| 363 | `demos/js/239_mod_version_suffix_isolation/main.sa` | `versions/index.sa` | **INCOMPLETE_SOURCE** | `versions/v1/index.sa`, `versions/v2/index.sa` | missing @import: versions/v1/index.sa,versions/v2/index.sa / 0.000 |
| 364 | `demos/js/240_mod_entry_point_override/main.sa` | `entry/index.sa` | **INCOMPLETE_SOURCE** | `entry/default/index.sa`, `entry/override/index.sa` | missing @import: entry/default/index.sa,entry/override/index.sa / 0.000 |
| 365 | `demos/js/241_contract_layout_stability/main.sa` | `consumer/point_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../layout/point.sal`, `consumer/../bridge/point_bridge.sa` | missing @import: consumer/../layout/point.sal,consumer/../bridge/point_bridge.sa / 0.000 |
| 366 | `demos/js/242_contract_opaque_struct/main.sa` | `consumer/opaque_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../layout/public.sal`, `consumer/../bridge/opaque_bridge.sa` | missing @import: consumer/../layout/public.sal,consumer/../bridge/opaque_bridge.sa / 0.000 |
| 367 | `demos/js/244_contract_vtable_export/main.sa` | `consumer/vtable_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/button_vtable.sa` | missing @import: consumer/../bridge/button_vtable.sa / 0.000 |
| 368 | `demos/js/245_contract_generic_monomorph_share/main.sa` | `consumer/generic_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../impl/generic_impl.sa` | missing @import: consumer/../impl/generic_impl.sa / 0.000 |
| 369 | `demos/js/246_contract_semver_minor_update/main.sa` | `consumer/minor_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../impl/minor_impl.sa` | missing @import: consumer/../impl/minor_impl.sa / 0.000 |
| 370 | `demos/js/247_contract_semver_major_break/main.sa` | `consumer/major_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/major_break_impl.sa` | missing @import: consumer/../bridge/major_break_impl.sa / 0.000 |
| 371 | `demos/js/248_contract_ffi_boundary_trust/main.sa` | `consumer/boundary_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../layout/slot.sal`, `consumer/../bridge/boundary.sa` | missing @import: consumer/../layout/slot.sal,consumer/../bridge/boundary.sa / 0.000 |
| 372 | `demos/js/249_contract_macro_export/main.sa` | `consumer/macro_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../macros/store.sa`, `consumer/../bridge/macro_bridge.sa` | missing @import: consumer/../macros/store.sa,consumer/../bridge/macro_bridge.sa / 0.000 |
| 373 | `demos/js/250_contract_const_export/main.sa` | `consumer/const_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../impl/const_impl.sa` | missing @import: consumer/../impl/const_impl.sa / 0.000 |
| 374 | `demos/js/251_contract_resource_ownership/main.sa` | `consumer/ownership_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/ownership_bridge.sa` | missing @import: consumer/../bridge/ownership_bridge.sa / 0.000 |
| 375 | `demos/js/252_contract_error_code_mapping/main.sa` | `consumer/error_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/error_map.sa` | missing @import: consumer/../bridge/error_map.sa / 0.000 |
| 376 | `demos/js/253_contract_callback_registration/main.sa` | `consumer/callback_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/callback_vtable.sa` | missing @import: consumer/../bridge/callback_vtable.sa / 0.000 |
| 377 | `demos/js/254_contract_plugin_system/main.sa` | `consumer/plugin_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../impl/plugin_impl.sa` | missing @import: consumer/../impl/plugin_impl.sa / 0.000 |
| 378 | `demos/js/255_contract_memory_allocator_swap/main.sa` | `consumer/allocator_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/allocator_bridge.sa` | missing @import: consumer/../bridge/allocator_bridge.sa / 0.000 |
| 379 | `demos/js/256_contract_panic_handler_propagate/main.sa` | `consumer/panic_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../host/panic_handler.sa` | missing @import: consumer/../host/panic_handler.sa / 0.000 |
| 380 | `demos/js/257_contract_log_facade/main.sa` | `consumer/log_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/log_bridge.sa` | missing @import: consumer/../bridge/log_bridge.sa / 0.000 |
| 381 | `demos/js/258_contract_thread_local_isolation/main.sa` | `consumer/tls_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../layout/tls.sal`, `consumer/../bridge/tls_bridge.sa` | missing @import: consumer/../layout/tls.sal,consumer/../bridge/tls_bridge.sa / 0.000 |
| 382 | `demos/js/259_contract_static_init_order/main.sa` | `consumer/init_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../layout/init_order.sal`, `consumer/../bridge/init_bridge.sa` | missing @import: consumer/../layout/init_order.sal,consumer/../bridge/init_bridge.sa / 0.000 |
| 383 | `demos/js/260_contract_deprecated_warning/main.sa` | `consumer/deprecated_consumer.sa` | **INCOMPLETE_SOURCE** | `consumer/../bridge/deprecated_bridge.sa` | missing @import: consumer/../bridge/deprecated_bridge.sa / 0.000 |

## 4. 结论与边界

- **2 项转 PASS**：`228_mod_iface_separation`、`229_mod_layout_injection`；其 `main.sa` 的
  3 个直接目标即覆盖全链，`files=3`、无剩余缺失。`run_rc=1 stdout='error\n'` 按 36 段口径仍记 PASS
  （链接并执行成功即 PASS，与 §7 其他 PASS 行同口径）。
- **0 项转 STILL_HOST**：本段未暴露新的宿主符号缺失；53 项均未进入 emit 阶段。
- **53 项仍 INCOMPLETE_SOURCE**：60 个直接目标补入后，支撑文件自身的**二级 `@import`** 目标仍未拷贝，
  共 77 个剩余目标（按当前已拷贝文件扫描一层）。这些均非宿主符号、非发射器缺陷。
  36 段口径下要让其继续转 PASS，需按同一「平行拷贝、不改 `@import`」规则补齐传递闭包。
  旁证（仅测量、本段未执行）：以 `demos/c` 为准沿 `@import` 递归，55 个 demo 的完整闭包为 196 个支撑文件；
  直接目标 60 个只是其中第一层。
- 未发现 c/rosetta 不一致项，因此没有“停项登记”。

## 5. 提交范围

- 60 个新增支撑文件（落在 55 个 `demos/js/<demo>/` 目录；其中 1 个需 `git add -f`）。
- 本文件 `RESULT-ASM-JS-SUPPORT.md`。
- 原始逐项复跑记录不入库（临时脚本与日志在 `/tmp`，census 临时产物落在被忽略的 `experiments/asm_exp/out_t5_link/`）。
