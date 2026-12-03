# ASM 优先段 1/3：HOST 普查复核（分支 `asm-host`，基点 `98063c31`）

纪律：一段一主题；本段只做 HOST 普查与多文件联链验证，**不补符号**（下一段
`37-asm-host-symbols`）。验收只测 asm 路（用户令不测 LLVM），每个结果报 asm 编译耗时。

## 0. 前置卫生与分支分叉报告（切分支前先记）

### 0.1 前置卫生（sa2 分支，已完成）

- seg-33 残留全部按原 36 段规格验收收口：展开器 buffer/index 实现、§107–111
  DESIGN、`accept_buffer_index.sh` + 4 个 examples + 2 个 `.seg33.sugar.sa2`、
  9 份旧 accept 排除项，以及 `RESULT-SA2-SEG33.md`。本地提交 **`43348fbe`**，不 push。
  验收证据：单测 210/210、`accept_buffer_index.sh` 162/0、17 旧 accept 全 0 fail、
  `zig build test` 393/403 passed（较 seg-34 392/403 +1）、harden 8/8 + 9/9、
  c03/c09 与手写版逐字节相同（退出码 15/10）。
- seg-35：全树（tracked + untracked）检索无任何未提交工作，判**未成形**，
  原样保留（无物可保留）、不提交；状态已登记在 `RESULT-SA2-SEG33.md` §5。
- 他人/主会话残留 `experiments/asm_exp/RESULT_ALL_DEMOS.md`（3,744 行增删）与
  `experiments/sa2/bloat_survey.py`（278 行）全程未碰、不纳入提交；为满足
  「git status 空才进第二步」，二者以 `stash@{0}` =
  `On sa2: pre-asm-cleanup: foreign residuals (not seg33/seg35)` 原样入栈，
  可 `git stash pop` 恢复。切分支前 `git status --short` 为空。

### 0.2 分叉报告（用户令：先报告再动，不许静默合并）

`git merge-base asm-host sa2` = `21a73e57`。两分支在 **asm 发射器文件上确有分叉**：

| 文件 | asm-host (`98063c31`) | sa2 (`43348fbe`) | 处置 |
|---|---|---|---|
| `asm_emit_cli.zig` | `98063c31` 引入 `max_source_bytes = 1 GiB`，`readFileAlloc` 用该常量 | 仍是旧 `16 * 1024 * 1024` 字面量上限 | **不合并、不回退**：保留 asm-host 版本；本段不做输入体积相关测试 |
| `src/emit_x86/` | 与 sa2 逐字节相同 | 与 asm-host 逐字节相同 | 无分叉，直接沿用 |

分叉仅此一处（`git diff --stat asm-host..sa2 -- asm_emit_cli.zig src/emit_x86/`
= 1 file changed, 1 insertion(+), 5 deletions(-)），源于 `sa2` 分支点早于
`98063c31`。本段**不把 sa2 的发射器改动合入 asm-host，也不把 asm-host 的改动
回写 sa2**；仅切到 asm-host 的原样文件开展普查。本报告即「先报告再动」的记录。

<!-- CENSUS -->
## 1. 复核方法

起点：WB 的 `experiments/asm_exp/out_t5_link/scan_all_demos.json` （3,743 项中 **814 HOST**，单文件链接口径）。本段对 814 项逐项重测两遍：

- **S1 单文件复验**：原样重跑 `link_model.link_one()`（弱 main 桩 + `libsa_std_asm.a` + `sa_std_runtime.o` + `-lc`/libgcc），记录是否仍 HOST 与 asm 编译耗时。
- **S2 同目录联链**：把该 demo 目录下**全部 `.sa`/`.sal`**（`main.sa` 在前、`@import` 行去掉、每份定义只含一次）拼成一份 SA 文本，再走**完全相同**的 asm-only emit → `as --64` → `ld -static` → run 链路。不补任何符号、不改源码语义。若同目录含无关文件（如 `demos/compare/` 42 份、`demos/support/` 负例集）导致重复全局或无关构造，退回该入口文件自身的 `@import` 链（同样是全部源码一起发射），证据列标注 `fallback_from=...`。
发射器：asm-host 分支 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建到 `/tmp/asm_emit_host`（**不用** LLVM）。全部 `ms` 为单次墙钟计时，含 emit+as+ld。

分类：**(a) MULTIFILE_ARTIFACT** = S2 通、S1 HOST（多文件联链假象）；**(b) STILL_HOST** = S1/S2 均 undefined（真缺宿主符号）；**(c) ALREADY_PASS** = S1 已通；`INCOMPLETE_SOURCE` = demo 自身 `@import` 目标缺失（`sa build-exe` 亦拒），`SOURCE_DUP_DEF` = 语料自身重复定义，均非宿主符号也非发射器缺陷。

## 2. 总表

| 分类 | 数量 |
| --- | ---: |
| (a) MULTIFILE_ARTIFACT 多文件联链假象 | 639 |
| (b) STILL_HOST 真缺宿主符号 | 116 |
| (c) ALREADY_PASS 已通 | 0 |
| INCOMPLETE_SOURCE 语料不完整（非宿主） | 55 |
| SOURCE_DUP_DEF 语料重复定义（非宿主） | 4 |
| GAP*（发射/汇编/链接缺陷） | 0 |
| **合计** | **814** |

S2 判定分布：INCOMPLETE_SOURCE=55, PASS=639, SOURCE_DUP_DEF=4, STILL_HOST=116。
复核耗时 54.5 s。

## 3. family-1 的 27 个逐个通/不通（用户点名）

口径：同 demo 目录全部 `.sa`/`.sal` 一起发射链接（S2）。`src_package_value` 是 demo 自身的跨文件符号，不是宿主符号。逐个名单（27 项）：

| 文件 | S1 undefined | S2 判定 | asm 编译 (ms) | rc/stdout | 逐项结论 |
| --- | --- | --- | ---: | --- | --- |
| demos/c/208_pkg_dev_dependencies/main.sa | src_package_value | PASS | 18.782 | run_rc=0 stdout='208\n' | 通（多文件联链假象） |
| demos/c/209_pkg_build_dependencies/main.sa | src_package_value | PASS | 15.436 | run_rc=0 stdout='209\n' | 通（多文件联链假象） |
| demos/c/212_pkg_feature_flags/main.sa | src_package_value | PASS | 13.288 | run_rc=0 stdout='212\n' | 通（多文件联链假象） |
| demos/c/213_pkg_default_features/main.sa | src_package_value | PASS | 12.150 | run_rc=0 stdout='213\n' | 通（多文件联链假象） |
| demos/c/214_pkg_target_specific_deps/main.sa | src_package_value | PASS | 17.710 | run_rc=0 stdout='214\n' | 通（多文件联链假象） |
| demos/c/215_pkg_patch_override/main.sa | src_package_value | PASS | 12.446 | run_rc=0 stdout='215\n' | 通（多文件联链假象） |
| demos/c/216_pkg_profile_release/main.sa | src_package_value | PASS | 12.976 | run_rc=0 stdout='216\n' | 通（多文件联链假象） |
| demos/c/217_pkg_profile_debug/main.sa | src_package_value | PASS | 12.905 | run_rc=0 stdout='217\n' | 通（多文件联链假象） |
| demos/c/218_pkg_metadata_custom/main.sa | src_package_value | PASS | 12.563 | run_rc=0 stdout='218\n' | 通（多文件联链假象） |
| demos/js/208_pkg_dev_dependencies/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/209_pkg_build_dependencies/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/212_pkg_feature_flags/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/213_pkg_default_features/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/214_pkg_target_specific_deps/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/215_pkg_patch_override/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/216_pkg_profile_release/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/217_pkg_profile_debug/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/js/218_pkg_metadata_custom/main.sa | src_package_value | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa | 不通（源码不完整） |
| demos/rosetta/208_pkg_dev_dependencies/main.sa | src_package_value | PASS | 17.563 | run_rc=0 stdout='208\n' | 通（多文件联链假象） |
| demos/rosetta/209_pkg_build_dependencies/main.sa | src_package_value | PASS | 11.327 | run_rc=0 stdout='209\n' | 通（多文件联链假象） |
| demos/rosetta/212_pkg_feature_flags/main.sa | src_package_value | PASS | 14.555 | run_rc=0 stdout='212\n' | 通（多文件联链假象） |
| demos/rosetta/213_pkg_default_features/main.sa | src_package_value | PASS | 12.420 | run_rc=0 stdout='213\n' | 通（多文件联链假象） |
| demos/rosetta/214_pkg_target_specific_deps/main.sa | src_package_value | PASS | 11.502 | run_rc=0 stdout='214\n' | 通（多文件联链假象） |
| demos/rosetta/215_pkg_patch_override/main.sa | src_package_value | PASS | 12.387 | run_rc=0 stdout='215\n' | 通（多文件联链假象） |
| demos/rosetta/216_pkg_profile_release/main.sa | src_package_value | PASS | 15.343 | run_rc=0 stdout='216\n' | 通（多文件联链假象） |
| demos/rosetta/217_pkg_profile_debug/main.sa | src_package_value | PASS | 11.804 | run_rc=0 stdout='217\n' | 通（多文件联链假象） |
| demos/rosetta/218_pkg_metadata_custom/main.sa | src_package_value | PASS | 11.476 | run_rc=0 stdout='218\n' | 通（多文件联链假象） |

family-1 小结：PASS=18、INCOMPLETE_SOURCE=9、STILL_HOST=0。
`demos/js/` 的 9 个 main.sa import 了不存在的 `src/index.sa`（只有 `main.mjs`），`sa build-exe` 同样报 `PackageNotResolved`，属语料不完整，非 asm 缺陷、非宿主符号。这与 WB 的 `RESULT_FAMILY1.md`（@import 链内联口径）结论一致，本段用「同目录全部 .sa 一起发射」口径独立复核。

## 4. (b) 真缺宿主符号：符号名与所属簇

| 簇 | 符号 | 出现文件数 |
| --- | --- | ---: |
| demo/宿主自定义符号 | `ee_new` | 4 |
| demo/宿主自定义符号 | `sqlite3_prepare` | 3 |
| demo/宿主自定义符号 | `sqlite3_step` | 3 |
| demo/宿主自定义符号 | `sqlite3_finalize` | 3 |
| demo/宿主自定义符号 | `ts_str_slice` | 3 |
| demo/宿主自定义符号 | `npm_totalmem` | 3 |
| demo/宿主自定义符号 | `npm_parallelism` | 3 |
| demo/宿主自定义符号 | `npm_isabs` | 3 |
| demo/宿主自定义符号 | `npm_iseq` | 3 |
| demo/宿主自定义符号 | `npm_ns_isabs` | 3 |
| demo/宿主自定义符号 | `npm_ns_iseq` | 3 |
| demo/宿主自定义符号 | `ee_max_listeners` | 3 |
| demo/宿主自定义符号 | `chan` | 2 |
| demo/宿主自定义符号 | `sys_print` | 2 |
| demo/宿主自定义符号 | `ecs_0` | 1 |
| demo/宿主自定义符号 | `ecs_1` | 1 |
| demo/宿主自定义符号 | `ecs_2` | 1 |
| demo/宿主自定义符号 | `ecs_3` | 1 |
| demo/宿主自定义符号 | `ecs_4` | 1 |
| demo/宿主自定义符号 | `ecs_5` | 1 |
| demo/宿主自定义符号 | `ecs_6` | 1 |
| demo/宿主自定义符号 | `ecs_7` | 1 |
| demo/宿主自定义符号 | `ecs_8` | 1 |
| demo/宿主自定义符号 | `ecs_9` | 1 |
| demo/宿主自定义符号 | `ecs_10` | 1 |
| demo/宿主自定义符号 | `ecs_11` | 1 |
| demo/宿主自定义符号 | `ecs_12` | 1 |
| demo/宿主自定义符号 | `ecs_13` | 1 |
| demo/宿主自定义符号 | `ecs_14` | 1 |
| demo/宿主自定义符号 | `ecs_15` | 1 |
| demo/宿主自定义符号 | `ecs_16` | 1 |
| demo/宿主自定义符号 | `ecs_17` | 1 |
| demo/宿主自定义符号 | `ecs_18` | 1 |
| demo/宿主自定义符号 | `ecs_19` | 1 |
| demo/宿主自定义符号 | `ecs_20` | 1 |
| demo/宿主自定义符号 | `ecs_21` | 1 |
| demo/宿主自定义符号 | `ecs_22` | 1 |
| demo/宿主自定义符号 | `ecs_23` | 1 |
| demo/宿主自定义符号 | `ecs_24` | 1 |
| demo/宿主自定义符号 | `ecs_25` | 1 |
| demo/宿主自定义符号 | `ecs_26` | 1 |
| demo/宿主自定义符号 | `ecs_27` | 1 |
| demo/宿主自定义符号 | `ecs_28` | 1 |
| demo/宿主自定义符号 | `ecs_29` | 1 |
| demo/宿主自定义符号 | `ecs_30` | 1 |
| demo/宿主自定义符号 | `ecs_31` | 1 |
| demo/宿主自定义符号 | `ecs_32` | 1 |
| demo/宿主自定义符号 | `ecs_33` | 1 |
| demo/宿主自定义符号 | `ecs_34` | 1 |
| demo/宿主自定义符号 | `ecs_35` | 1 |
| demo/宿主自定义符号 | `ecs_36` | 1 |
| demo/宿主自定义符号 | `ecs_37` | 1 |
| demo/宿主自定义符号 | `ecs_38` | 1 |
| demo/宿主自定义符号 | `ecs_39` | 1 |
| demo/宿主自定义符号 | `ecs_40` | 1 |
| demo/宿主自定义符号 | `ecs_41` | 1 |
| demo/宿主自定义符号 | `ecs_42` | 1 |
| demo/宿主自定义符号 | `ecs_43` | 1 |
| demo/宿主自定义符号 | `ecs_44` | 1 |
| demo/宿主自定义符号 | `ecs_45` | 1 |
| demo/宿主自定义符号 | `ecs_46` | 1 |
| demo/宿主自定义符号 | `ecs_47` | 1 |
| demo/宿主自定义符号 | `ecs_48` | 1 |
| demo/宿主自定义符号 | `ecs_49` | 1 |
| demo/宿主自定义符号 | `ecs_50` | 1 |
| demo/宿主自定义符号 | `ecs_51` | 1 |
| demo/宿主自定义符号 | `ecs_52` | 1 |
| demo/宿主自定义符号 | `ecs_53` | 1 |
| demo/宿主自定义符号 | `ecs_54` | 1 |
| demo/宿主自定义符号 | `ecs_55` | 1 |
| demo/宿主自定义符号 | `ecs_56` | 1 |
| demo/宿主自定义符号 | `ecs_57` | 1 |
| demo/宿主自定义符号 | `ecs_58` | 1 |
| demo/宿主自定义符号 | `ecs_59` | 1 |
| demo/宿主自定义符号 | `ecs_60` | 1 |
| demo/宿主自定义符号 | `ecs_61` | 1 |
| demo/宿主自定义符号 | `ecs_62` | 1 |
| demo/宿主自定义符号 | `ecs_63` | 1 |
| demo/宿主自定义符号 | `ecs_64` | 1 |
| demo/宿主自定义符号 | `ecs_65` | 1 |
| demo/宿主自定义符号 | `ecs_66` | 1 |
| demo/宿主自定义符号 | `ecs_67` | 1 |
| demo/宿主自定义符号 | `ecs_68` | 1 |
| demo/宿主自定义符号 | `ecs_69` | 1 |
| demo/宿主自定义符号 | `ecs_70` | 1 |
| demo/宿主自定义符号 | `ecs_71` | 1 |
| demo/宿主自定义符号 | `ecs_72` | 1 |
| demo/宿主自定义符号 | `ecs_73` | 1 |
| demo/宿主自定义符号 | `ecs_74` | 1 |
| demo/宿主自定义符号 | `ecs_75` | 1 |
| demo/宿主自定义符号 | `ecs_76` | 1 |
| demo/宿主自定义符号 | `ecs_77` | 1 |
| demo/宿主自定义符号 | `ecs_78` | 1 |
| demo/宿主自定义符号 | `ecs_79` | 1 |
| demo/宿主自定义符号 | `ecs_80` | 1 |
| demo/宿主自定义符号 | `ecs_81` | 1 |
| demo/宿主自定义符号 | `ecs_82` | 1 |
| demo/宿主自定义符号 | `ecs_83` | 1 |
| demo/宿主自定义符号 | `ecs_84` | 1 |
| demo/宿主自定义符号 | `ecs_85` | 1 |
| demo/宿主自定义符号 | `ecs_86` | 1 |
| demo/宿主自定义符号 | `ecs_87` | 1 |
| demo/宿主自定义符号 | `ecs_88` | 1 |
| demo/宿主自定义符号 | `ecs_89` | 1 |
| demo/宿主自定义符号 | `ecs_90` | 1 |
| demo/宿主自定义符号 | `ecs_91` | 1 |
| demo/宿主自定义符号 | `ecs_92` | 1 |
| demo/宿主自定义符号 | `ecs_93` | 1 |
| demo/宿主自定义符号 | `ecs_94` | 1 |
| demo/宿主自定义符号 | `ecs_95` | 1 |
| demo/宿主自定义符号 | `ecs_96` | 1 |
| demo/宿主自定义符号 | `ecs_97` | 1 |
| demo/宿主自定义符号 | `ecs_98` | 1 |
| demo/宿主自定义符号 | `ecs_99` | 1 |
| demo/宿主自定义符号 | `ecs_100` | 1 |
| demo/宿主自定义符号 | `ecs_101` | 1 |
| demo/宿主自定义符号 | `ecs_102` | 1 |
| demo/宿主自定义符号 | `ecs_103` | 1 |
| demo/宿主自定义符号 | `ecs_104` | 1 |
| demo/宿主自定义符号 | `ecs_105` | 1 |
| demo/宿主自定义符号 | `ecs_106` | 1 |
| demo/宿主自定义符号 | `ecs_107` | 1 |
| demo/宿主自定义符号 | `ecs_108` | 1 |
| demo/宿主自定义符号 | `ecs_109` | 1 |
| demo/宿主自定义符号 | `ecs_110` | 1 |
| demo/宿主自定义符号 | `ecs_111` | 1 |
| demo/宿主自定义符号 | `ecs_112` | 1 |
| demo/宿主自定义符号 | `ecs_113` | 1 |
| demo/宿主自定义符号 | `ecs_114` | 1 |
| demo/宿主自定义符号 | `ecs_115` | 1 |
| demo/宿主自定义符号 | `ecs_116` | 1 |
| demo/宿主自定义符号 | `ecs_117` | 1 |
| demo/宿主自定义符号 | `ecs_118` | 1 |
| demo/宿主自定义符号 | `ecs_119` | 1 |
| demo/宿主自定义符号 | `ecs_120` | 1 |
| demo/宿主自定义符号 | `ecs_121` | 1 |
| demo/宿主自定义符号 | `ecs_122` | 1 |
| demo/宿主自定义符号 | `ecs_123` | 1 |
| demo/宿主自定义符号 | `ecs_124` | 1 |
| demo/宿主自定义符号 | `ecs_125` | 1 |
| demo/宿主自定义符号 | `ecs_126` | 1 |
| demo/宿主自定义符号 | `ecs_127` | 1 |
| demo/宿主自定义符号 | `ecs_128` | 1 |
| demo/宿主自定义符号 | `ecs_129` | 1 |
| demo/宿主自定义符号 | `ecs_130` | 1 |
| demo/宿主自定义符号 | `ecs_131` | 1 |
| demo/宿主自定义符号 | `ecs_132` | 1 |
| demo/宿主自定义符号 | `ecs_133` | 1 |
| demo/宿主自定义符号 | `ecs_134` | 1 |
| demo/宿主自定义符号 | `ecs_135` | 1 |
| demo/宿主自定义符号 | `ecs_136` | 1 |
| demo/宿主自定义符号 | `ecs_137` | 1 |
| demo/宿主自定义符号 | `ecs_138` | 1 |
| demo/宿主自定义符号 | `ecs_139` | 1 |
| demo/宿主自定义符号 | `ecs_140` | 1 |
| demo/宿主自定义符号 | `ecs_141` | 1 |
| demo/宿主自定义符号 | `ecs_142` | 1 |
| demo/宿主自定义符号 | `ecs_143` | 1 |
| demo/宿主自定义符号 | `ecs_144` | 1 |
| demo/宿主自定义符号 | `ecs_145` | 1 |
| demo/宿主自定义符号 | `ecs_146` | 1 |
| demo/宿主自定义符号 | `ecs_147` | 1 |
| demo/宿主自定义符号 | `ecs_148` | 1 |
| demo/宿主自定义符号 | `ecs_149` | 1 |
| demo/宿主自定义符号 | `ecs_150` | 1 |
| demo/宿主自定义符号 | `ecs_151` | 1 |
| demo/宿主自定义符号 | `ecs_152` | 1 |
| demo/宿主自定义符号 | `ecs_153` | 1 |
| demo/宿主自定义符号 | `ecs_154` | 1 |
| demo/宿主自定义符号 | `ecs_155` | 1 |
| demo/宿主自定义符号 | `ecs_156` | 1 |
| demo/宿主自定义符号 | `ecs_157` | 1 |
| demo/宿主自定义符号 | `ecs_158` | 1 |
| demo/宿主自定义符号 | `ecs_159` | 1 |
| demo/宿主自定义符号 | `ecs_160` | 1 |
| demo/宿主自定义符号 | `ecs_161` | 1 |
| demo/宿主自定义符号 | `ecs_162` | 1 |
| demo/宿主自定义符号 | `ecs_163` | 1 |
| demo/宿主自定义符号 | `ecs_164` | 1 |
| demo/宿主自定义符号 | `ecs_165` | 1 |
| demo/宿主自定义符号 | `ecs_166` | 1 |
| demo/宿主自定义符号 | `ecs_167` | 1 |
| demo/宿主自定义符号 | `ecs_168` | 1 |
| demo/宿主自定义符号 | `ecs_169` | 1 |
| demo/宿主自定义符号 | `ecs_170` | 1 |
| demo/宿主自定义符号 | `ecs_171` | 1 |
| demo/宿主自定义符号 | `ecs_172` | 1 |
| demo/宿主自定义符号 | `ecs_173` | 1 |
| demo/宿主自定义符号 | `ecs_174` | 1 |
| demo/宿主自定义符号 | `ecs_175` | 1 |
| demo/宿主自定义符号 | `ecs_176` | 1 |
| demo/宿主自定义符号 | `ecs_177` | 1 |
| demo/宿主自定义符号 | `ecs_178` | 1 |
| demo/宿主自定义符号 | `ecs_179` | 1 |
| demo/宿主自定义符号 | `ecs_180` | 1 |
| demo/宿主自定义符号 | `ecs_181` | 1 |
| demo/宿主自定义符号 | `ecs_182` | 1 |
| demo/宿主自定义符号 | `ecs_183` | 1 |
| demo/宿主自定义符号 | `ecs_184` | 1 |
| demo/宿主自定义符号 | `ecs_185` | 1 |
| demo/宿主自定义符号 | `ecs_186` | 1 |
| demo/宿主自定义符号 | `ecs_187` | 1 |
| demo/宿主自定义符号 | `ecs_188` | 1 |
| demo/宿主自定义符号 | `ecs_189` | 1 |
| demo/宿主自定义符号 | `ecs_190` | 1 |
| demo/宿主自定义符号 | `ecs_191` | 1 |
| demo/宿主自定义符号 | `ecs_192` | 1 |
| demo/宿主自定义符号 | `ecs_193` | 1 |
| demo/宿主自定义符号 | `ecs_194` | 1 |
| demo/宿主自定义符号 | `ecs_195` | 1 |
| demo/宿主自定义符号 | `ecs_196` | 1 |
| demo/宿主自定义符号 | `ecs_197` | 1 |
| demo/宿主自定义符号 | `ecs_198` | 1 |
| demo/宿主自定义符号 | `ecs_199` | 1 |
| demo/宿主自定义符号 | `ecs_200` | 1 |
| demo/宿主自定义符号 | `ecs_201` | 1 |
| demo/宿主自定义符号 | `ecs_202` | 1 |
| demo/宿主自定义符号 | `ecs_203` | 1 |
| demo/宿主自定义符号 | `ecs_204` | 1 |
| demo/宿主自定义符号 | `ecs_205` | 1 |
| demo/宿主自定义符号 | `ecs_206` | 1 |
| demo/宿主自定义符号 | `ecs_207` | 1 |
| demo/宿主自定义符号 | `ecs_208` | 1 |
| demo/宿主自定义符号 | `ecs_209` | 1 |
| demo/宿主自定义符号 | `ecs_210` | 1 |
| demo/宿主自定义符号 | `ecs_211` | 1 |
| demo/宿主自定义符号 | `ecs_212` | 1 |
| demo/宿主自定义符号 | `ecs_213` | 1 |
| demo/宿主自定义符号 | `ecs_214` | 1 |
| demo/宿主自定义符号 | `ecs_215` | 1 |
| demo/宿主自定义符号 | `ecs_216` | 1 |
| demo/宿主自定义符号 | `ecs_217` | 1 |
| demo/宿主自定义符号 | `ecs_218` | 1 |
| demo/宿主自定义符号 | `ecs_219` | 1 |
| demo/宿主自定义符号 | `ecs_220` | 1 |
| demo/宿主自定义符号 | `ecs_221` | 1 |
| demo/宿主自定义符号 | `ecs_222` | 1 |
| demo/宿主自定义符号 | `ecs_223` | 1 |
| demo/宿主自定义符号 | `ecs_224` | 1 |
| demo/宿主自定义符号 | `ecs_225` | 1 |
| demo/宿主自定义符号 | `ecs_226` | 1 |
| demo/宿主自定义符号 | `ecs_227` | 1 |
| demo/宿主自定义符号 | `ecs_228` | 1 |
| demo/宿主自定义符号 | `ecs_229` | 1 |
| demo/宿主自定义符号 | `ecs_230` | 1 |
| demo/宿主自定义符号 | `ecs_231` | 1 |
| demo/宿主自定义符号 | `ecs_232` | 1 |
| demo/宿主自定义符号 | `ecs_233` | 1 |
| demo/宿主自定义符号 | `ecs_234` | 1 |
| demo/宿主自定义符号 | `ecs_235` | 1 |
| demo/宿主自定义符号 | `ecs_236` | 1 |
| demo/宿主自定义符号 | `ecs_237` | 1 |
| demo/宿主自定义符号 | `ecs_238` | 1 |
| demo/宿主自定义符号 | `ecs_239` | 1 |
| demo/宿主自定义符号 | `ecs_240` | 1 |
| demo/宿主自定义符号 | `ecs_241` | 1 |
| demo/宿主自定义符号 | `ecs_242` | 1 |
| demo/宿主自定义符号 | `ecs_243` | 1 |
| demo/宿主自定义符号 | `ecs_244` | 1 |
| demo/宿主自定义符号 | `ecs_245` | 1 |
| demo/宿主自定义符号 | `ecs_246` | 1 |
| demo/宿主自定义符号 | `ecs_247` | 1 |
| demo/宿主自定义符号 | `ecs_248` | 1 |
| demo/宿主自定义符号 | `ecs_249` | 1 |
| demo/宿主自定义符号 | `ecs_250` | 1 |
| demo/宿主自定义符号 | `ecs_251` | 1 |
| demo/宿主自定义符号 | `ecs_252` | 1 |
| demo/宿主自定义符号 | `ecs_253` | 1 |
| demo/宿主自定义符号 | `ecs_254` | 1 |
| demo/宿主自定义符号 | `ecs_255` | 1 |
| demo/宿主自定义符号 | `ecs_256` | 1 |
| demo/宿主自定义符号 | `ecs_257` | 1 |
| demo/宿主自定义符号 | `ecs_258` | 1 |
| demo/宿主自定义符号 | `ecs_259` | 1 |
| demo/宿主自定义符号 | `ecs_260` | 1 |
| demo/宿主自定义符号 | `ecs_261` | 1 |
| demo/宿主自定义符号 | `ecs_262` | 1 |
| demo/宿主自定义符号 | `ecs_263` | 1 |
| demo/宿主自定义符号 | `ecs_264` | 1 |
| demo/宿主自定义符号 | `ecs_265` | 1 |
| demo/宿主自定义符号 | `ecs_266` | 1 |
| demo/宿主自定义符号 | `ecs_267` | 1 |
| demo/宿主自定义符号 | `ecs_268` | 1 |
| demo/宿主自定义符号 | `ecs_269` | 1 |
| demo/宿主自定义符号 | `ecs_270` | 1 |
| demo/宿主自定义符号 | `ecs_271` | 1 |
| demo/宿主自定义符号 | `ecs_272` | 1 |
| demo/宿主自定义符号 | `ecs_273` | 1 |
| demo/宿主自定义符号 | `ecs_274` | 1 |
| demo/宿主自定义符号 | `ecs_275` | 1 |
| demo/宿主自定义符号 | `ecs_276` | 1 |
| demo/宿主自定义符号 | `ecs_277` | 1 |
| demo/宿主自定义符号 | `ecs_278` | 1 |
| demo/宿主自定义符号 | `ecs_279` | 1 |
| demo/宿主自定义符号 | `ecs_280` | 1 |
| demo/宿主自定义符号 | `ecs_281` | 1 |
| demo/宿主自定义符号 | `ecs_282` | 1 |
| demo/宿主自定义符号 | `ecs_283` | 1 |
| demo/宿主自定义符号 | `ecs_284` | 1 |
| demo/宿主自定义符号 | `ecs_285` | 1 |
| demo/宿主自定义符号 | `ecs_286` | 1 |
| demo/宿主自定义符号 | `ecs_287` | 1 |
| demo/宿主自定义符号 | `ecs_288` | 1 |
| demo/宿主自定义符号 | `ecs_289` | 1 |
| demo/宿主自定义符号 | `ecs_290` | 1 |
| demo/宿主自定义符号 | `ecs_291` | 1 |
| demo/宿主自定义符号 | `ecs_292` | 1 |
| demo/宿主自定义符号 | `ecs_293` | 1 |
| demo/宿主自定义符号 | `ecs_294` | 1 |
| demo/宿主自定义符号 | `ecs_295` | 1 |
| demo/宿主自定义符号 | `ecs_296` | 1 |
| demo/宿主自定义符号 | `ecs_297` | 1 |
| demo/宿主自定义符号 | `ecs_298` | 1 |
| demo/宿主自定义符号 | `ecs_299` | 1 |
| demo/宿主自定义符号 | `ecs_300` | 1 |
| demo/宿主自定义符号 | `ecs_301` | 1 |
| demo/宿主自定义符号 | `ecs_302` | 1 |
| demo/宿主自定义符号 | `ecs_303` | 1 |
| demo/宿主自定义符号 | `ecs_304` | 1 |
| demo/宿主自定义符号 | `ecs_305` | 1 |
| demo/宿主自定义符号 | `ecs_306` | 1 |
| demo/宿主自定义符号 | `ecs_307` | 1 |
| demo/宿主自定义符号 | `ecs_308` | 1 |
| demo/宿主自定义符号 | `ecs_309` | 1 |
| demo/宿主自定义符号 | `ecs_310` | 1 |
| demo/宿主自定义符号 | `ecs_311` | 1 |
| demo/宿主自定义符号 | `ecs_312` | 1 |
| demo/宿主自定义符号 | `ecs_313` | 1 |
| demo/宿主自定义符号 | `ecs_314` | 1 |
| demo/宿主自定义符号 | `ecs_315` | 1 |
| demo/宿主自定义符号 | `ecs_316` | 1 |
| demo/宿主自定义符号 | `ecs_317` | 1 |
| demo/宿主自定义符号 | `ecs_318` | 1 |
| demo/宿主自定义符号 | `ecs_319` | 1 |
| demo/宿主自定义符号 | `ecs_320` | 1 |
| demo/宿主自定义符号 | `ecs_321` | 1 |
| demo/宿主自定义符号 | `ecs_322` | 1 |
| demo/宿主自定义符号 | `ecs_323` | 1 |
| demo/宿主自定义符号 | `ecs_324` | 1 |
| demo/宿主自定义符号 | `ecs_325` | 1 |
| demo/宿主自定义符号 | `ecs_326` | 1 |
| demo/宿主自定义符号 | `ecs_327` | 1 |
| demo/宿主自定义符号 | `ecs_328` | 1 |
| demo/宿主自定义符号 | `ecs_329` | 1 |
| demo/宿主自定义符号 | `ecs_330` | 1 |
| demo/宿主自定义符号 | `ecs_331` | 1 |
| demo/宿主自定义符号 | `ecs_332` | 1 |
| demo/宿主自定义符号 | `ecs_333` | 1 |
| demo/宿主自定义符号 | `ecs_334` | 1 |
| demo/宿主自定义符号 | `ecs_335` | 1 |
| demo/宿主自定义符号 | `ecs_336` | 1 |
| demo/宿主自定义符号 | `ecs_337` | 1 |
| demo/宿主自定义符号 | `ecs_338` | 1 |
| demo/宿主自定义符号 | `ecs_339` | 1 |
| demo/宿主自定义符号 | `ecs_340` | 1 |
| demo/宿主自定义符号 | `ecs_341` | 1 |
| demo/宿主自定义符号 | `ecs_342` | 1 |
| demo/宿主自定义符号 | `ecs_343` | 1 |
| demo/宿主自定义符号 | `ecs_344` | 1 |
| demo/宿主自定义符号 | `ecs_345` | 1 |
| demo/宿主自定义符号 | `ecs_346` | 1 |
| demo/宿主自定义符号 | `ecs_347` | 1 |
| demo/宿主自定义符号 | `ecs_348` | 1 |
| demo/宿主自定义符号 | `ecs_349` | 1 |
| demo/宿主自定义符号 | `ecs_350` | 1 |
| demo/宿主自定义符号 | `ecs_351` | 1 |
| demo/宿主自定义符号 | `ecs_352` | 1 |
| demo/宿主自定义符号 | `ecs_353` | 1 |
| demo/宿主自定义符号 | `ecs_354` | 1 |
| demo/宿主自定义符号 | `ecs_355` | 1 |
| demo/宿主自定义符号 | `ecs_356` | 1 |
| demo/宿主自定义符号 | `ecs_357` | 1 |
| demo/宿主自定义符号 | `ecs_358` | 1 |
| demo/宿主自定义符号 | `ecs_359` | 1 |
| demo/宿主自定义符号 | `ecs_360` | 1 |
| demo/宿主自定义符号 | `ecs_361` | 1 |
| demo/宿主自定义符号 | `ecs_362` | 1 |
| demo/宿主自定义符号 | `ecs_363` | 1 |
| demo/宿主自定义符号 | `ecs_364` | 1 |
| demo/宿主自定义符号 | `ecs_365` | 1 |
| demo/宿主自定义符号 | `ecs_366` | 1 |
| demo/宿主自定义符号 | `ecs_367` | 1 |
| demo/宿主自定义符号 | `ecs_368` | 1 |
| demo/宿主自定义符号 | `ecs_369` | 1 |
| demo/宿主自定义符号 | `ecs_370` | 1 |
| demo/宿主自定义符号 | `ecs_371` | 1 |
| demo/宿主自定义符号 | `ecs_372` | 1 |
| demo/宿主自定义符号 | `ecs_373` | 1 |
| demo/宿主自定义符号 | `ecs_374` | 1 |
| demo/宿主自定义符号 | `ecs_375` | 1 |
| demo/宿主自定义符号 | `ecs_376` | 1 |
| demo/宿主自定义符号 | `ecs_377` | 1 |
| demo/宿主自定义符号 | `ecs_378` | 1 |
| demo/宿主自定义符号 | `ecs_379` | 1 |
| demo/宿主自定义符号 | `ecs_380` | 1 |
| demo/宿主自定义符号 | `ecs_381` | 1 |
| demo/宿主自定义符号 | `ecs_382` | 1 |
| demo/宿主自定义符号 | `ecs_383` | 1 |
| demo/宿主自定义符号 | `ecs_384` | 1 |
| demo/宿主自定义符号 | `ecs_385` | 1 |
| demo/宿主自定义符号 | `ecs_386` | 1 |
| demo/宿主自定义符号 | `ecs_387` | 1 |
| demo/宿主自定义符号 | `ecs_388` | 1 |
| demo/宿主自定义符号 | `ecs_389` | 1 |
| demo/宿主自定义符号 | `ecs_390` | 1 |
| demo/宿主自定义符号 | `ecs_391` | 1 |
| demo/宿主自定义符号 | `ecs_392` | 1 |
| demo/宿主自定义符号 | `ecs_393` | 1 |
| demo/宿主自定义符号 | `ecs_394` | 1 |
| demo/宿主自定义符号 | `ecs_395` | 1 |
| demo/宿主自定义符号 | `ecs_396` | 1 |
| demo/宿主自定义符号 | `ecs_397` | 1 |
| demo/宿主自定义符号 | `ecs_398` | 1 |
| demo/宿主自定义符号 | `ecs_399` | 1 |
| demo/宿主自定义符号 | `ecs_400` | 1 |
| demo/宿主自定义符号 | `ecs_401` | 1 |
| demo/宿主自定义符号 | `ecs_402` | 1 |
| demo/宿主自定义符号 | `ecs_403` | 1 |
| demo/宿主自定义符号 | `ecs_404` | 1 |
| demo/宿主自定义符号 | `ecs_405` | 1 |
| demo/宿主自定义符号 | `ecs_406` | 1 |
| demo/宿主自定义符号 | `ecs_407` | 1 |
| demo/宿主自定义符号 | `ecs_408` | 1 |
| demo/宿主自定义符号 | `ecs_409` | 1 |
| demo/宿主自定义符号 | `ecs_410` | 1 |
| demo/宿主自定义符号 | `ecs_411` | 1 |
| demo/宿主自定义符号 | `ecs_412` | 1 |
| demo/宿主自定义符号 | `ecs_413` | 1 |
| demo/宿主自定义符号 | `ecs_414` | 1 |
| demo/宿主自定义符号 | `ecs_415` | 1 |
| demo/宿主自定义符号 | `ecs_416` | 1 |
| demo/宿主自定义符号 | `ecs_417` | 1 |
| demo/宿主自定义符号 | `ecs_418` | 1 |
| demo/宿主自定义符号 | `ecs_419` | 1 |
| demo/宿主自定义符号 | `ecs_420` | 1 |
| demo/宿主自定义符号 | `ecs_421` | 1 |
| demo/宿主自定义符号 | `ecs_422` | 1 |
| demo/宿主自定义符号 | `ecs_423` | 1 |
| demo/宿主自定义符号 | `ecs_424` | 1 |
| demo/宿主自定义符号 | `ecs_425` | 1 |
| demo/宿主自定义符号 | `ecs_426` | 1 |
| demo/宿主自定义符号 | `ecs_427` | 1 |
| demo/宿主自定义符号 | `ecs_428` | 1 |
| demo/宿主自定义符号 | `ecs_429` | 1 |
| demo/宿主自定义符号 | `ecs_430` | 1 |
| demo/宿主自定义符号 | `ecs_431` | 1 |
| demo/宿主自定义符号 | `ecs_432` | 1 |
| demo/宿主自定义符号 | `ecs_433` | 1 |
| demo/宿主自定义符号 | `ecs_434` | 1 |
| demo/宿主自定义符号 | `ecs_435` | 1 |
| demo/宿主自定义符号 | `ecs_436` | 1 |
| demo/宿主自定义符号 | `ecs_437` | 1 |
| demo/宿主自定义符号 | `ecs_438` | 1 |
| demo/宿主自定义符号 | `ecs_439` | 1 |
| demo/宿主自定义符号 | `ecs_440` | 1 |
| demo/宿主自定义符号 | `ecs_441` | 1 |
| demo/宿主自定义符号 | `ecs_442` | 1 |
| demo/宿主自定义符号 | `ecs_443` | 1 |
| demo/宿主自定义符号 | `ecs_444` | 1 |
| demo/宿主自定义符号 | `ecs_445` | 1 |
| demo/宿主自定义符号 | `ecs_446` | 1 |
| demo/宿主自定义符号 | `ecs_447` | 1 |
| demo/宿主自定义符号 | `ecs_448` | 1 |
| demo/宿主自定义符号 | `ecs_449` | 1 |
| demo/宿主自定义符号 | `ecs_450` | 1 |
| demo/宿主自定义符号 | `ecs_451` | 1 |
| demo/宿主自定义符号 | `ecs_452` | 1 |
| demo/宿主自定义符号 | `ecs_453` | 1 |
| demo/宿主自定义符号 | `ecs_454` | 1 |
| demo/宿主自定义符号 | `ecs_455` | 1 |
| demo/宿主自定义符号 | `ecs_456` | 1 |
| demo/宿主自定义符号 | `ecs_457` | 1 |
| demo/宿主自定义符号 | `ecs_458` | 1 |
| demo/宿主自定义符号 | `ecs_459` | 1 |
| demo/宿主自定义符号 | `ecs_460` | 1 |
| demo/宿主自定义符号 | `ecs_461` | 1 |
| demo/宿主自定义符号 | `ecs_462` | 1 |
| demo/宿主自定义符号 | `ecs_463` | 1 |
| demo/宿主自定义符号 | `ecs_464` | 1 |
| demo/宿主自定义符号 | `ecs_465` | 1 |
| demo/宿主自定义符号 | `ecs_466` | 1 |
| demo/宿主自定义符号 | `ecs_467` | 1 |
| demo/宿主自定义符号 | `ecs_468` | 1 |
| demo/宿主自定义符号 | `ecs_469` | 1 |
| demo/宿主自定义符号 | `ecs_470` | 1 |
| demo/宿主自定义符号 | `ecs_471` | 1 |
| demo/宿主自定义符号 | `ecs_472` | 1 |
| demo/宿主自定义符号 | `ecs_473` | 1 |
| demo/宿主自定义符号 | `ecs_474` | 1 |
| demo/宿主自定义符号 | `ecs_475` | 1 |
| demo/宿主自定义符号 | `ecs_476` | 1 |
| demo/宿主自定义符号 | `ecs_477` | 1 |
| demo/宿主自定义符号 | `ecs_478` | 1 |
| demo/宿主自定义符号 | `ecs_479` | 1 |
| demo/宿主自定义符号 | `ecs_480` | 1 |
| demo/宿主自定义符号 | `ecs_481` | 1 |
| demo/宿主自定义符号 | `ecs_482` | 1 |
| demo/宿主自定义符号 | `ecs_483` | 1 |
| demo/宿主自定义符号 | `ecs_484` | 1 |
| demo/宿主自定义符号 | `ecs_485` | 1 |
| demo/宿主自定义符号 | `ecs_486` | 1 |
| demo/宿主自定义符号 | `ecs_487` | 1 |
| demo/宿主自定义符号 | `ecs_488` | 1 |
| demo/宿主自定义符号 | `ecs_489` | 1 |
| demo/宿主自定义符号 | `ecs_490` | 1 |
| demo/宿主自定义符号 | `ecs_491` | 1 |
| demo/宿主自定义符号 | `ecs_492` | 1 |
| demo/宿主自定义符号 | `ecs_493` | 1 |
| demo/宿主自定义符号 | `ecs_494` | 1 |
| demo/宿主自定义符号 | `ecs_495` | 1 |
| demo/宿主自定义符号 | `ecs_496` | 1 |
| demo/宿主自定义符号 | `ecs_497` | 1 |
| demo/宿主自定义符号 | `ecs_498` | 1 |
| demo/宿主自定义符号 | `ecs_499` | 1 |
| demo/宿主自定义符号 | `ecs_500` | 1 |
| demo/宿主自定义符号 | `ecs_501` | 1 |
| demo/宿主自定义符号 | `ecs_502` | 1 |
| demo/宿主自定义符号 | `ecs_503` | 1 |
| demo/宿主自定义符号 | `ecs_504` | 1 |
| demo/宿主自定义符号 | `ecs_505` | 1 |
| demo/宿主自定义符号 | `ecs_506` | 1 |
| demo/宿主自定义符号 | `ecs_507` | 1 |
| demo/宿主自定义符号 | `ecs_508` | 1 |
| demo/宿主自定义符号 | `ecs_509` | 1 |
| demo/宿主自定义符号 | `ecs_510` | 1 |
| demo/宿主自定义符号 | `ecs_511` | 1 |
| demo/宿主自定义符号 | `ecs_512` | 1 |
| demo/宿主自定义符号 | `ecs_513` | 1 |
| demo/宿主自定义符号 | `ecs_514` | 1 |
| demo/宿主自定义符号 | `ecs_515` | 1 |
| demo/宿主自定义符号 | `ecs_516` | 1 |
| demo/宿主自定义符号 | `ecs_517` | 1 |
| demo/宿主自定义符号 | `ecs_518` | 1 |
| demo/宿主自定义符号 | `ecs_519` | 1 |
| demo/宿主自定义符号 | `ecs_520` | 1 |
| demo/宿主自定义符号 | `ecs_521` | 1 |
| demo/宿主自定义符号 | `ecs_522` | 1 |
| demo/宿主自定义符号 | `ecs_523` | 1 |
| demo/宿主自定义符号 | `ecs_524` | 1 |
| demo/宿主自定义符号 | `ecs_525` | 1 |
| demo/宿主自定义符号 | `ecs_526` | 1 |
| demo/宿主自定义符号 | `ecs_527` | 1 |
| demo/宿主自定义符号 | `ecs_528` | 1 |
| demo/宿主自定义符号 | `ecs_529` | 1 |
| demo/宿主自定义符号 | `ecs_530` | 1 |
| demo/宿主自定义符号 | `ecs_531` | 1 |
| demo/宿主自定义符号 | `ecs_532` | 1 |
| demo/宿主自定义符号 | `ecs_533` | 1 |
| demo/宿主自定义符号 | `ecs_534` | 1 |
| demo/宿主自定义符号 | `ecs_535` | 1 |
| demo/宿主自定义符号 | `ecs_536` | 1 |
| demo/宿主自定义符号 | `ecs_537` | 1 |
| demo/宿主自定义符号 | `ecs_538` | 1 |
| demo/宿主自定义符号 | `ecs_539` | 1 |
| demo/宿主自定义符号 | `ecs_540` | 1 |
| demo/宿主自定义符号 | `ecs_541` | 1 |
| demo/宿主自定义符号 | `ecs_542` | 1 |
| demo/宿主自定义符号 | `ecs_543` | 1 |
| demo/宿主自定义符号 | `ecs_544` | 1 |
| demo/宿主自定义符号 | `ecs_545` | 1 |
| demo/宿主自定义符号 | `ecs_546` | 1 |
| demo/宿主自定义符号 | `ecs_547` | 1 |
| demo/宿主自定义符号 | `ecs_548` | 1 |
| demo/宿主自定义符号 | `ecs_549` | 1 |
| demo/宿主自定义符号 | `ecs_550` | 1 |
| demo/宿主自定义符号 | `ecs_551` | 1 |
| demo/宿主自定义符号 | `ecs_552` | 1 |
| demo/宿主自定义符号 | `ecs_553` | 1 |
| demo/宿主自定义符号 | `ecs_554` | 1 |
| demo/宿主自定义符号 | `ecs_555` | 1 |
| demo/宿主自定义符号 | `ecs_556` | 1 |
| demo/宿主自定义符号 | `ecs_557` | 1 |
| demo/宿主自定义符号 | `ecs_558` | 1 |
| demo/宿主自定义符号 | `ecs_559` | 1 |
| demo/宿主自定义符号 | `ecs_560` | 1 |
| demo/宿主自定义符号 | `ecs_561` | 1 |
| demo/宿主自定义符号 | `ecs_562` | 1 |
| demo/宿主自定义符号 | `ecs_563` | 1 |
| demo/宿主自定义符号 | `ecs_564` | 1 |
| demo/宿主自定义符号 | `ecs_565` | 1 |
| demo/宿主自定义符号 | `ecs_566` | 1 |
| demo/宿主自定义符号 | `ecs_567` | 1 |
| demo/宿主自定义符号 | `ecs_568` | 1 |
| demo/宿主自定义符号 | `ecs_569` | 1 |
| demo/宿主自定义符号 | `ecs_570` | 1 |
| demo/宿主自定义符号 | `ecs_571` | 1 |
| demo/宿主自定义符号 | `ecs_572` | 1 |
| demo/宿主自定义符号 | `ecs_573` | 1 |
| demo/宿主自定义符号 | `ecs_574` | 1 |
| demo/宿主自定义符号 | `ecs_575` | 1 |
| demo/宿主自定义符号 | `ecs_576` | 1 |
| demo/宿主自定义符号 | `ecs_577` | 1 |
| demo/宿主自定义符号 | `ecs_578` | 1 |
| demo/宿主自定义符号 | `ecs_579` | 1 |
| demo/宿主自定义符号 | `ecs_580` | 1 |
| demo/宿主自定义符号 | `ecs_581` | 1 |
| demo/宿主自定义符号 | `ecs_582` | 1 |
| demo/宿主自定义符号 | `ecs_583` | 1 |
| demo/宿主自定义符号 | `ecs_584` | 1 |
| demo/宿主自定义符号 | `ecs_585` | 1 |
| demo/宿主自定义符号 | `ecs_586` | 1 |
| demo/宿主自定义符号 | `ecs_587` | 1 |
| demo/宿主自定义符号 | `ecs_588` | 1 |
| demo/宿主自定义符号 | `ecs_589` | 1 |
| demo/宿主自定义符号 | `ecs_590` | 1 |
| demo/宿主自定义符号 | `ecs_591` | 1 |
| demo/宿主自定义符号 | `ecs_592` | 1 |
| demo/宿主自定义符号 | `ecs_593` | 1 |
| demo/宿主自定义符号 | `ecs_594` | 1 |
| demo/宿主自定义符号 | `ecs_595` | 1 |
| demo/宿主自定义符号 | `ecs_596` | 1 |
| demo/宿主自定义符号 | `ecs_597` | 1 |
| demo/宿主自定义符号 | `ecs_598` | 1 |
| demo/宿主自定义符号 | `ecs_599` | 1 |
| demo/宿主自定义符号 | `ecs_600` | 1 |
| demo/宿主自定义符号 | `ecs_601` | 1 |
| demo/宿主自定义符号 | `ecs_602` | 1 |
| demo/宿主自定义符号 | `ecs_603` | 1 |
| demo/宿主自定义符号 | `ecs_604` | 1 |
| demo/宿主自定义符号 | `ecs_605` | 1 |
| demo/宿主自定义符号 | `ecs_606` | 1 |
| demo/宿主自定义符号 | `ecs_607` | 1 |
| demo/宿主自定义符号 | `ecs_608` | 1 |
| demo/宿主自定义符号 | `ecs_609` | 1 |
| demo/宿主自定义符号 | `ecs_610` | 1 |
| demo/宿主自定义符号 | `ecs_611` | 1 |
| demo/宿主自定义符号 | `ecs_612` | 1 |
| demo/宿主自定义符号 | `ecs_613` | 1 |
| demo/宿主自定义符号 | `ecs_614` | 1 |
| demo/宿主自定义符号 | `ecs_615` | 1 |
| demo/宿主自定义符号 | `ecs_616` | 1 |
| demo/宿主自定义符号 | `ecs_617` | 1 |
| demo/宿主自定义符号 | `ecs_618` | 1 |
| demo/宿主自定义符号 | `ecs_619` | 1 |
| demo/宿主自定义符号 | `ecs_620` | 1 |
| demo/宿主自定义符号 | `ecs_621` | 1 |
| demo/宿主自定义符号 | `ecs_622` | 1 |
| demo/宿主自定义符号 | `ecs_623` | 1 |
| demo/宿主自定义符号 | `ecs_624` | 1 |
| demo/宿主自定义符号 | `ecs_625` | 1 |
| demo/宿主自定义符号 | `ecs_626` | 1 |
| demo/宿主自定义符号 | `ecs_627` | 1 |
| demo/宿主自定义符号 | `ecs_628` | 1 |
| demo/宿主自定义符号 | `ecs_629` | 1 |
| demo/宿主自定义符号 | `ecs_630` | 1 |
| demo/宿主自定义符号 | `ecs_631` | 1 |
| demo/宿主自定义符号 | `ecs_632` | 1 |
| demo/宿主自定义符号 | `ecs_633` | 1 |
| demo/宿主自定义符号 | `ecs_634` | 1 |
| demo/宿主自定义符号 | `ecs_635` | 1 |
| demo/宿主自定义符号 | `ecs_636` | 1 |
| demo/宿主自定义符号 | `ecs_637` | 1 |
| demo/宿主自定义符号 | `ecs_638` | 1 |
| demo/宿主自定义符号 | `ecs_639` | 1 |
| demo/宿主自定义符号 | `ecs_640` | 1 |
| demo/宿主自定义符号 | `ecs_641` | 1 |
| demo/宿主自定义符号 | `ecs_642` | 1 |
| demo/宿主自定义符号 | `ecs_643` | 1 |
| demo/宿主自定义符号 | `ecs_644` | 1 |
| demo/宿主自定义符号 | `ecs_645` | 1 |
| demo/宿主自定义符号 | `ecs_646` | 1 |
| demo/宿主自定义符号 | `ecs_647` | 1 |
| demo/宿主自定义符号 | `ecs_648` | 1 |
| demo/宿主自定义符号 | `ecs_649` | 1 |
| demo/宿主自定义符号 | `ecs_650` | 1 |
| demo/宿主自定义符号 | `ecs_651` | 1 |
| demo/宿主自定义符号 | `ecs_652` | 1 |
| demo/宿主自定义符号 | `ecs_653` | 1 |
| demo/宿主自定义符号 | `ecs_654` | 1 |
| demo/宿主自定义符号 | `ecs_655` | 1 |
| demo/宿主自定义符号 | `ecs_656` | 1 |
| demo/宿主自定义符号 | `ecs_657` | 1 |
| demo/宿主自定义符号 | `ecs_658` | 1 |
| demo/宿主自定义符号 | `ecs_659` | 1 |
| demo/宿主自定义符号 | `ecs_660` | 1 |
| demo/宿主自定义符号 | `ecs_661` | 1 |
| demo/宿主自定义符号 | `ecs_662` | 1 |
| demo/宿主自定义符号 | `ecs_663` | 1 |
| demo/宿主自定义符号 | `ecs_664` | 1 |
| demo/宿主自定义符号 | `ecs_665` | 1 |
| demo/宿主自定义符号 | `ecs_666` | 1 |
| demo/宿主自定义符号 | `ecs_667` | 1 |
| demo/宿主自定义符号 | `ecs_668` | 1 |
| demo/宿主自定义符号 | `ecs_669` | 1 |
| demo/宿主自定义符号 | `ecs_670` | 1 |
| demo/宿主自定义符号 | `ecs_671` | 1 |
| demo/宿主自定义符号 | `ecs_672` | 1 |
| demo/宿主自定义符号 | `ecs_673` | 1 |
| demo/宿主自定义符号 | `ecs_674` | 1 |
| demo/宿主自定义符号 | `ecs_675` | 1 |
| demo/宿主自定义符号 | `ecs_676` | 1 |
| demo/宿主自定义符号 | `ecs_677` | 1 |
| demo/宿主自定义符号 | `ecs_678` | 1 |
| demo/宿主自定义符号 | `ecs_679` | 1 |
| demo/宿主自定义符号 | `ecs_680` | 1 |
| demo/宿主自定义符号 | `ecs_681` | 1 |
| demo/宿主自定义符号 | `ecs_682` | 1 |
| demo/宿主自定义符号 | `ecs_683` | 1 |
| demo/宿主自定义符号 | `ecs_684` | 1 |
| demo/宿主自定义符号 | `ecs_685` | 1 |
| demo/宿主自定义符号 | `ecs_686` | 1 |
| demo/宿主自定义符号 | `ecs_687` | 1 |
| demo/宿主自定义符号 | `ecs_688` | 1 |
| demo/宿主自定义符号 | `ecs_689` | 1 |
| demo/宿主自定义符号 | `ecs_690` | 1 |
| demo/宿主自定义符号 | `ecs_691` | 1 |
| demo/宿主自定义符号 | `ecs_692` | 1 |
| demo/宿主自定义符号 | `ecs_693` | 1 |
| demo/宿主自定义符号 | `ecs_694` | 1 |
| demo/宿主自定义符号 | `ecs_695` | 1 |
| demo/宿主自定义符号 | `ecs_696` | 1 |
| demo/宿主自定义符号 | `ecs_697` | 1 |
| demo/宿主自定义符号 | `ecs_698` | 1 |
| demo/宿主自定义符号 | `ecs_699` | 1 |
| demo/宿主自定义符号 | `ecs_700` | 1 |
| demo/宿主自定义符号 | `ecs_701` | 1 |
| demo/宿主自定义符号 | `ecs_702` | 1 |
| demo/宿主自定义符号 | `ecs_703` | 1 |
| demo/宿主自定义符号 | `ecs_704` | 1 |
| demo/宿主自定义符号 | `ecs_705` | 1 |
| demo/宿主自定义符号 | `ecs_706` | 1 |
| demo/宿主自定义符号 | `ecs_707` | 1 |
| demo/宿主自定义符号 | `ecs_708` | 1 |
| demo/宿主自定义符号 | `ecs_709` | 1 |
| demo/宿主自定义符号 | `ecs_710` | 1 |
| demo/宿主自定义符号 | `ecs_711` | 1 |
| demo/宿主自定义符号 | `ecs_712` | 1 |
| demo/宿主自定义符号 | `ecs_713` | 1 |
| demo/宿主自定义符号 | `ecs_714` | 1 |
| demo/宿主自定义符号 | `ecs_715` | 1 |
| demo/宿主自定义符号 | `ecs_716` | 1 |
| demo/宿主自定义符号 | `ecs_717` | 1 |
| demo/宿主自定义符号 | `ecs_718` | 1 |
| demo/宿主自定义符号 | `ecs_719` | 1 |
| demo/宿主自定义符号 | `ecs_720` | 1 |
| demo/宿主自定义符号 | `ecs_721` | 1 |
| demo/宿主自定义符号 | `ecs_722` | 1 |
| demo/宿主自定义符号 | `ecs_723` | 1 |
| demo/宿主自定义符号 | `ecs_724` | 1 |
| demo/宿主自定义符号 | `ecs_725` | 1 |
| demo/宿主自定义符号 | `ecs_726` | 1 |
| demo/宿主自定义符号 | `ecs_727` | 1 |
| demo/宿主自定义符号 | `ecs_728` | 1 |
| demo/宿主自定义符号 | `ecs_729` | 1 |
| demo/宿主自定义符号 | `ecs_730` | 1 |
| demo/宿主自定义符号 | `ecs_731` | 1 |
| demo/宿主自定义符号 | `ecs_732` | 1 |
| demo/宿主自定义符号 | `ecs_733` | 1 |
| demo/宿主自定义符号 | `ecs_734` | 1 |
| demo/宿主自定义符号 | `ecs_735` | 1 |
| demo/宿主自定义符号 | `ecs_736` | 1 |
| demo/宿主自定义符号 | `ecs_737` | 1 |
| demo/宿主自定义符号 | `ecs_738` | 1 |
| demo/宿主自定义符号 | `ecs_739` | 1 |
| demo/宿主自定义符号 | `ecs_740` | 1 |
| demo/宿主自定义符号 | `ecs_741` | 1 |
| demo/宿主自定义符号 | `ecs_742` | 1 |
| demo/宿主自定义符号 | `ecs_743` | 1 |
| demo/宿主自定义符号 | `ecs_744` | 1 |
| demo/宿主自定义符号 | `ecs_745` | 1 |
| demo/宿主自定义符号 | `ecs_746` | 1 |
| demo/宿主自定义符号 | `ecs_747` | 1 |
| demo/宿主自定义符号 | `ecs_748` | 1 |
| demo/宿主自定义符号 | `ecs_749` | 1 |
| demo/宿主自定义符号 | `ecs_750` | 1 |
| demo/宿主自定义符号 | `ecs_751` | 1 |
| demo/宿主自定义符号 | `ecs_752` | 1 |
| demo/宿主自定义符号 | `ecs_753` | 1 |
| demo/宿主自定义符号 | `ecs_754` | 1 |
| demo/宿主自定义符号 | `ecs_755` | 1 |
| demo/宿主自定义符号 | `ecs_756` | 1 |
| demo/宿主自定义符号 | `ecs_757` | 1 |
| demo/宿主自定义符号 | `ecs_758` | 1 |
| demo/宿主自定义符号 | `ecs_759` | 1 |
| demo/宿主自定义符号 | `ecs_760` | 1 |
| demo/宿主自定义符号 | `ecs_761` | 1 |
| demo/宿主自定义符号 | `ecs_762` | 1 |
| demo/宿主自定义符号 | `ecs_763` | 1 |
| demo/宿主自定义符号 | `ecs_764` | 1 |
| demo/宿主自定义符号 | `ecs_765` | 1 |
| demo/宿主自定义符号 | `ecs_766` | 1 |
| demo/宿主自定义符号 | `ecs_767` | 1 |
| demo/宿主自定义符号 | `ecs_768` | 1 |
| demo/宿主自定义符号 | `ecs_769` | 1 |
| demo/宿主自定义符号 | `ecs_770` | 1 |
| demo/宿主自定义符号 | `ecs_771` | 1 |
| demo/宿主自定义符号 | `ecs_772` | 1 |
| demo/宿主自定义符号 | `ecs_773` | 1 |
| demo/宿主自定义符号 | `ecs_774` | 1 |
| demo/宿主自定义符号 | `ecs_775` | 1 |
| demo/宿主自定义符号 | `ecs_776` | 1 |
| demo/宿主自定义符号 | `ecs_777` | 1 |
| demo/宿主自定义符号 | `ecs_778` | 1 |
| demo/宿主自定义符号 | `ecs_779` | 1 |
| demo/宿主自定义符号 | `ecs_780` | 1 |
| demo/宿主自定义符号 | `ecs_781` | 1 |
| demo/宿主自定义符号 | `ecs_782` | 1 |
| demo/宿主自定义符号 | `ecs_783` | 1 |
| demo/宿主自定义符号 | `ecs_784` | 1 |
| demo/宿主自定义符号 | `ecs_785` | 1 |
| demo/宿主自定义符号 | `ecs_786` | 1 |
| demo/宿主自定义符号 | `ecs_787` | 1 |
| demo/宿主自定义符号 | `ecs_788` | 1 |
| demo/宿主自定义符号 | `ecs_789` | 1 |
| demo/宿主自定义符号 | `ecs_790` | 1 |
| demo/宿主自定义符号 | `ecs_791` | 1 |
| demo/宿主自定义符号 | `ecs_792` | 1 |
| demo/宿主自定义符号 | `ecs_793` | 1 |
| demo/宿主自定义符号 | `ecs_794` | 1 |
| demo/宿主自定义符号 | `ecs_795` | 1 |
| demo/宿主自定义符号 | `ecs_796` | 1 |
| demo/宿主自定义符号 | `ecs_797` | 1 |
| demo/宿主自定义符号 | `ecs_798` | 1 |
| demo/宿主自定义符号 | `ecs_799` | 1 |
| demo/宿主自定义符号 | `ecs_800` | 1 |
| demo/宿主自定义符号 | `ecs_801` | 1 |
| demo/宿主自定义符号 | `ecs_802` | 1 |
| demo/宿主自定义符号 | `ecs_803` | 1 |
| demo/宿主自定义符号 | `ecs_804` | 1 |
| demo/宿主自定义符号 | `ecs_805` | 1 |
| demo/宿主自定义符号 | `ecs_806` | 1 |
| demo/宿主自定义符号 | `ecs_807` | 1 |
| demo/宿主自定义符号 | `ecs_808` | 1 |
| demo/宿主自定义符号 | `ecs_809` | 1 |
| demo/宿主自定义符号 | `ecs_810` | 1 |
| demo/宿主自定义符号 | `ecs_811` | 1 |
| demo/宿主自定义符号 | `ecs_812` | 1 |
| demo/宿主自定义符号 | `ecs_813` | 1 |
| demo/宿主自定义符号 | `ecs_814` | 1 |
| demo/宿主自定义符号 | `ecs_815` | 1 |
| demo/宿主自定义符号 | `ecs_816` | 1 |
| demo/宿主自定义符号 | `ecs_817` | 1 |
| demo/宿主自定义符号 | `ecs_818` | 1 |
| demo/宿主自定义符号 | `ecs_819` | 1 |
| demo/宿主自定义符号 | `ecs_820` | 1 |
| demo/宿主自定义符号 | `ecs_821` | 1 |
| demo/宿主自定义符号 | `ecs_822` | 1 |
| demo/宿主自定义符号 | `ecs_823` | 1 |
| demo/宿主自定义符号 | `ecs_824` | 1 |
| demo/宿主自定义符号 | `ecs_825` | 1 |
| demo/宿主自定义符号 | `ecs_826` | 1 |
| demo/宿主自定义符号 | `ecs_827` | 1 |
| demo/宿主自定义符号 | `ecs_828` | 1 |
| demo/宿主自定义符号 | `ecs_829` | 1 |
| demo/宿主自定义符号 | `ecs_830` | 1 |
| demo/宿主自定义符号 | `ecs_831` | 1 |
| demo/宿主自定义符号 | `ecs_832` | 1 |
| demo/宿主自定义符号 | `ecs_833` | 1 |
| demo/宿主自定义符号 | `ecs_834` | 1 |
| demo/宿主自定义符号 | `ecs_835` | 1 |
| demo/宿主自定义符号 | `ecs_836` | 1 |
| demo/宿主自定义符号 | `ecs_837` | 1 |
| demo/宿主自定义符号 | `ecs_838` | 1 |
| demo/宿主自定义符号 | `ecs_839` | 1 |
| demo/宿主自定义符号 | `ecs_840` | 1 |
| demo/宿主自定义符号 | `ecs_841` | 1 |
| demo/宿主自定义符号 | `ecs_842` | 1 |
| demo/宿主自定义符号 | `ecs_843` | 1 |
| demo/宿主自定义符号 | `ecs_844` | 1 |
| demo/宿主自定义符号 | `ecs_845` | 1 |
| demo/宿主自定义符号 | `ecs_846` | 1 |
| demo/宿主自定义符号 | `ecs_847` | 1 |
| demo/宿主自定义符号 | `ecs_848` | 1 |
| demo/宿主自定义符号 | `ecs_849` | 1 |
| demo/宿主自定义符号 | `ecs_850` | 1 |
| demo/宿主自定义符号 | `ecs_851` | 1 |
| demo/宿主自定义符号 | `ecs_852` | 1 |
| demo/宿主自定义符号 | `ecs_853` | 1 |
| demo/宿主自定义符号 | `ecs_854` | 1 |
| demo/宿主自定义符号 | `ecs_855` | 1 |
| demo/宿主自定义符号 | `ecs_856` | 1 |
| demo/宿主自定义符号 | `ecs_857` | 1 |
| demo/宿主自定义符号 | `ecs_858` | 1 |
| demo/宿主自定义符号 | `ecs_859` | 1 |
| demo/宿主自定义符号 | `ecs_860` | 1 |
| demo/宿主自定义符号 | `ecs_861` | 1 |
| demo/宿主自定义符号 | `ecs_862` | 1 |
| demo/宿主自定义符号 | `ecs_863` | 1 |
| demo/宿主自定义符号 | `ecs_864` | 1 |
| demo/宿主自定义符号 | `ecs_865` | 1 |
| demo/宿主自定义符号 | `ecs_866` | 1 |
| demo/宿主自定义符号 | `ecs_867` | 1 |
| demo/宿主自定义符号 | `ecs_868` | 1 |
| demo/宿主自定义符号 | `ecs_869` | 1 |
| demo/宿主自定义符号 | `ecs_870` | 1 |
| demo/宿主自定义符号 | `ecs_871` | 1 |
| demo/宿主自定义符号 | `ecs_872` | 1 |
| demo/宿主自定义符号 | `ecs_873` | 1 |
| demo/宿主自定义符号 | `ecs_874` | 1 |
| demo/宿主自定义符号 | `ecs_875` | 1 |
| demo/宿主自定义符号 | `ecs_876` | 1 |
| demo/宿主自定义符号 | `ecs_877` | 1 |
| demo/宿主自定义符号 | `ecs_878` | 1 |
| demo/宿主自定义符号 | `ecs_879` | 1 |
| demo/宿主自定义符号 | `ecs_880` | 1 |
| demo/宿主自定义符号 | `ecs_881` | 1 |
| demo/宿主自定义符号 | `ecs_882` | 1 |
| demo/宿主自定义符号 | `ecs_883` | 1 |
| demo/宿主自定义符号 | `ecs_884` | 1 |
| demo/宿主自定义符号 | `ecs_885` | 1 |
| demo/宿主自定义符号 | `ecs_886` | 1 |
| demo/宿主自定义符号 | `ecs_887` | 1 |
| demo/宿主自定义符号 | `ecs_888` | 1 |
| demo/宿主自定义符号 | `ecs_889` | 1 |
| demo/宿主自定义符号 | `ecs_890` | 1 |
| demo/宿主自定义符号 | `ecs_891` | 1 |
| demo/宿主自定义符号 | `ecs_892` | 1 |
| demo/宿主自定义符号 | `ecs_893` | 1 |
| demo/宿主自定义符号 | `ecs_894` | 1 |
| demo/宿主自定义符号 | `ecs_895` | 1 |
| demo/宿主自定义符号 | `ecs_896` | 1 |
| demo/宿主自定义符号 | `ecs_897` | 1 |
| demo/宿主自定义符号 | `ecs_898` | 1 |
| demo/宿主自定义符号 | `ecs_899` | 1 |
| demo/宿主自定义符号 | `ecs_900` | 1 |
| demo/宿主自定义符号 | `ecs_901` | 1 |
| demo/宿主自定义符号 | `ecs_902` | 1 |
| demo/宿主自定义符号 | `ecs_903` | 1 |
| demo/宿主自定义符号 | `ecs_904` | 1 |
| demo/宿主自定义符号 | `ecs_905` | 1 |
| demo/宿主自定义符号 | `ecs_906` | 1 |
| demo/宿主自定义符号 | `ecs_907` | 1 |
| demo/宿主自定义符号 | `ecs_908` | 1 |
| demo/宿主自定义符号 | `ecs_909` | 1 |
| demo/宿主自定义符号 | `ecs_910` | 1 |
| demo/宿主自定义符号 | `ecs_911` | 1 |
| demo/宿主自定义符号 | `ecs_912` | 1 |
| demo/宿主自定义符号 | `ecs_913` | 1 |
| demo/宿主自定义符号 | `ecs_914` | 1 |
| demo/宿主自定义符号 | `ecs_915` | 1 |
| demo/宿主自定义符号 | `ecs_916` | 1 |
| demo/宿主自定义符号 | `ecs_917` | 1 |
| demo/宿主自定义符号 | `ecs_918` | 1 |
| demo/宿主自定义符号 | `ecs_919` | 1 |
| demo/宿主自定义符号 | `ecs_920` | 1 |
| demo/宿主自定义符号 | `ecs_921` | 1 |
| demo/宿主自定义符号 | `ecs_922` | 1 |
| demo/宿主自定义符号 | `ecs_923` | 1 |
| demo/宿主自定义符号 | `ecs_924` | 1 |
| demo/宿主自定义符号 | `ecs_925` | 1 |
| demo/宿主自定义符号 | `ecs_926` | 1 |
| demo/宿主自定义符号 | `ecs_927` | 1 |
| demo/宿主自定义符号 | `ecs_928` | 1 |
| demo/宿主自定义符号 | `ecs_929` | 1 |
| demo/宿主自定义符号 | `ecs_930` | 1 |
| demo/宿主自定义符号 | `ecs_931` | 1 |
| demo/宿主自定义符号 | `ecs_932` | 1 |
| demo/宿主自定义符号 | `ecs_933` | 1 |
| demo/宿主自定义符号 | `ecs_934` | 1 |
| demo/宿主自定义符号 | `ecs_935` | 1 |
| demo/宿主自定义符号 | `ecs_936` | 1 |
| demo/宿主自定义符号 | `ecs_937` | 1 |
| demo/宿主自定义符号 | `ecs_938` | 1 |
| demo/宿主自定义符号 | `ecs_939` | 1 |
| demo/宿主自定义符号 | `ecs_940` | 1 |
| demo/宿主自定义符号 | `ecs_941` | 1 |
| demo/宿主自定义符号 | `ecs_942` | 1 |
| demo/宿主自定义符号 | `ecs_943` | 1 |
| demo/宿主自定义符号 | `ecs_944` | 1 |
| demo/宿主自定义符号 | `ecs_945` | 1 |
| demo/宿主自定义符号 | `ecs_946` | 1 |
| demo/宿主自定义符号 | `ecs_947` | 1 |
| demo/宿主自定义符号 | `ecs_948` | 1 |
| demo/宿主自定义符号 | `ecs_949` | 1 |
| demo/宿主自定义符号 | `ecs_950` | 1 |
| demo/宿主自定义符号 | `ecs_951` | 1 |
| demo/宿主自定义符号 | `ecs_952` | 1 |
| demo/宿主自定义符号 | `ecs_953` | 1 |
| demo/宿主自定义符号 | `ecs_954` | 1 |
| demo/宿主自定义符号 | `ecs_955` | 1 |
| demo/宿主自定义符号 | `ecs_956` | 1 |
| demo/宿主自定义符号 | `ecs_957` | 1 |
| demo/宿主自定义符号 | `ecs_958` | 1 |
| demo/宿主自定义符号 | `ecs_959` | 1 |
| demo/宿主自定义符号 | `ecs_960` | 1 |
| demo/宿主自定义符号 | `ecs_961` | 1 |
| demo/宿主自定义符号 | `ecs_962` | 1 |
| demo/宿主自定义符号 | `ecs_963` | 1 |
| demo/宿主自定义符号 | `ecs_964` | 1 |
| demo/宿主自定义符号 | `ecs_965` | 1 |
| demo/宿主自定义符号 | `ecs_966` | 1 |
| demo/宿主自定义符号 | `ecs_967` | 1 |
| demo/宿主自定义符号 | `ecs_968` | 1 |
| demo/宿主自定义符号 | `ecs_969` | 1 |
| demo/宿主自定义符号 | `ecs_970` | 1 |
| demo/宿主自定义符号 | `ecs_971` | 1 |
| demo/宿主自定义符号 | `ecs_972` | 1 |
| demo/宿主自定义符号 | `ecs_973` | 1 |
| demo/宿主自定义符号 | `ecs_974` | 1 |
| demo/宿主自定义符号 | `ecs_975` | 1 |
| demo/宿主自定义符号 | `ecs_976` | 1 |
| demo/宿主自定义符号 | `ecs_977` | 1 |
| demo/宿主自定义符号 | `ecs_978` | 1 |
| demo/宿主自定义符号 | `ecs_979` | 1 |
| demo/宿主自定义符号 | `ecs_980` | 1 |
| demo/宿主自定义符号 | `ecs_981` | 1 |
| demo/宿主自定义符号 | `ecs_982` | 1 |
| demo/宿主自定义符号 | `ecs_983` | 1 |
| demo/宿主自定义符号 | `ecs_984` | 1 |
| demo/宿主自定义符号 | `ecs_985` | 1 |
| demo/宿主自定义符号 | `ecs_986` | 1 |
| demo/宿主自定义符号 | `ecs_987` | 1 |
| demo/宿主自定义符号 | `ecs_988` | 1 |
| demo/宿主自定义符号 | `ecs_989` | 1 |
| demo/宿主自定义符号 | `ecs_990` | 1 |
| demo/宿主自定义符号 | `ecs_991` | 1 |
| demo/宿主自定义符号 | `ecs_992` | 1 |
| demo/宿主自定义符号 | `ecs_993` | 1 |
| demo/宿主自定义符号 | `ecs_994` | 1 |
| demo/宿主自定义符号 | `ecs_995` | 1 |
| demo/宿主自定义符号 | `ecs_996` | 1 |
| demo/宿主自定义符号 | `ecs_997` | 1 |
| demo/宿主自定义符号 | `ecs_998` | 1 |
| demo/宿主自定义符号 | `ecs_999` | 1 |
| demo/宿主自定义符号 | `ecs_1000` | 1 |
| demo/宿主自定义符号 | `ecs_1001` | 1 |
| demo/宿主自定义符号 | `ecs_1002` | 1 |
| demo/宿主自定义符号 | `ecs_1003` | 1 |
| demo/宿主自定义符号 | `ecs_1004` | 1 |
| demo/宿主自定义符号 | `ecs_1005` | 1 |
| demo/宿主自定义符号 | `ecs_1006` | 1 |
| demo/宿主自定义符号 | `ecs_1007` | 1 |
| demo/宿主自定义符号 | `ecs_1008` | 1 |
| demo/宿主自定义符号 | `ecs_1009` | 1 |
| demo/宿主自定义符号 | `ecs_1010` | 1 |
| demo/宿主自定义符号 | `ecs_1011` | 1 |
| demo/宿主自定义符号 | `ecs_1012` | 1 |
| demo/宿主自定义符号 | `ecs_1013` | 1 |
| demo/宿主自定义符号 | `ecs_1014` | 1 |
| demo/宿主自定义符号 | `ecs_1015` | 1 |
| demo/宿主自定义符号 | `ecs_1016` | 1 |
| demo/宿主自定义符号 | `ecs_1017` | 1 |
| demo/宿主自定义符号 | `ecs_1018` | 1 |
| demo/宿主自定义符号 | `ecs_1019` | 1 |
| demo/宿主自定义符号 | `ecs_1020` | 1 |
| demo/宿主自定义符号 | `ecs_1021` | 1 |
| demo/宿主自定义符号 | `ecs_1022` | 1 |
| demo/宿主自定义符号 | `ecs_1023` | 1 |
| demo/宿主自定义符号 | `ecs_1024` | 1 |
| demo/宿主自定义符号 | `ecs_1025` | 1 |
| demo/宿主自定义符号 | `ecs_1026` | 1 |
| demo/宿主自定义符号 | `ecs_1027` | 1 |
| demo/宿主自定义符号 | `ecs_1028` | 1 |
| demo/宿主自定义符号 | `ecs_1029` | 1 |
| demo/宿主自定义符号 | `ecs_1030` | 1 |
| demo/宿主自定义符号 | `ecs_1031` | 1 |
| demo/宿主自定义符号 | `ecs_1032` | 1 |
| demo/宿主自定义符号 | `ecs_1033` | 1 |
| demo/宿主自定义符号 | `ecs_1034` | 1 |
| demo/宿主自定义符号 | `ecs_1035` | 1 |
| demo/宿主自定义符号 | `ecs_1036` | 1 |
| demo/宿主自定义符号 | `ecs_1037` | 1 |
| demo/宿主自定义符号 | `ecs_1038` | 1 |
| demo/宿主自定义符号 | `ecs_1039` | 1 |
| demo/宿主自定义符号 | `ecs_1040` | 1 |
| demo/宿主自定义符号 | `ecs_1041` | 1 |
| demo/宿主自定义符号 | `ecs_1042` | 1 |
| demo/宿主自定义符号 | `ecs_1043` | 1 |
| demo/宿主自定义符号 | `ecs_1044` | 1 |
| demo/宿主自定义符号 | `ecs_1045` | 1 |
| demo/宿主自定义符号 | `ecs_1046` | 1 |
| demo/宿主自定义符号 | `ecs_1047` | 1 |
| demo/宿主自定义符号 | `ecs_1048` | 1 |
| demo/宿主自定义符号 | `ecs_1049` | 1 |
| demo/宿主自定义符号 | `ecs_1050` | 1 |
| demo/宿主自定义符号 | `ecs_1051` | 1 |
| demo/宿主自定义符号 | `ecs_1052` | 1 |
| demo/宿主自定义符号 | `ecs_1053` | 1 |
| demo/宿主自定义符号 | `ecs_1054` | 1 |
| demo/宿主自定义符号 | `ecs_1055` | 1 |
| demo/宿主自定义符号 | `ecs_1056` | 1 |
| demo/宿主自定义符号 | `ecs_1057` | 1 |
| demo/宿主自定义符号 | `ecs_1058` | 1 |
| demo/宿主自定义符号 | `ecs_1059` | 1 |
| demo/宿主自定义符号 | `ecs_1060` | 1 |
| demo/宿主自定义符号 | `ecs_1061` | 1 |
| demo/宿主自定义符号 | `ecs_1062` | 1 |
| demo/宿主自定义符号 | `ecs_1063` | 1 |
| demo/宿主自定义符号 | `ecs_1064` | 1 |
| demo/宿主自定义符号 | `ecs_1065` | 1 |
| demo/宿主自定义符号 | `ecs_1066` | 1 |
| demo/宿主自定义符号 | `ecs_1067` | 1 |
| demo/宿主自定义符号 | `ecs_1068` | 1 |
| demo/宿主自定义符号 | `ecs_1069` | 1 |
| demo/宿主自定义符号 | `ecs_1070` | 1 |
| demo/宿主自定义符号 | `ecs_1071` | 1 |
| demo/宿主自定义符号 | `ecs_1072` | 1 |
| demo/宿主自定义符号 | `ecs_1073` | 1 |
| demo/宿主自定义符号 | `ecs_1074` | 1 |
| demo/宿主自定义符号 | `ecs_1075` | 1 |
| demo/宿主自定义符号 | `ecs_1076` | 1 |
| demo/宿主自定义符号 | `ecs_1077` | 1 |
| demo/宿主自定义符号 | `ecs_1078` | 1 |
| demo/宿主自定义符号 | `ecs_1079` | 1 |
| demo/宿主自定义符号 | `ecs_1080` | 1 |
| demo/宿主自定义符号 | `ecs_1081` | 1 |
| demo/宿主自定义符号 | `ecs_1082` | 1 |
| demo/宿主自定义符号 | `ecs_1083` | 1 |
| demo/宿主自定义符号 | `ecs_1084` | 1 |
| demo/宿主自定义符号 | `ecs_1085` | 1 |
| demo/宿主自定义符号 | `ecs_1086` | 1 |
| demo/宿主自定义符号 | `ecs_1087` | 1 |
| demo/宿主自定义符号 | `ecs_1088` | 1 |
| demo/宿主自定义符号 | `ecs_1089` | 1 |
| demo/宿主自定义符号 | `ecs_1090` | 1 |
| demo/宿主自定义符号 | `ecs_1091` | 1 |
| demo/宿主自定义符号 | `ecs_1092` | 1 |
| demo/宿主自定义符号 | `ecs_1093` | 1 |
| demo/宿主自定义符号 | `ecs_1094` | 1 |
| demo/宿主自定义符号 | `ecs_1095` | 1 |
| demo/宿主自定义符号 | `ecs_1096` | 1 |
| demo/宿主自定义符号 | `ecs_1097` | 1 |
| demo/宿主自定义符号 | `ecs_1098` | 1 |
| demo/宿主自定义符号 | `ecs_1099` | 1 |
| demo/宿主自定义符号 | `ecs_1100` | 1 |
| demo/宿主自定义符号 | `ecs_1101` | 1 |
| demo/宿主自定义符号 | `ecs_1102` | 1 |
| demo/宿主自定义符号 | `ecs_1103` | 1 |
| demo/宿主自定义符号 | `ecs_1104` | 1 |
| demo/宿主自定义符号 | `ecs_1105` | 1 |
| demo/宿主自定义符号 | `ecs_1106` | 1 |
| demo/宿主自定义符号 | `ecs_1107` | 1 |
| demo/宿主自定义符号 | `ecs_1108` | 1 |
| demo/宿主自定义符号 | `ecs_1109` | 1 |
| demo/宿主自定义符号 | `ecs_1110` | 1 |
| demo/宿主自定义符号 | `ecs_1111` | 1 |
| demo/宿主自定义符号 | `ecs_1112` | 1 |
| demo/宿主自定义符号 | `ecs_1113` | 1 |
| demo/宿主自定义符号 | `ecs_1114` | 1 |
| demo/宿主自定义符号 | `ecs_1115` | 1 |
| demo/宿主自定义符号 | `ecs_1116` | 1 |
| demo/宿主自定义符号 | `ecs_1117` | 1 |
| demo/宿主自定义符号 | `ecs_1118` | 1 |
| demo/宿主自定义符号 | `ecs_1119` | 1 |
| demo/宿主自定义符号 | `ecs_1120` | 1 |
| demo/宿主自定义符号 | `ecs_1121` | 1 |
| demo/宿主自定义符号 | `ecs_1122` | 1 |
| demo/宿主自定义符号 | `ecs_1123` | 1 |
| demo/宿主自定义符号 | `ecs_1124` | 1 |
| demo/宿主自定义符号 | `ecs_1125` | 1 |
| demo/宿主自定义符号 | `ecs_1126` | 1 |
| demo/宿主自定义符号 | `ecs_1127` | 1 |
| demo/宿主自定义符号 | `ecs_1128` | 1 |
| demo/宿主自定义符号 | `ecs_1129` | 1 |
| demo/宿主自定义符号 | `ecs_1130` | 1 |
| demo/宿主自定义符号 | `ecs_1131` | 1 |
| demo/宿主自定义符号 | `ecs_1132` | 1 |
| demo/宿主自定义符号 | `ecs_1133` | 1 |
| demo/宿主自定义符号 | `ecs_1134` | 1 |
| demo/宿主自定义符号 | `ecs_1135` | 1 |
| demo/宿主自定义符号 | `ecs_1136` | 1 |
| demo/宿主自定义符号 | `ecs_1137` | 1 |
| demo/宿主自定义符号 | `ecs_1138` | 1 |
| demo/宿主自定义符号 | `ecs_1139` | 1 |
| demo/宿主自定义符号 | `ecs_1140` | 1 |
| demo/宿主自定义符号 | `ecs_1141` | 1 |
| demo/宿主自定义符号 | `ecs_1142` | 1 |
| demo/宿主自定义符号 | `ecs_1143` | 1 |
| demo/宿主自定义符号 | `ecs_1144` | 1 |
| demo/宿主自定义符号 | `ecs_1145` | 1 |
| demo/宿主自定义符号 | `ecs_1146` | 1 |
| demo/宿主自定义符号 | `ecs_1147` | 1 |
| demo/宿主自定义符号 | `ecs_1148` | 1 |
| demo/宿主自定义符号 | `ecs_1149` | 1 |
| demo/宿主自定义符号 | `ecs_1150` | 1 |
| demo/宿主自定义符号 | `ecs_1151` | 1 |
| demo/宿主自定义符号 | `ecs_1152` | 1 |
| demo/宿主自定义符号 | `ecs_1153` | 1 |
| demo/宿主自定义符号 | `ecs_1154` | 1 |
| demo/宿主自定义符号 | `ecs_1155` | 1 |
| demo/宿主自定义符号 | `ecs_1156` | 1 |
| demo/宿主自定义符号 | `ecs_1157` | 1 |
| demo/宿主自定义符号 | `ecs_1158` | 1 |
| demo/宿主自定义符号 | `ecs_1159` | 1 |
| demo/宿主自定义符号 | `ecs_1160` | 1 |
| demo/宿主自定义符号 | `ecs_1161` | 1 |
| demo/宿主自定义符号 | `ecs_1162` | 1 |
| demo/宿主自定义符号 | `ecs_1163` | 1 |
| demo/宿主自定义符号 | `ecs_1164` | 1 |
| demo/宿主自定义符号 | `ecs_1165` | 1 |
| demo/宿主自定义符号 | `ecs_1166` | 1 |
| demo/宿主自定义符号 | `ecs_1167` | 1 |
| demo/宿主自定义符号 | `ecs_1168` | 1 |
| demo/宿主自定义符号 | `ecs_1169` | 1 |
| demo/宿主自定义符号 | `ecs_1170` | 1 |
| demo/宿主自定义符号 | `ecs_1171` | 1 |
| demo/宿主自定义符号 | `ecs_1172` | 1 |
| demo/宿主自定义符号 | `ecs_1173` | 1 |
| demo/宿主自定义符号 | `ecs_1174` | 1 |
| demo/宿主自定义符号 | `ecs_1175` | 1 |
| demo/宿主自定义符号 | `ecs_1176` | 1 |
| demo/宿主自定义符号 | `ecs_1177` | 1 |
| demo/宿主自定义符号 | `ecs_1178` | 1 |
| demo/宿主自定义符号 | `ecs_1179` | 1 |
| demo/宿主自定义符号 | `ecs_1180` | 1 |
| demo/宿主自定义符号 | `ecs_1181` | 1 |
| demo/宿主自定义符号 | `ecs_1182` | 1 |
| demo/宿主自定义符号 | `ecs_1183` | 1 |
| demo/宿主自定义符号 | `ecs_1184` | 1 |
| demo/宿主自定义符号 | `ecs_1185` | 1 |
| demo/宿主自定义符号 | `ecs_1186` | 1 |
| demo/宿主自定义符号 | `ecs_1187` | 1 |
| demo/宿主自定义符号 | `ecs_1188` | 1 |
| demo/宿主自定义符号 | `ecs_1189` | 1 |
| demo/宿主自定义符号 | `ecs_1190` | 1 |
| demo/宿主自定义符号 | `ecs_1191` | 1 |
| demo/宿主自定义符号 | `ecs_1192` | 1 |
| demo/宿主自定义符号 | `ecs_1193` | 1 |
| demo/宿主自定义符号 | `ecs_1194` | 1 |
| demo/宿主自定义符号 | `ecs_1195` | 1 |
| demo/宿主自定义符号 | `ecs_1196` | 1 |
| demo/宿主自定义符号 | `ecs_1197` | 1 |
| demo/宿主自定义符号 | `ecs_1198` | 1 |
| demo/宿主自定义符号 | `ecs_1199` | 1 |
| demo/宿主自定义符号 | `ecs_1200` | 1 |
| demo/宿主自定义符号 | `ecs_1201` | 1 |
| demo/宿主自定义符号 | `ecs_1202` | 1 |
| demo/宿主自定义符号 | `ecs_1203` | 1 |
| demo/宿主自定义符号 | `ecs_1204` | 1 |
| demo/宿主自定义符号 | `ecs_1205` | 1 |
| demo/宿主自定义符号 | `ecs_1206` | 1 |
| demo/宿主自定义符号 | `ecs_1207` | 1 |
| demo/宿主自定义符号 | `ecs_1208` | 1 |
| demo/宿主自定义符号 | `ecs_1209` | 1 |
| demo/宿主自定义符号 | `ecs_1210` | 1 |
| demo/宿主自定义符号 | `ecs_1211` | 1 |
| demo/宿主自定义符号 | `ecs_1212` | 1 |
| demo/宿主自定义符号 | `ecs_1213` | 1 |
| demo/宿主自定义符号 | `ecs_1214` | 1 |
| demo/宿主自定义符号 | `ecs_1215` | 1 |
| demo/宿主自定义符号 | `ecs_1216` | 1 |
| demo/宿主自定义符号 | `ecs_1217` | 1 |
| demo/宿主自定义符号 | `ecs_1218` | 1 |
| demo/宿主自定义符号 | `ecs_1219` | 1 |
| demo/宿主自定义符号 | `ecs_1220` | 1 |
| demo/宿主自定义符号 | `ecs_1221` | 1 |
| demo/宿主自定义符号 | `ecs_1222` | 1 |
| demo/宿主自定义符号 | `ecs_1223` | 1 |
| demo/宿主自定义符号 | `ecs_1224` | 1 |
| demo/宿主自定义符号 | `ecs_1225` | 1 |
| demo/宿主自定义符号 | `ecs_1226` | 1 |
| demo/宿主自定义符号 | `ecs_1227` | 1 |
| demo/宿主自定义符号 | `ecs_1228` | 1 |
| demo/宿主自定义符号 | `ecs_1229` | 1 |
| demo/宿主自定义符号 | `ecs_1230` | 1 |
| demo/宿主自定义符号 | `ecs_1231` | 1 |
| demo/宿主自定义符号 | `ecs_1232` | 1 |
| demo/宿主自定义符号 | `ecs_1233` | 1 |
| demo/宿主自定义符号 | `ecs_1234` | 1 |
| demo/宿主自定义符号 | `ecs_1235` | 1 |
| demo/宿主自定义符号 | `ecs_1236` | 1 |
| demo/宿主自定义符号 | `ecs_1237` | 1 |
| demo/宿主自定义符号 | `ecs_1238` | 1 |
| demo/宿主自定义符号 | `ecs_1239` | 1 |
| demo/宿主自定义符号 | `ecs_1240` | 1 |
| demo/宿主自定义符号 | `ecs_1241` | 1 |
| demo/宿主自定义符号 | `ecs_1242` | 1 |
| demo/宿主自定义符号 | `ecs_1243` | 1 |
| demo/宿主自定义符号 | `ecs_1244` | 1 |
| demo/宿主自定义符号 | `ecs_1245` | 1 |
| demo/宿主自定义符号 | `ecs_1246` | 1 |
| demo/宿主自定义符号 | `ecs_1247` | 1 |
| demo/宿主自定义符号 | `ecs_1248` | 1 |
| demo/宿主自定义符号 | `ecs_1249` | 1 |
| demo/宿主自定义符号 | `ecs_1250` | 1 |
| demo/宿主自定义符号 | `ecs_1251` | 1 |
| demo/宿主自定义符号 | `ecs_1252` | 1 |
| demo/宿主自定义符号 | `ecs_1253` | 1 |
| demo/宿主自定义符号 | `ecs_1254` | 1 |
| demo/宿主自定义符号 | `ecs_1255` | 1 |
| demo/宿主自定义符号 | `ecs_1256` | 1 |
| demo/宿主自定义符号 | `ecs_1257` | 1 |
| demo/宿主自定义符号 | `ecs_1258` | 1 |
| demo/宿主自定义符号 | `ecs_1259` | 1 |
| demo/宿主自定义符号 | `ecs_1260` | 1 |
| demo/宿主自定义符号 | `ecs_1261` | 1 |
| demo/宿主自定义符号 | `ecs_1262` | 1 |
| demo/宿主自定义符号 | `ecs_1263` | 1 |
| demo/宿主自定义符号 | `ecs_1264` | 1 |
| demo/宿主自定义符号 | `ecs_1265` | 1 |
| demo/宿主自定义符号 | `ecs_1266` | 1 |
| demo/宿主自定义符号 | `ecs_1267` | 1 |
| demo/宿主自定义符号 | `ecs_1268` | 1 |
| demo/宿主自定义符号 | `ecs_1269` | 1 |
| demo/宿主自定义符号 | `ecs_1270` | 1 |
| demo/宿主自定义符号 | `ecs_1271` | 1 |
| demo/宿主自定义符号 | `ecs_1272` | 1 |
| demo/宿主自定义符号 | `ecs_1273` | 1 |
| demo/宿主自定义符号 | `ecs_1274` | 1 |
| demo/宿主自定义符号 | `ecs_1275` | 1 |
| demo/宿主自定义符号 | `ecs_1276` | 1 |
| demo/宿主自定义符号 | `ecs_1277` | 1 |
| demo/宿主自定义符号 | `ecs_1278` | 1 |
| demo/宿主自定义符号 | `ecs_1279` | 1 |
| demo/宿主自定义符号 | `ecs_1280` | 1 |
| demo/宿主自定义符号 | `ecs_1281` | 1 |
| demo/宿主自定义符号 | `ecs_1282` | 1 |
| demo/宿主自定义符号 | `ecs_1283` | 1 |
| demo/宿主自定义符号 | `ecs_1284` | 1 |
| demo/宿主自定义符号 | `ecs_1285` | 1 |
| demo/宿主自定义符号 | `ecs_1286` | 1 |
| demo/宿主自定义符号 | `ecs_1287` | 1 |
| demo/宿主自定义符号 | `ecs_1288` | 1 |
| demo/宿主自定义符号 | `ecs_1289` | 1 |
| demo/宿主自定义符号 | `ecs_1290` | 1 |
| demo/宿主自定义符号 | `ecs_1291` | 1 |
| demo/宿主自定义符号 | `ecs_1292` | 1 |
| demo/宿主自定义符号 | `ecs_1293` | 1 |
| demo/宿主自定义符号 | `ecs_1294` | 1 |
| demo/宿主自定义符号 | `ecs_1295` | 1 |
| demo/宿主自定义符号 | `ecs_1296` | 1 |
| demo/宿主自定义符号 | `ecs_1297` | 1 |
| demo/宿主自定义符号 | `ecs_1298` | 1 |
| demo/宿主自定义符号 | `ecs_1299` | 1 |
| demo/宿主自定义符号 | `ecs_1300` | 1 |
| demo/宿主自定义符号 | `ecs_1301` | 1 |
| demo/宿主自定义符号 | `ecs_1302` | 1 |
| demo/宿主自定义符号 | `ecs_1303` | 1 |
| demo/宿主自定义符号 | `ecs_1304` | 1 |
| demo/宿主自定义符号 | `ecs_1305` | 1 |
| demo/宿主自定义符号 | `ecs_1306` | 1 |
| demo/宿主自定义符号 | `ecs_1307` | 1 |
| demo/宿主自定义符号 | `ecs_1308` | 1 |
| demo/宿主自定义符号 | `ecs_1309` | 1 |
| demo/宿主自定义符号 | `ecs_1310` | 1 |
| demo/宿主自定义符号 | `ecs_1311` | 1 |
| demo/宿主自定义符号 | `ecs_1312` | 1 |
| demo/宿主自定义符号 | `ecs_1313` | 1 |
| demo/宿主自定义符号 | `ecs_1314` | 1 |
| demo/宿主自定义符号 | `ecs_1315` | 1 |
| demo/宿主自定义符号 | `ecs_1316` | 1 |
| demo/宿主自定义符号 | `ecs_1317` | 1 |
| demo/宿主自定义符号 | `ecs_1318` | 1 |
| demo/宿主自定义符号 | `ecs_1319` | 1 |
| demo/宿主自定义符号 | `ecs_1320` | 1 |
| demo/宿主自定义符号 | `ecs_1321` | 1 |
| demo/宿主自定义符号 | `ecs_1322` | 1 |
| demo/宿主自定义符号 | `ecs_1323` | 1 |
| demo/宿主自定义符号 | `ecs_1324` | 1 |
| demo/宿主自定义符号 | `ecs_1325` | 1 |
| demo/宿主自定义符号 | `ecs_1326` | 1 |
| demo/宿主自定义符号 | `ecs_1327` | 1 |
| demo/宿主自定义符号 | `ecs_1328` | 1 |
| demo/宿主自定义符号 | `ecs_1329` | 1 |
| demo/宿主自定义符号 | `ecs_1330` | 1 |
| demo/宿主自定义符号 | `ecs_1331` | 1 |
| demo/宿主自定义符号 | `ecs_1332` | 1 |
| demo/宿主自定义符号 | `ecs_1333` | 1 |
| demo/宿主自定义符号 | `ecs_1334` | 1 |
| demo/宿主自定义符号 | `ecs_1335` | 1 |
| demo/宿主自定义符号 | `ecs_1336` | 1 |
| demo/宿主自定义符号 | `ecs_1337` | 1 |
| demo/宿主自定义符号 | `ecs_1338` | 1 |
| demo/宿主自定义符号 | `ecs_1339` | 1 |
| demo/宿主自定义符号 | `ecs_1340` | 1 |
| demo/宿主自定义符号 | `ecs_1341` | 1 |
| demo/宿主自定义符号 | `ecs_1342` | 1 |
| demo/宿主自定义符号 | `ecs_1343` | 1 |
| demo/宿主自定义符号 | `ecs_1344` | 1 |
| demo/宿主自定义符号 | `ecs_1345` | 1 |
| demo/宿主自定义符号 | `ecs_1346` | 1 |
| demo/宿主自定义符号 | `ecs_1347` | 1 |
| demo/宿主自定义符号 | `ecs_1348` | 1 |
| demo/宿主自定义符号 | `ecs_1349` | 1 |
| demo/宿主自定义符号 | `ecs_1350` | 1 |
| demo/宿主自定义符号 | `ecs_1351` | 1 |
| demo/宿主自定义符号 | `ecs_1352` | 1 |
| demo/宿主自定义符号 | `ecs_1353` | 1 |
| demo/宿主自定义符号 | `ecs_1354` | 1 |
| demo/宿主自定义符号 | `ecs_1355` | 1 |
| demo/宿主自定义符号 | `ecs_1356` | 1 |
| demo/宿主自定义符号 | `ecs_1357` | 1 |
| demo/宿主自定义符号 | `ecs_1358` | 1 |
| demo/宿主自定义符号 | `ecs_1359` | 1 |
| demo/宿主自定义符号 | `ecs_1360` | 1 |
| demo/宿主自定义符号 | `ecs_1361` | 1 |
| demo/宿主自定义符号 | `ecs_1362` | 1 |
| demo/宿主自定义符号 | `ecs_1363` | 1 |
| demo/宿主自定义符号 | `ecs_1364` | 1 |
| demo/宿主自定义符号 | `ecs_1365` | 1 |
| demo/宿主自定义符号 | `ecs_1366` | 1 |
| demo/宿主自定义符号 | `ecs_1367` | 1 |
| demo/宿主自定义符号 | `ecs_1368` | 1 |
| demo/宿主自定义符号 | `ecs_1369` | 1 |
| demo/宿主自定义符号 | `ecs_1370` | 1 |
| demo/宿主自定义符号 | `ecs_1371` | 1 |
| demo/宿主自定义符号 | `ecs_1372` | 1 |
| demo/宿主自定义符号 | `ecs_1373` | 1 |
| demo/宿主自定义符号 | `ecs_1374` | 1 |
| demo/宿主自定义符号 | `ecs_1375` | 1 |
| demo/宿主自定义符号 | `ecs_1376` | 1 |
| demo/宿主自定义符号 | `ecs_1377` | 1 |
| demo/宿主自定义符号 | `ecs_1378` | 1 |
| demo/宿主自定义符号 | `ecs_1379` | 1 |
| demo/宿主自定义符号 | `ecs_1380` | 1 |
| demo/宿主自定义符号 | `ecs_1381` | 1 |
| demo/宿主自定义符号 | `ecs_1382` | 1 |
| demo/宿主自定义符号 | `ecs_1383` | 1 |
| demo/宿主自定义符号 | `ecs_1384` | 1 |
| demo/宿主自定义符号 | `ecs_1385` | 1 |
| demo/宿主自定义符号 | `ecs_1386` | 1 |
| demo/宿主自定义符号 | `ecs_1387` | 1 |
| demo/宿主自定义符号 | `ecs_1388` | 1 |
| demo/宿主自定义符号 | `ecs_1389` | 1 |
| demo/宿主自定义符号 | `ecs_1390` | 1 |
| demo/宿主自定义符号 | `ecs_1391` | 1 |
| demo/宿主自定义符号 | `ecs_1392` | 1 |
| demo/宿主自定义符号 | `ecs_1393` | 1 |
| demo/宿主自定义符号 | `ecs_1394` | 1 |
| demo/宿主自定义符号 | `ecs_1395` | 1 |
| demo/宿主自定义符号 | `ecs_1396` | 1 |
| demo/宿主自定义符号 | `ecs_1397` | 1 |
| demo/宿主自定义符号 | `ecs_1398` | 1 |
| demo/宿主自定义符号 | `ecs_1399` | 1 |
| demo/宿主自定义符号 | `ecs_1400` | 1 |
| demo/宿主自定义符号 | `ecs_1401` | 1 |
| demo/宿主自定义符号 | `ecs_1402` | 1 |
| demo/宿主自定义符号 | `ecs_1403` | 1 |
| demo/宿主自定义符号 | `ecs_1404` | 1 |
| demo/宿主自定义符号 | `ecs_1405` | 1 |
| demo/宿主自定义符号 | `ecs_1406` | 1 |
| demo/宿主自定义符号 | `ecs_1407` | 1 |
| demo/宿主自定义符号 | `ecs_1408` | 1 |
| demo/宿主自定义符号 | `ecs_1409` | 1 |
| demo/宿主自定义符号 | `ecs_1410` | 1 |
| demo/宿主自定义符号 | `ecs_1411` | 1 |
| demo/宿主自定义符号 | `ecs_1412` | 1 |
| demo/宿主自定义符号 | `ecs_1413` | 1 |
| demo/宿主自定义符号 | `ecs_1414` | 1 |
| demo/宿主自定义符号 | `ecs_1415` | 1 |
| demo/宿主自定义符号 | `ecs_1416` | 1 |
| demo/宿主自定义符号 | `ecs_1417` | 1 |
| demo/宿主自定义符号 | `ecs_1418` | 1 |
| demo/宿主自定义符号 | `ecs_1419` | 1 |
| demo/宿主自定义符号 | `ecs_1420` | 1 |
| demo/宿主自定义符号 | `ecs_1421` | 1 |
| demo/宿主自定义符号 | `ecs_1422` | 1 |
| demo/宿主自定义符号 | `ecs_1423` | 1 |
| demo/宿主自定义符号 | `ecs_1424` | 1 |
| demo/宿主自定义符号 | `ecs_1425` | 1 |
| demo/宿主自定义符号 | `ecs_1426` | 1 |
| demo/宿主自定义符号 | `ecs_1427` | 1 |
| demo/宿主自定义符号 | `ecs_1428` | 1 |
| demo/宿主自定义符号 | `ecs_1429` | 1 |
| demo/宿主自定义符号 | `ecs_1430` | 1 |
| demo/宿主自定义符号 | `ecs_1431` | 1 |
| demo/宿主自定义符号 | `ecs_1432` | 1 |
| demo/宿主自定义符号 | `ecs_1433` | 1 |
| demo/宿主自定义符号 | `ecs_1434` | 1 |
| demo/宿主自定义符号 | `ecs_1435` | 1 |
| demo/宿主自定义符号 | `ecs_1436` | 1 |
| demo/宿主自定义符号 | `ecs_1437` | 1 |
| demo/宿主自定义符号 | `ecs_1438` | 1 |
| demo/宿主自定义符号 | `ecs_1439` | 1 |
| demo/宿主自定义符号 | `ecs_1440` | 1 |
| demo/宿主自定义符号 | `ecs_1441` | 1 |
| demo/宿主自定义符号 | `ecs_1442` | 1 |
| demo/宿主自定义符号 | `ecs_1443` | 1 |
| demo/宿主自定义符号 | `ecs_1444` | 1 |
| demo/宿主自定义符号 | `ecs_1445` | 1 |
| demo/宿主自定义符号 | `ecs_1446` | 1 |
| demo/宿主自定义符号 | `ecs_1447` | 1 |
| demo/宿主自定义符号 | `ecs_1448` | 1 |
| demo/宿主自定义符号 | `ecs_1449` | 1 |
| demo/宿主自定义符号 | `ecs_1450` | 1 |
| demo/宿主自定义符号 | `ecs_1451` | 1 |
| demo/宿主自定义符号 | `ecs_1452` | 1 |
| demo/宿主自定义符号 | `ecs_1453` | 1 |
| demo/宿主自定义符号 | `ecs_1454` | 1 |
| demo/宿主自定义符号 | `ecs_1455` | 1 |
| demo/宿主自定义符号 | `ecs_1456` | 1 |
| demo/宿主自定义符号 | `ecs_1457` | 1 |
| demo/宿主自定义符号 | `ecs_1458` | 1 |
| demo/宿主自定义符号 | `ecs_1459` | 1 |
| demo/宿主自定义符号 | `ecs_1460` | 1 |
| demo/宿主自定义符号 | `ecs_1461` | 1 |
| demo/宿主自定义符号 | `ecs_1462` | 1 |
| demo/宿主自定义符号 | `ecs_1463` | 1 |
| demo/宿主自定义符号 | `ecs_1464` | 1 |
| demo/宿主自定义符号 | `ecs_1465` | 1 |
| demo/宿主自定义符号 | `ecs_1466` | 1 |
| demo/宿主自定义符号 | `ecs_1467` | 1 |
| demo/宿主自定义符号 | `ecs_1468` | 1 |
| demo/宿主自定义符号 | `ecs_1469` | 1 |
| demo/宿主自定义符号 | `ecs_1470` | 1 |
| demo/宿主自定义符号 | `ecs_1471` | 1 |
| demo/宿主自定义符号 | `ecs_1472` | 1 |
| demo/宿主自定义符号 | `ecs_1473` | 1 |
| demo/宿主自定义符号 | `ecs_1474` | 1 |
| demo/宿主自定义符号 | `ecs_1475` | 1 |
| demo/宿主自定义符号 | `ecs_1476` | 1 |
| demo/宿主自定义符号 | `ecs_1477` | 1 |
| demo/宿主自定义符号 | `ecs_1478` | 1 |
| demo/宿主自定义符号 | `ecs_1479` | 1 |
| demo/宿主自定义符号 | `ecs_1480` | 1 |
| demo/宿主自定义符号 | `ecs_1481` | 1 |
| demo/宿主自定义符号 | `ecs_1482` | 1 |
| demo/宿主自定义符号 | `ecs_1483` | 1 |
| demo/宿主自定义符号 | `ecs_1484` | 1 |
| demo/宿主自定义符号 | `ecs_1485` | 1 |
| demo/宿主自定义符号 | `ecs_1486` | 1 |
| demo/宿主自定义符号 | `ecs_1487` | 1 |
| demo/宿主自定义符号 | `ecs_1488` | 1 |
| demo/宿主自定义符号 | `ecs_1489` | 1 |
| demo/宿主自定义符号 | `ecs_1490` | 1 |
| demo/宿主自定义符号 | `ecs_1491` | 1 |
| demo/宿主自定义符号 | `ecs_1492` | 1 |
| demo/宿主自定义符号 | `ecs_1493` | 1 |
| demo/宿主自定义符号 | `ecs_1494` | 1 |
| demo/宿主自定义符号 | `ecs_1495` | 1 |
| demo/宿主自定义符号 | `ecs_1496` | 1 |
| demo/宿主自定义符号 | `ecs_1497` | 1 |
| demo/宿主自定义符号 | `ecs_1498` | 1 |
| demo/宿主自定义符号 | `ecs_1499` | 1 |
| demo/宿主自定义符号 | `ecs_1500` | 1 |
| demo/宿主自定义符号 | `ecs_1501` | 1 |
| demo/宿主自定义符号 | `ecs_1502` | 1 |
| demo/宿主自定义符号 | `ecs_1503` | 1 |
| demo/宿主自定义符号 | `ecs_1504` | 1 |
| demo/宿主自定义符号 | `ecs_1505` | 1 |
| demo/宿主自定义符号 | `ecs_1506` | 1 |
| demo/宿主自定义符号 | `ecs_1507` | 1 |
| demo/宿主自定义符号 | `ecs_1508` | 1 |
| demo/宿主自定义符号 | `ecs_1509` | 1 |
| demo/宿主自定义符号 | `ecs_1510` | 1 |
| demo/宿主自定义符号 | `ecs_1511` | 1 |
| demo/宿主自定义符号 | `ecs_1512` | 1 |
| demo/宿主自定义符号 | `ecs_1513` | 1 |
| demo/宿主自定义符号 | `ecs_1514` | 1 |
| demo/宿主自定义符号 | `ecs_1515` | 1 |
| demo/宿主自定义符号 | `ecs_1516` | 1 |
| demo/宿主自定义符号 | `ecs_1517` | 1 |
| demo/宿主自定义符号 | `ecs_1518` | 1 |
| demo/宿主自定义符号 | `ecs_1519` | 1 |
| demo/宿主自定义符号 | `ecs_1520` | 1 |
| demo/宿主自定义符号 | `ecs_1521` | 1 |
| demo/宿主自定义符号 | `ecs_1522` | 1 |
| demo/宿主自定义符号 | `ecs_1523` | 1 |
| demo/宿主自定义符号 | `ecs_1524` | 1 |
| demo/宿主自定义符号 | `ecs_1525` | 1 |
| demo/宿主自定义符号 | `ecs_1526` | 1 |
| demo/宿主自定义符号 | `ecs_1527` | 1 |
| demo/宿主自定义符号 | `ecs_1528` | 1 |
| demo/宿主自定义符号 | `ecs_1529` | 1 |
| demo/宿主自定义符号 | `ecs_1530` | 1 |
| demo/宿主自定义符号 | `ecs_1531` | 1 |
| demo/宿主自定义符号 | `ecs_1532` | 1 |
| demo/宿主自定义符号 | `ecs_1533` | 1 |
| demo/宿主自定义符号 | `ecs_1534` | 1 |
| demo/宿主自定义符号 | `ecs_1535` | 1 |
| demo/宿主自定义符号 | `ecs_1536` | 1 |
| demo/宿主自定义符号 | `ecs_1537` | 1 |
| demo/宿主自定义符号 | `ecs_1538` | 1 |
| demo/宿主自定义符号 | `ecs_1539` | 1 |
| demo/宿主自定义符号 | `ecs_1540` | 1 |
| demo/宿主自定义符号 | `ecs_1541` | 1 |
| demo/宿主自定义符号 | `ecs_1542` | 1 |
| demo/宿主自定义符号 | `ecs_1543` | 1 |
| demo/宿主自定义符号 | `ecs_1544` | 1 |
| demo/宿主自定义符号 | `ecs_1545` | 1 |
| demo/宿主自定义符号 | `ecs_1546` | 1 |
| demo/宿主自定义符号 | `ecs_1547` | 1 |
| demo/宿主自定义符号 | `ecs_1548` | 1 |
| demo/宿主自定义符号 | `ecs_1549` | 1 |
| demo/宿主自定义符号 | `ecs_1550` | 1 |
| demo/宿主自定义符号 | `ecs_1551` | 1 |
| demo/宿主自定义符号 | `ecs_1552` | 1 |
| demo/宿主自定义符号 | `ecs_1553` | 1 |
| demo/宿主自定义符号 | `ecs_1554` | 1 |
| demo/宿主自定义符号 | `ecs_1555` | 1 |
| demo/宿主自定义符号 | `ecs_1556` | 1 |
| demo/宿主自定义符号 | `ecs_1557` | 1 |
| demo/宿主自定义符号 | `ecs_1558` | 1 |
| demo/宿主自定义符号 | `ecs_1559` | 1 |
| demo/宿主自定义符号 | `ecs_1560` | 1 |
| demo/宿主自定义符号 | `ecs_1561` | 1 |
| demo/宿主自定义符号 | `ecs_1562` | 1 |
| demo/宿主自定义符号 | `ecs_1563` | 1 |
| demo/宿主自定义符号 | `ecs_1564` | 1 |
| demo/宿主自定义符号 | `ecs_1565` | 1 |
| demo/宿主自定义符号 | `ecs_1566` | 1 |
| demo/宿主自定义符号 | `ecs_1567` | 1 |
| demo/宿主自定义符号 | `ecs_1568` | 1 |
| demo/宿主自定义符号 | `ecs_1569` | 1 |
| demo/宿主自定义符号 | `ecs_1570` | 1 |
| demo/宿主自定义符号 | `ecs_1571` | 1 |
| demo/宿主自定义符号 | `ecs_1572` | 1 |
| demo/宿主自定义符号 | `ecs_1573` | 1 |
| demo/宿主自定义符号 | `ecs_1574` | 1 |
| demo/宿主自定义符号 | `ecs_1575` | 1 |
| demo/宿主自定义符号 | `ecs_1576` | 1 |
| demo/宿主自定义符号 | `ecs_1577` | 1 |
| demo/宿主自定义符号 | `ecs_1578` | 1 |
| demo/宿主自定义符号 | `ecs_1579` | 1 |
| demo/宿主自定义符号 | `ecs_1580` | 1 |
| demo/宿主自定义符号 | `ecs_1581` | 1 |
| demo/宿主自定义符号 | `ecs_1582` | 1 |
| demo/宿主自定义符号 | `ecs_1583` | 1 |
| demo/宿主自定义符号 | `ecs_1584` | 1 |
| demo/宿主自定义符号 | `ecs_1585` | 1 |
| demo/宿主自定义符号 | `ecs_1586` | 1 |
| demo/宿主自定义符号 | `ecs_1587` | 1 |
| demo/宿主自定义符号 | `ecs_1588` | 1 |
| demo/宿主自定义符号 | `ecs_1589` | 1 |
| demo/宿主自定义符号 | `ecs_1590` | 1 |
| demo/宿主自定义符号 | `ecs_1591` | 1 |
| demo/宿主自定义符号 | `ecs_1592` | 1 |
| demo/宿主自定义符号 | `ecs_1593` | 1 |
| demo/宿主自定义符号 | `ecs_1594` | 1 |
| demo/宿主自定义符号 | `ecs_1595` | 1 |
| demo/宿主自定义符号 | `ecs_1596` | 1 |
| demo/宿主自定义符号 | `ecs_1597` | 1 |
| demo/宿主自定义符号 | `ecs_1598` | 1 |
| demo/宿主自定义符号 | `ecs_1599` | 1 |
| demo/宿主自定义符号 | `ecs_1600` | 1 |
| demo/宿主自定义符号 | `ecs_1601` | 1 |
| demo/宿主自定义符号 | `ecs_1602` | 1 |
| demo/宿主自定义符号 | `ecs_1603` | 1 |
| demo/宿主自定义符号 | `ecs_1604` | 1 |
| demo/宿主自定义符号 | `ecs_1605` | 1 |
| demo/宿主自定义符号 | `ecs_1606` | 1 |
| demo/宿主自定义符号 | `ecs_1607` | 1 |
| demo/宿主自定义符号 | `ecs_1608` | 1 |
| demo/宿主自定义符号 | `ecs_1609` | 1 |
| demo/宿主自定义符号 | `ecs_1610` | 1 |
| demo/宿主自定义符号 | `ecs_1611` | 1 |
| demo/宿主自定义符号 | `ecs_1612` | 1 |
| demo/宿主自定义符号 | `ecs_1613` | 1 |
| demo/宿主自定义符号 | `ecs_1614` | 1 |
| demo/宿主自定义符号 | `ecs_1615` | 1 |
| demo/宿主自定义符号 | `ecs_1616` | 1 |
| demo/宿主自定义符号 | `ecs_1617` | 1 |
| demo/宿主自定义符号 | `ecs_1618` | 1 |
| demo/宿主自定义符号 | `ecs_1619` | 1 |
| demo/宿主自定义符号 | `ecs_1620` | 1 |
| demo/宿主自定义符号 | `ecs_1621` | 1 |
| demo/宿主自定义符号 | `ecs_1622` | 1 |
| demo/宿主自定义符号 | `ecs_1623` | 1 |
| demo/宿主自定义符号 | `ecs_1624` | 1 |
| demo/宿主自定义符号 | `ecs_1625` | 1 |
| demo/宿主自定义符号 | `ecs_1626` | 1 |
| demo/宿主自定义符号 | `ecs_1627` | 1 |
| demo/宿主自定义符号 | `ecs_1628` | 1 |
| demo/宿主自定义符号 | `ecs_1629` | 1 |
| demo/宿主自定义符号 | `ecs_1630` | 1 |
| demo/宿主自定义符号 | `ecs_1631` | 1 |
| demo/宿主自定义符号 | `ecs_1632` | 1 |
| demo/宿主自定义符号 | `ecs_1633` | 1 |
| demo/宿主自定义符号 | `ecs_1634` | 1 |
| demo/宿主自定义符号 | `ecs_1635` | 1 |
| demo/宿主自定义符号 | `ecs_1636` | 1 |
| demo/宿主自定义符号 | `ecs_1637` | 1 |
| demo/宿主自定义符号 | `ecs_1638` | 1 |
| demo/宿主自定义符号 | `ecs_1639` | 1 |
| demo/宿主自定义符号 | `ecs_1640` | 1 |
| demo/宿主自定义符号 | `ecs_1641` | 1 |
| demo/宿主自定义符号 | `ecs_1642` | 1 |
| demo/宿主自定义符号 | `ecs_1643` | 1 |
| demo/宿主自定义符号 | `ecs_1644` | 1 |
| demo/宿主自定义符号 | `ecs_1645` | 1 |
| demo/宿主自定义符号 | `ecs_1646` | 1 |
| demo/宿主自定义符号 | `ecs_1647` | 1 |
| demo/宿主自定义符号 | `ecs_1648` | 1 |
| demo/宿主自定义符号 | `ecs_1649` | 1 |
| demo/宿主自定义符号 | `ecs_1650` | 1 |
| demo/宿主自定义符号 | `ecs_1651` | 1 |
| demo/宿主自定义符号 | `ecs_1652` | 1 |
| demo/宿主自定义符号 | `ecs_1653` | 1 |
| demo/宿主自定义符号 | `ecs_1654` | 1 |
| demo/宿主自定义符号 | `ecs_1655` | 1 |
| demo/宿主自定义符号 | `ecs_1656` | 1 |
| demo/宿主自定义符号 | `ecs_1657` | 1 |
| demo/宿主自定义符号 | `ecs_1658` | 1 |
| demo/宿主自定义符号 | `ecs_1659` | 1 |
| demo/宿主自定义符号 | `ecs_1660` | 1 |
| demo/宿主自定义符号 | `ecs_1661` | 1 |
| demo/宿主自定义符号 | `ecs_1662` | 1 |
| demo/宿主自定义符号 | `ecs_1663` | 1 |
| demo/宿主自定义符号 | `ecs_1664` | 1 |
| demo/宿主自定义符号 | `ecs_1665` | 1 |
| demo/宿主自定义符号 | `ecs_1666` | 1 |
| demo/宿主自定义符号 | `ecs_1667` | 1 |
| demo/宿主自定义符号 | `ecs_1668` | 1 |
| demo/宿主自定义符号 | `ecs_1669` | 1 |
| demo/宿主自定义符号 | `ecs_1670` | 1 |
| demo/宿主自定义符号 | `ecs_1671` | 1 |
| demo/宿主自定义符号 | `ecs_1672` | 1 |
| demo/宿主自定义符号 | `ecs_1673` | 1 |
| demo/宿主自定义符号 | `ecs_1674` | 1 |
| demo/宿主自定义符号 | `ecs_1675` | 1 |
| demo/宿主自定义符号 | `ecs_1676` | 1 |
| demo/宿主自定义符号 | `ecs_1677` | 1 |
| demo/宿主自定义符号 | `ecs_1678` | 1 |
| demo/宿主自定义符号 | `ecs_1679` | 1 |
| demo/宿主自定义符号 | `ecs_1680` | 1 |
| demo/宿主自定义符号 | `ecs_1681` | 1 |
| demo/宿主自定义符号 | `ecs_1682` | 1 |
| demo/宿主自定义符号 | `ecs_1683` | 1 |
| demo/宿主自定义符号 | `ecs_1684` | 1 |
| demo/宿主自定义符号 | `ecs_1685` | 1 |
| demo/宿主自定义符号 | `ecs_1686` | 1 |
| demo/宿主自定义符号 | `ecs_1687` | 1 |
| demo/宿主自定义符号 | `ecs_1688` | 1 |
| demo/宿主自定义符号 | `ecs_1689` | 1 |
| demo/宿主自定义符号 | `ecs_1690` | 1 |
| demo/宿主自定义符号 | `ecs_1691` | 1 |
| demo/宿主自定义符号 | `ecs_1692` | 1 |
| demo/宿主自定义符号 | `ecs_1693` | 1 |
| demo/宿主自定义符号 | `ecs_1694` | 1 |
| demo/宿主自定义符号 | `ecs_1695` | 1 |
| demo/宿主自定义符号 | `ecs_1696` | 1 |
| demo/宿主自定义符号 | `ecs_1697` | 1 |
| demo/宿主自定义符号 | `ecs_1698` | 1 |
| demo/宿主自定义符号 | `ecs_1699` | 1 |
| demo/宿主自定义符号 | `ecs_1700` | 1 |
| demo/宿主自定义符号 | `ecs_1701` | 1 |
| demo/宿主自定义符号 | `ecs_1702` | 1 |
| demo/宿主自定义符号 | `ecs_1703` | 1 |
| demo/宿主自定义符号 | `ecs_1704` | 1 |
| demo/宿主自定义符号 | `ecs_1705` | 1 |
| demo/宿主自定义符号 | `ecs_1706` | 1 |
| demo/宿主自定义符号 | `ecs_1707` | 1 |
| demo/宿主自定义符号 | `ecs_1708` | 1 |
| demo/宿主自定义符号 | `ecs_1709` | 1 |
| demo/宿主自定义符号 | `ecs_1710` | 1 |
| demo/宿主自定义符号 | `ecs_1711` | 1 |
| demo/宿主自定义符号 | `ecs_1712` | 1 |
| demo/宿主自定义符号 | `ecs_1713` | 1 |
| demo/宿主自定义符号 | `ecs_1714` | 1 |
| demo/宿主自定义符号 | `ecs_1715` | 1 |
| demo/宿主自定义符号 | `ecs_1716` | 1 |
| demo/宿主自定义符号 | `ecs_1717` | 1 |
| demo/宿主自定义符号 | `ecs_1718` | 1 |
| demo/宿主自定义符号 | `ecs_1719` | 1 |
| demo/宿主自定义符号 | `ecs_1720` | 1 |
| demo/宿主自定义符号 | `ecs_1721` | 1 |
| demo/宿主自定义符号 | `ecs_1722` | 1 |
| demo/宿主自定义符号 | `ecs_1723` | 1 |
| demo/宿主自定义符号 | `ecs_1724` | 1 |
| demo/宿主自定义符号 | `ecs_1725` | 1 |
| demo/宿主自定义符号 | `ecs_1726` | 1 |
| demo/宿主自定义符号 | `ecs_1727` | 1 |
| demo/宿主自定义符号 | `ecs_1728` | 1 |
| demo/宿主自定义符号 | `ecs_1729` | 1 |
| demo/宿主自定义符号 | `ecs_1730` | 1 |
| demo/宿主自定义符号 | `ecs_1731` | 1 |
| demo/宿主自定义符号 | `ecs_1732` | 1 |
| demo/宿主自定义符号 | `ecs_1733` | 1 |
| demo/宿主自定义符号 | `ecs_1734` | 1 |
| demo/宿主自定义符号 | `ecs_1735` | 1 |
| demo/宿主自定义符号 | `ecs_1736` | 1 |
| demo/宿主自定义符号 | `ecs_1737` | 1 |
| demo/宿主自定义符号 | `ecs_1738` | 1 |
| demo/宿主自定义符号 | `ecs_1739` | 1 |
| demo/宿主自定义符号 | `ecs_1740` | 1 |
| demo/宿主自定义符号 | `ecs_1741` | 1 |
| demo/宿主自定义符号 | `ecs_1742` | 1 |
| demo/宿主自定义符号 | `ecs_1743` | 1 |
| demo/宿主自定义符号 | `ecs_1744` | 1 |
| demo/宿主自定义符号 | `ecs_1745` | 1 |
| demo/宿主自定义符号 | `ecs_1746` | 1 |
| demo/宿主自定义符号 | `ecs_1747` | 1 |
| demo/宿主自定义符号 | `ecs_1748` | 1 |
| demo/宿主自定义符号 | `ecs_1749` | 1 |
| demo/宿主自定义符号 | `ecs_1750` | 1 |
| demo/宿主自定义符号 | `ecs_1751` | 1 |
| demo/宿主自定义符号 | `ecs_1752` | 1 |
| demo/宿主自定义符号 | `ecs_1753` | 1 |
| demo/宿主自定义符号 | `ecs_1754` | 1 |
| demo/宿主自定义符号 | `ecs_1755` | 1 |
| demo/宿主自定义符号 | `ecs_1756` | 1 |
| demo/宿主自定义符号 | `ecs_1757` | 1 |
| demo/宿主自定义符号 | `ecs_1758` | 1 |
| demo/宿主自定义符号 | `ecs_1759` | 1 |
| demo/宿主自定义符号 | `ecs_1760` | 1 |
| demo/宿主自定义符号 | `ecs_1761` | 1 |
| demo/宿主自定义符号 | `ecs_1762` | 1 |
| demo/宿主自定义符号 | `ecs_1763` | 1 |
| demo/宿主自定义符号 | `ecs_1764` | 1 |
| demo/宿主自定义符号 | `ecs_1765` | 1 |
| demo/宿主自定义符号 | `ecs_1766` | 1 |
| demo/宿主自定义符号 | `ecs_1767` | 1 |
| demo/宿主自定义符号 | `ecs_1768` | 1 |
| demo/宿主自定义符号 | `ecs_1769` | 1 |
| demo/宿主自定义符号 | `ecs_1770` | 1 |
| demo/宿主自定义符号 | `ecs_1771` | 1 |
| demo/宿主自定义符号 | `ecs_1772` | 1 |
| demo/宿主自定义符号 | `ecs_1773` | 1 |
| demo/宿主自定义符号 | `ecs_1774` | 1 |
| demo/宿主自定义符号 | `ecs_1775` | 1 |
| demo/宿主自定义符号 | `ecs_1776` | 1 |
| demo/宿主自定义符号 | `ecs_1777` | 1 |
| demo/宿主自定义符号 | `ecs_1778` | 1 |
| demo/宿主自定义符号 | `ecs_1779` | 1 |
| demo/宿主自定义符号 | `ecs_1780` | 1 |
| demo/宿主自定义符号 | `ecs_1781` | 1 |
| demo/宿主自定义符号 | `ecs_1782` | 1 |
| demo/宿主自定义符号 | `ecs_1783` | 1 |
| demo/宿主自定义符号 | `ecs_1784` | 1 |
| demo/宿主自定义符号 | `ecs_1785` | 1 |
| demo/宿主自定义符号 | `ecs_1786` | 1 |
| demo/宿主自定义符号 | `ecs_1787` | 1 |
| demo/宿主自定义符号 | `ecs_1788` | 1 |
| demo/宿主自定义符号 | `ecs_1789` | 1 |
| demo/宿主自定义符号 | `ecs_1790` | 1 |
| demo/宿主自定义符号 | `ecs_1791` | 1 |
| demo/宿主自定义符号 | `ecs_1792` | 1 |
| demo/宿主自定义符号 | `ecs_1793` | 1 |
| demo/宿主自定义符号 | `ecs_1794` | 1 |
| demo/宿主自定义符号 | `ecs_1795` | 1 |
| demo/宿主自定义符号 | `ecs_1796` | 1 |
| demo/宿主自定义符号 | `ecs_1797` | 1 |
| demo/宿主自定义符号 | `ecs_1798` | 1 |
| demo/宿主自定义符号 | `ecs_1799` | 1 |
| demo/宿主自定义符号 | `ecs_1800` | 1 |
| demo/宿主自定义符号 | `ecs_1801` | 1 |
| demo/宿主自定义符号 | `ecs_1802` | 1 |
| demo/宿主自定义符号 | `ecs_1803` | 1 |
| demo/宿主自定义符号 | `ecs_1804` | 1 |
| demo/宿主自定义符号 | `ecs_1805` | 1 |
| demo/宿主自定义符号 | `ecs_1806` | 1 |
| demo/宿主自定义符号 | `ecs_1807` | 1 |
| demo/宿主自定义符号 | `ecs_1808` | 1 |
| demo/宿主自定义符号 | `ecs_1809` | 1 |
| demo/宿主自定义符号 | `ecs_1810` | 1 |
| demo/宿主自定义符号 | `ecs_1811` | 1 |
| demo/宿主自定义符号 | `ecs_1812` | 1 |
| demo/宿主自定义符号 | `ecs_1813` | 1 |
| demo/宿主自定义符号 | `ecs_1814` | 1 |
| demo/宿主自定义符号 | `ecs_1815` | 1 |
| demo/宿主自定义符号 | `ecs_1816` | 1 |
| demo/宿主自定义符号 | `ecs_1817` | 1 |
| demo/宿主自定义符号 | `ecs_1818` | 1 |
| demo/宿主自定义符号 | `ecs_1819` | 1 |
| demo/宿主自定义符号 | `ecs_1820` | 1 |
| demo/宿主自定义符号 | `ecs_1821` | 1 |
| demo/宿主自定义符号 | `ecs_1822` | 1 |
| demo/宿主自定义符号 | `ecs_1823` | 1 |
| demo/宿主自定义符号 | `ecs_1824` | 1 |
| demo/宿主自定义符号 | `ecs_1825` | 1 |
| demo/宿主自定义符号 | `ecs_1826` | 1 |
| demo/宿主自定义符号 | `ecs_1827` | 1 |
| demo/宿主自定义符号 | `ecs_1828` | 1 |
| demo/宿主自定义符号 | `ecs_1829` | 1 |
| demo/宿主自定义符号 | `ecs_1830` | 1 |
| demo/宿主自定义符号 | `ecs_1831` | 1 |
| demo/宿主自定义符号 | `ecs_1832` | 1 |
| demo/宿主自定义符号 | `ecs_1833` | 1 |
| demo/宿主自定义符号 | `ecs_1834` | 1 |
| demo/宿主自定义符号 | `ecs_1835` | 1 |
| demo/宿主自定义符号 | `ecs_1836` | 1 |
| demo/宿主自定义符号 | `ecs_1837` | 1 |
| demo/宿主自定义符号 | `ecs_1838` | 1 |
| demo/宿主自定义符号 | `ecs_1839` | 1 |
| demo/宿主自定义符号 | `ecs_1840` | 1 |
| demo/宿主自定义符号 | `ecs_1841` | 1 |
| demo/宿主自定义符号 | `ecs_1842` | 1 |
| demo/宿主自定义符号 | `ecs_1843` | 1 |
| demo/宿主自定义符号 | `ecs_1844` | 1 |
| demo/宿主自定义符号 | `ecs_1845` | 1 |
| demo/宿主自定义符号 | `ecs_1846` | 1 |
| demo/宿主自定义符号 | `ecs_1847` | 1 |
| demo/宿主自定义符号 | `ecs_1848` | 1 |
| demo/宿主自定义符号 | `ecs_1849` | 1 |
| demo/宿主自定义符号 | `ecs_1850` | 1 |
| demo/宿主自定义符号 | `ecs_1851` | 1 |
| demo/宿主自定义符号 | `ecs_1852` | 1 |
| demo/宿主自定义符号 | `ecs_1853` | 1 |
| demo/宿主自定义符号 | `ecs_1854` | 1 |
| demo/宿主自定义符号 | `ecs_1855` | 1 |
| demo/宿主自定义符号 | `ecs_1856` | 1 |
| demo/宿主自定义符号 | `ecs_1857` | 1 |
| demo/宿主自定义符号 | `ecs_1858` | 1 |
| demo/宿主自定义符号 | `ecs_1859` | 1 |
| demo/宿主自定义符号 | `ecs_1860` | 1 |
| demo/宿主自定义符号 | `ecs_1861` | 1 |
| demo/宿主自定义符号 | `ecs_1862` | 1 |
| demo/宿主自定义符号 | `ecs_1863` | 1 |
| demo/宿主自定义符号 | `ecs_1864` | 1 |
| demo/宿主自定义符号 | `ecs_1865` | 1 |
| demo/宿主自定义符号 | `ecs_1866` | 1 |
| demo/宿主自定义符号 | `ecs_1867` | 1 |
| demo/宿主自定义符号 | `ecs_1868` | 1 |
| demo/宿主自定义符号 | `ecs_1869` | 1 |
| demo/宿主自定义符号 | `ecs_1870` | 1 |
| demo/宿主自定义符号 | `ecs_1871` | 1 |
| demo/宿主自定义符号 | `ecs_1872` | 1 |
| demo/宿主自定义符号 | `ecs_1873` | 1 |
| demo/宿主自定义符号 | `ecs_1874` | 1 |
| demo/宿主自定义符号 | `ecs_1875` | 1 |
| demo/宿主自定义符号 | `ecs_1876` | 1 |
| demo/宿主自定义符号 | `ecs_1877` | 1 |
| demo/宿主自定义符号 | `ecs_1878` | 1 |
| demo/宿主自定义符号 | `ecs_1879` | 1 |
| demo/宿主自定义符号 | `ecs_1880` | 1 |
| demo/宿主自定义符号 | `ecs_1881` | 1 |
| demo/宿主自定义符号 | `ecs_1882` | 1 |
| demo/宿主自定义符号 | `ecs_1883` | 1 |
| demo/宿主自定义符号 | `ecs_1884` | 1 |
| demo/宿主自定义符号 | `ecs_1885` | 1 |
| demo/宿主自定义符号 | `ecs_1886` | 1 |
| demo/宿主自定义符号 | `ecs_1887` | 1 |
| demo/宿主自定义符号 | `ecs_1888` | 1 |
| demo/宿主自定义符号 | `ecs_1889` | 1 |
| demo/宿主自定义符号 | `ecs_1890` | 1 |
| demo/宿主自定义符号 | `ecs_1891` | 1 |
| demo/宿主自定义符号 | `ecs_1892` | 1 |
| demo/宿主自定义符号 | `ecs_1893` | 1 |
| demo/宿主自定义符号 | `ecs_1894` | 1 |
| demo/宿主自定义符号 | `ecs_1895` | 1 |
| demo/宿主自定义符号 | `ecs_1896` | 1 |
| demo/宿主自定义符号 | `ecs_1897` | 1 |
| demo/宿主自定义符号 | `ecs_1898` | 1 |
| demo/宿主自定义符号 | `ecs_1899` | 1 |
| demo/宿主自定义符号 | `ecs_1900` | 1 |
| demo/宿主自定义符号 | `ecs_1901` | 1 |
| demo/宿主自定义符号 | `ecs_1902` | 1 |
| demo/宿主自定义符号 | `ecs_1903` | 1 |
| demo/宿主自定义符号 | `ecs_1904` | 1 |
| demo/宿主自定义符号 | `ecs_1905` | 1 |
| demo/宿主自定义符号 | `ecs_1906` | 1 |
| demo/宿主自定义符号 | `ecs_1907` | 1 |
| demo/宿主自定义符号 | `ecs_1908` | 1 |
| demo/宿主自定义符号 | `ecs_1909` | 1 |
| demo/宿主自定义符号 | `ecs_1910` | 1 |
| demo/宿主自定义符号 | `ecs_1911` | 1 |
| demo/宿主自定义符号 | `ecs_1912` | 1 |
| demo/宿主自定义符号 | `ecs_1913` | 1 |
| demo/宿主自定义符号 | `ecs_1914` | 1 |
| demo/宿主自定义符号 | `ecs_1915` | 1 |
| demo/宿主自定义符号 | `ecs_1916` | 1 |
| demo/宿主自定义符号 | `ecs_1917` | 1 |
| demo/宿主自定义符号 | `ecs_1918` | 1 |
| demo/宿主自定义符号 | `ecs_1919` | 1 |
| demo/宿主自定义符号 | `ecs_1920` | 1 |
| demo/宿主自定义符号 | `ecs_1921` | 1 |
| demo/宿主自定义符号 | `ecs_1922` | 1 |
| demo/宿主自定义符号 | `ecs_1923` | 1 |
| demo/宿主自定义符号 | `ecs_1924` | 1 |
| demo/宿主自定义符号 | `ecs_1925` | 1 |
| demo/宿主自定义符号 | `ecs_1926` | 1 |
| demo/宿主自定义符号 | `ecs_1927` | 1 |
| demo/宿主自定义符号 | `ecs_1928` | 1 |
| demo/宿主自定义符号 | `ecs_1929` | 1 |
| demo/宿主自定义符号 | `ecs_1930` | 1 |
| demo/宿主自定义符号 | `ecs_1931` | 1 |
| demo/宿主自定义符号 | `ecs_1932` | 1 |
| demo/宿主自定义符号 | `ecs_1933` | 1 |
| demo/宿主自定义符号 | `ecs_1934` | 1 |
| demo/宿主自定义符号 | `ecs_1935` | 1 |
| demo/宿主自定义符号 | `ecs_1936` | 1 |
| demo/宿主自定义符号 | `ecs_1937` | 1 |
| demo/宿主自定义符号 | `ecs_1938` | 1 |
| demo/宿主自定义符号 | `ecs_1939` | 1 |
| demo/宿主自定义符号 | `ecs_1940` | 1 |
| demo/宿主自定义符号 | `ecs_1941` | 1 |
| demo/宿主自定义符号 | `ecs_1942` | 1 |
| demo/宿主自定义符号 | `ecs_1943` | 1 |
| demo/宿主自定义符号 | `ecs_1944` | 1 |
| demo/宿主自定义符号 | `ecs_1945` | 1 |
| demo/宿主自定义符号 | `ecs_1946` | 1 |
| demo/宿主自定义符号 | `ecs_1947` | 1 |
| demo/宿主自定义符号 | `ecs_1948` | 1 |
| demo/宿主自定义符号 | `ecs_1949` | 1 |
| demo/宿主自定义符号 | `ecs_1950` | 1 |
| demo/宿主自定义符号 | `ecs_1951` | 1 |
| demo/宿主自定义符号 | `ecs_1952` | 1 |
| demo/宿主自定义符号 | `ecs_1953` | 1 |
| demo/宿主自定义符号 | `ecs_1954` | 1 |
| demo/宿主自定义符号 | `ecs_1955` | 1 |
| demo/宿主自定义符号 | `ecs_1956` | 1 |
| demo/宿主自定义符号 | `ecs_1957` | 1 |
| demo/宿主自定义符号 | `ecs_1958` | 1 |
| demo/宿主自定义符号 | `ecs_1959` | 1 |
| demo/宿主自定义符号 | `ecs_1960` | 1 |
| demo/宿主自定义符号 | `ecs_1961` | 1 |
| demo/宿主自定义符号 | `ecs_1962` | 1 |
| demo/宿主自定义符号 | `ecs_1963` | 1 |
| demo/宿主自定义符号 | `ecs_1964` | 1 |
| demo/宿主自定义符号 | `ecs_1965` | 1 |
| demo/宿主自定义符号 | `ecs_1966` | 1 |
| demo/宿主自定义符号 | `ecs_1967` | 1 |
| demo/宿主自定义符号 | `ecs_1968` | 1 |
| demo/宿主自定义符号 | `ecs_1969` | 1 |
| demo/宿主自定义符号 | `ecs_1970` | 1 |
| demo/宿主自定义符号 | `ecs_1971` | 1 |
| demo/宿主自定义符号 | `ecs_1972` | 1 |
| demo/宿主自定义符号 | `ecs_1973` | 1 |
| demo/宿主自定义符号 | `ecs_1974` | 1 |
| demo/宿主自定义符号 | `ecs_1975` | 1 |
| demo/宿主自定义符号 | `ecs_1976` | 1 |
| demo/宿主自定义符号 | `ecs_1977` | 1 |
| demo/宿主自定义符号 | `ecs_1978` | 1 |
| demo/宿主自定义符号 | `ecs_1979` | 1 |
| demo/宿主自定义符号 | `ecs_1980` | 1 |
| demo/宿主自定义符号 | `ecs_1981` | 1 |
| demo/宿主自定义符号 | `ecs_1982` | 1 |
| demo/宿主自定义符号 | `ecs_1983` | 1 |
| demo/宿主自定义符号 | `ecs_1984` | 1 |
| demo/宿主自定义符号 | `ecs_1985` | 1 |
| demo/宿主自定义符号 | `ecs_1986` | 1 |
| demo/宿主自定义符号 | `ecs_1987` | 1 |
| demo/宿主自定义符号 | `ecs_1988` | 1 |
| demo/宿主自定义符号 | `ecs_1989` | 1 |
| demo/宿主自定义符号 | `ecs_1990` | 1 |
| demo/宿主自定义符号 | `ecs_1991` | 1 |
| demo/宿主自定义符号 | `ecs_1992` | 1 |
| demo/宿主自定义符号 | `ecs_1993` | 1 |
| demo/宿主自定义符号 | `ecs_1994` | 1 |
| demo/宿主自定义符号 | `ecs_1995` | 1 |
| demo/宿主自定义符号 | `ecs_1996` | 1 |
| demo/宿主自定义符号 | `ecs_1997` | 1 |
| demo/宿主自定义符号 | `ecs_1998` | 1 |
| demo/宿主自定义符号 | `ecs_1999` | 1 |
| demo/宿主自定义符号 | `os_user_info` | 1 |
| demo/宿主自定义符号 | `ui_username` | 1 |
| demo/宿主自定义符号 | `hash_new` | 1 |
| demo/宿主自定义符号 | `hash_update` | 1 |
| demo/宿主自定义符号 | `hash_digest` | 1 |
| demo/宿主自定义符号 | `buf_length` | 1 |
| demo/宿主自定义符号 | `ee_on` | 1 |
| demo/宿主自定义符号 | `ee_emit` | 1 |
| demo/宿主自定义符号 | `bad_ctor` | 1 |
| demo/宿主自定义符号 | `sys_argc` | 1 |
| demo/宿主自定义符号 | `sys_exit` | 1 |
| demo/宿主自定义符号 | `sys_argv` | 1 |
| demo/宿主自定义符号 | `sys_write_file` | 1 |
| demo/宿主自定义符号 | `sys_read_file` | 1 |
| sa_std 运行时/插件符号 | `sa_task_spawn` | 9 |
| sa_std 运行时/插件符号 | `sa_task_join` | 8 |
| sa_std 运行时/插件符号 | `sa_chan_make` | 6 |
| sa_std 运行时/插件符号 | `sa_pthread_join` | 5 |
| sa_std 运行时/插件符号 | `sa_chan_send` | 5 |
| sa_std 运行时/插件符号 | `sa_task_sleep_ms` | 4 |
| sa_std 运行时/插件符号 | `sa_http_client_new` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_req_new` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_req_add_header` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_req_set_body` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_req_send` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_resp_status` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_resp_body_reader` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_resp_read_chunk` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_body_reader_free` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_resp_free` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_req_free` | 3 |
| sa_std 运行时/插件符号 | `sa_http_client_free` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_new` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_start` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_accept` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_req_get_path` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_req_get_header` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_req_get_body` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_resp_stream_new` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_resp_stream_write` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_resp_stream_flush` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_resp_stream_end` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_resp_stream_free` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_req_free` | 3 |
| sa_std 运行时/插件符号 | `sa_http_server_free` | 3 |
| sa_std 运行时/插件符号 | `sa_chan_recv` | 3 |
| sa_std 运行时/插件符号 | `sa_esc_html` | 2 |
| sa_std 运行时/插件符号 | `sa_chan_select` | 2 |
| sa_std 运行时/插件符号 | `sa_sync_mutex_lock` | 2 |
| sa_std 运行时/插件符号 | `sa_sync_mutex_new` | 2 |
| sa_std 运行时/插件符号 | `sa_cookie_jar_new` | 1 |
| sa_std 运行时/插件符号 | `sa_cookie_jar_store` | 1 |
| sa_std 运行时/插件符号 | `sa_cookie_jar_count` | 1 |
| sa_std 运行时/插件符号 | `sa_cookie_jar_header` | 1 |
| sa_std 运行时/插件符号 | `sa_cookie_jar_free` | 1 |
| sa_std 运行时/插件符号 | `sa_std_tls_client_config_new` | 1 |
| sa_std 运行时/插件符号 | `sa_std_tls_client_config_add_ca_memory` | 1 |
| sa_std 运行时/插件符号 | `sa_std_tls_client_config_free` | 1 |
| sa_std 运行时/插件符号 | `sa_std_net_udp_bind` | 1 |
| sa_std 运行时/插件符号 | `sa_std_net_socket_setsockopt_int` | 1 |
| sa_std 运行时/插件符号 | `sa_std_net_socket_getsockopt_int` | 1 |
| sa_std 运行时/插件符号 | `sa_std_process_id` | 1 |
| sa_std 运行时/插件符号 | `sa_sync_mutex_unlock` | 1 |
| sa_std 运行时/插件符号 | `sa_task_yield` | 1 |
| sa_std 运行时/插件符号 | `sa_sync_waitgroup_done` | 1 |
| sa_std 运行时/插件符号 | `sa_sync_waitgroup_new` | 1 |
| sa_std 运行时/插件符号 | `sa_sync_waitgroup_add` | 1 |
| sa_std 运行时/插件符号 | `sa_sync_waitgroup_wait` | 1 |
| sa_std 运行时/插件符号 | `sa_coop_take_result` | 1 |
| sa_std 运行时/插件符号 | `sa_coop_finish` | 1 |
| sa_std 运行时/插件符号 | `sa_coop_run_main` | 1 |
| sa_std 运行时/插件符号 | `sa_math_floor` | 1 |
| sa_std 运行时/插件符号 | `sa_math_ceil` | 1 |
| sa_std 运行时/插件符号 | `sa_math_sqrt` | 1 |
| sa_std 运行时/插件符号 | `sa_math_sin` | 1 |
| sa_std 运行时/插件符号 | `sa_math_cos` | 1 |
| sa_std 运行时/插件符号 | `sa_math_pow` | 1 |
| sa_std 运行时/插件符号 | `sa_math_random` | 1 |
| sa_std 运行时/插件符号 | `sa_global_u64_add` | 1 |
| sa_std 运行时/插件符号 | `sa_std_compress_supported` | 1 |
| sa_std 运行时/插件符号 | `sa_std_compress_encode` | 1 |
| sa_std 运行时/插件符号 | `sa_std_compress_buffer_data` | 1 |
| sa_std 运行时/插件符号 | `sa_std_compress_buffer_len` | 1 |
| sa_std 运行时/插件符号 | `sa_std_compress_decode` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_parse` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_count` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_part_body` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_part_name` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_part_filename` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_builder_new` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_builder_add_field` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_builder_add_file` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_builder_content_type` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_builder_finish` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_buffer_len` | 1 |
| sa_std 运行时/插件符号 | `sa_std_multipart_buffer_data` | 1 |
| sa_std 运行时/插件符号 | `sa_std_fs_open_write` | 1 |
| sa_std 运行时/插件符号 | `sa_std_fs_open_read` | 1 |
| sa_std 运行时/插件符号 | `sa_std_read` | 1 |
| sa_std 运行时/插件符号 | `sa_chan_close` | 1 |
| 格式化运行时 | `sa_fmt_u64` | 19 |
| 格式化运行时 | `sa_fmt_buffer_data` | 19 |
| 格式化运行时 | `sa_fmt_buffer_len` | 19 |
| 格式化运行时 | `sa_fmt_buffer_free` | 19 |
| libgcc/crt 对象依赖（链接层已解决） | `_Unwind_Resume` | 10 |
| libgcc/crt 对象依赖（链接层已解决） | `__gcc_personality_v0` | 10 |
| libgcc/crt 对象依赖（链接层已解决） | `_init` | 10 |
| libgcc/crt 对象依赖（链接层已解决） | `_fini` | 10 |
| libgcc/crt 对象依赖（链接层已解决） | `_DYNAMIC` | 10 |
| SIMD/检索加速族 | `sa_b64dec_simd` | 7 |
| SIMD/检索加速族 | `sa_hexdec_simd` | 7 |
| SIMD/检索加速族 | `sa_mfind_u8` | 6 |
| SIMD/检索加速族 | `sa_mfind_u32` | 4 |
| SIMD/检索加速族 | `sa_hexdec` | 3 |
| SIMD/检索加速族 | `sa_b64dec` | 2 |
| OS/线程 FFI | `fd_open` | 6 |
| OS/线程 FFI | `fd_close` | 6 |
| OS/线程 FFI | `pthread_spawn` | 5 |
| OS/线程 FFI | `fd_read` | 3 |
| OS/线程 FFI | `pthread_drop` | 3 |
| JS 宿主运行时 | `sa_js_value_release` | 6 |
| JS 宿主运行时 | `sa_js_make_callback` | 2 |
| JS 宿主运行时 | `sa_js_callback_poll` | 1 |
| 文件系统宿主 | `sa_fs_file_write_all` | 1 |
| 文件系统宿主 | `sa_fs_file_flush` | 1 |
| 文件系统宿主 | `sa_fs_file_close` | 1 |

S2 仍 undefined 的文件数：116；符号种数：2140。

## 5. (a) 多文件联链假象（family-1 以外）

| 文件 | 原 S1 undefined | S2 asm 编译 (ms) | 证据 |
| --- | --- | ---: | --- |
| demos/c/201_pkg_manifest_basic/main.sa | entry_value | 14.072 | run_rc=0 stdout='201\n' |
| demos/c/201_pkg_manifest_basic/pkg/manifest.sa | meta_value | 16.263 | run_rc=0 stdout='201\n' |
| demos/c/201_pkg_manifest_basic/src/entry.sa | manifest_value | 15.142 | run_rc=0 stdout='201\n' |
| demos/c/202_pkg_dependencies_local/main.sa | lib_value | 14.621 | run_rc=0 stdout='202\n' |
| demos/c/202_pkg_dependencies_local/src/lib.sa | local_dep_value | 13.397 | run_rc=0 stdout='202\n' |
| demos/c/203_pkg_dependencies_git/main.sa | lib_value | 17.697 | run_rc=0 stdout='203\n' |
| demos/c/203_pkg_dependencies_git/src/lib.sa | git_dep_value | 17.725 | run_rc=0 stdout='203\n' |
| demos/c/204_pkg_dependencies_registry/main.sa | lib_value | 18.691 | run_rc=0 stdout='204\n' |
| demos/c/204_pkg_dependencies_registry/src/lib.sa | codec_value | 16.881 | run_rc=0 stdout='204\n' |
| demos/c/205_pkg_cyclic_dependency_reject/main.sa | pkg_a_value | 14.874 | run_rc=205 stdout='' |
| demos/c/206_pkg_version_resolution/main.sa | resolved_value | 11.900 | run_rc=0 stdout='206\n' |
| demos/c/206_pkg_version_resolution/resolver/index.sa | v123_package_offset,v140_package_offset | 13.928 | run_rc=0 stdout='206\n' |
| demos/c/206_pkg_version_resolution/versions/v1_2_3/index.sa | v123_leaf_offset | 14.384 | run_rc=0 stdout='206\n' |
| demos/c/206_pkg_version_resolution/versions/v1_4_0/index.sa | v140_leaf_offset | 13.217 | run_rc=0 stdout='206\n' |
| demos/c/207_pkg_multiple_versions_conflict/packages/v1_0_0/index.sa | dep_value | 12.353 | run_rc=0 stdout='' |
| demos/c/207_pkg_multiple_versions_conflict/packages/v2_0_0/index.sa | dep_value | 13.576 | run_rc=0 stdout='' |
| demos/c/208_pkg_dev_dependencies/dev/tests/index.sa | dev_helper_value | 14.725 | run_rc=0 stdout='208\n' |
| demos/c/208_pkg_dev_dependencies/src/index.sa | src_helper_value | 15.233 | run_rc=0 stdout='208\n' |
| demos/c/209_pkg_build_dependencies/src/index.sa | src_helper_value,generated_artifact_offset | 18.054 | run_rc=0 stdout='209\n' |
| demos/c/210_pkg_workspace_root/main.sa | workspace_total | 16.048 | run_rc=0 stdout='210\n' |
| demos/c/210_pkg_workspace_root/workspace/index.sa | alpha_package_value,beta_package_value | 12.014 | run_rc=0 stdout='210\n' |
| demos/c/210_pkg_workspace_root/workspace/members/alpha/index.sa | alpha_helper_value | 14.911 | run_rc=0 stdout='210\n' |
| demos/c/210_pkg_workspace_root/workspace/members/beta/index.sa | beta_helper_value | 13.414 | run_rc=0 stdout='210\n' |
| demos/c/211_pkg_workspace_inheritance/main.sa | workspace_total | 17.358 | run_rc=0 stdout='211\n' |
| demos/c/211_pkg_workspace_inheritance/workspace/index.sa | workspace_base_value,shared_config_value,app_package_value,t | 13.038 | run_rc=0 stdout='211\n' |
| demos/c/211_pkg_workspace_inheritance/workspace/members/app/index.sa | app_helper_value | 12.265 | run_rc=0 stdout='211\n' |
| demos/c/211_pkg_workspace_inheritance/workspace/members/tool/index.sa | tool_helper_value | 12.643 | run_rc=0 stdout='211\n' |
| demos/c/212_pkg_feature_flags/src/flags/index.sa | flags_helper_value | 13.228 | run_rc=0 stdout='212\n' |
| demos/c/212_pkg_feature_flags/src/index.sa | flags_package_value | 11.812 | run_rc=0 stdout='212\n' |
| demos/c/213_pkg_default_features/src/defaults/index.sa | defaults_helper_value | 13.399 | run_rc=0 stdout='213\n' |
| demos/c/213_pkg_default_features/src/index.sa | defaults_package_value | 18.274 | run_rc=0 stdout='213\n' |
| demos/c/214_pkg_target_specific_deps/src/index.sa | targets_package_value | 13.311 | run_rc=0 stdout='214\n' |
| demos/c/214_pkg_target_specific_deps/src/targets/helpers/index.sa | native_target_value,portable_target_value | 15.442 | run_rc=0 stdout='214\n' |
| demos/c/214_pkg_target_specific_deps/src/targets/index.sa | targets_helper_value | 12.447 | run_rc=0 stdout='214\n' |
| demos/c/215_pkg_patch_override/src/index.sa | patches_package_value | 11.916 | run_rc=0 stdout='215\n' |
| demos/c/215_pkg_patch_override/src/patches/helpers/index.sa | override_patch_value | 13.978 | run_rc=0 stdout='215\n' |
| demos/c/215_pkg_patch_override/src/patches/helpers/override.sa | upstream_patch_value | 14.593 | run_rc=0 stdout='215\n' |
| demos/c/215_pkg_patch_override/src/patches/index.sa | patches_helper_value | 14.630 | run_rc=0 stdout='215\n' |
| demos/c/216_pkg_profile_release/src/index.sa | release_package_value | 14.849 | run_rc=0 stdout='216\n' |
| demos/c/216_pkg_profile_release/src/profiles/release/index.sa | release_helper_value | 13.546 | run_rc=0 stdout='216\n' |
| demos/c/217_pkg_profile_debug/src/index.sa | debug_package_value | 14.375 | run_rc=0 stdout='217\n' |
| demos/c/217_pkg_profile_debug/src/profiles/debug/index.sa | debug_helper_value | 12.639 | run_rc=0 stdout='217\n' |
| demos/c/218_pkg_metadata_custom/src/index.sa | metadata_package_value | 15.457 | run_rc=0 stdout='218\n' |
| demos/c/218_pkg_metadata_custom/src/metadata/index.sa | metadata_helper_value | 12.140 | run_rc=0 stdout='218\n' |
| demos/c/219_pkg_bin_multiple/bin/alpha/index.sa | alpha_impl_value | 12.594 | run_rc=0 stdout='219\n' |
| demos/c/219_pkg_bin_multiple/bin/beta/index.sa | beta_impl_value | 13.371 | run_rc=0 stdout='219\n' |
| demos/c/219_pkg_bin_multiple/bin/index.sa | alpha_total_value,beta_total_value | 12.760 | run_rc=0 stdout='219\n' |
| demos/c/219_pkg_bin_multiple/main.sa | bins_total | 13.465 | run_rc=0 stdout='219\n' |
| demos/c/220_pkg_lib_dynamic/host/index.sa | sa_library_dynamic_value,host_wrapper_bonus | 13.119 | run_rc=0 stdout='220\n' |
| demos/c/220_pkg_lib_dynamic/lib/index.sa | library_impl_value | 22.180 | run_rc=0 stdout='220\n' |
| demos/c/220_pkg_lib_dynamic/main.sa | host_total_value | 16.614 | run_rc=0 stdout='220\n' |
| demos/c/221_mod_relative_import/chain/step.sa | seed_value | 17.077 | run_rc=0 stdout='221\n' |
| demos/c/221_mod_relative_import/helper.sa | step_value | 14.786 | run_rc=0 stdout='221\n' |
| demos/c/221_mod_relative_import/main.sa | helper_value | 14.686 | run_rc=0 stdout='221\n' |
| demos/c/222_mod_absolute_import/main.sa | shared_root_value | 14.420 | run_rc=0 stdout='222\n' |
| demos/c/222_mod_absolute_import/shared/root/codec/index.sa | shared_root_leaf | 17.866 | run_rc=0 stdout='222\n' |
| demos/c/222_mod_absolute_import/shared/root/index.sa | shared_root_codec | 12.179 | run_rc=0 stdout='222\n' |
| demos/c/223_mod_visibility_private/internal/bridge.sa | private_seed | 12.729 | run_rc=0 stdout='223\n' |
| demos/c/223_mod_visibility_private/main.sa | public_value | 11.732 | run_rc=0 stdout='223\n' |
| demos/c/223_mod_visibility_private/public/index.sa | internal_value | 11.943 | run_rc=0 stdout='223\n' |
| demos/c/224_mod_reexport_pub_use/bridge/deep/value.sa | deep_seed | 14.420 | run_rc=0 stdout='224\n' |
| demos/c/224_mod_reexport_pub_use/bridge/index.sa | deep_value | 12.843 | run_rc=0 stdout='224\n' |
| demos/c/224_mod_reexport_pub_use/main.sa | bridge_value | 13.456 | run_rc=0 stdout='224\n' |
| demos/c/225_mod_namespace_prefix/main.sa | ns_prefix_value | 12.863 | run_rc=0 stdout='225\n' |
| demos/c/225_mod_namespace_prefix/ns/prefix/index.sa | ns_prefix_alpha,ns_prefix_beta | 21.204 | run_rc=0 stdout='225\n' |
| demos/c/226_mod_cyclic_import_detect/cycle/core/a.sa | cycle_a_seed | 12.578 | run_rc=226 stdout='' |
| demos/c/226_mod_cyclic_import_detect/cycle/core/b.sa | cycle_b_seed | 13.200 | run_rc=226 stdout='' |
| demos/c/226_mod_cyclic_import_detect/cycle/core/index.sa | cycle_a_value | 15.655 | run_rc=226 stdout='' |
| demos/c/226_mod_cyclic_import_detect/cycle/index.sa | cycle_core_value | 16.982 | run_rc=226 stdout='' |
| demos/c/226_mod_cyclic_import_detect/main.sa | cycle_value | 13.126 | run_rc=226 stdout='' |
| demos/c/227_mod_shadowing_prevention/main.sa | shadow_registry_value | 14.258 | run_rc=1 stdout='error\n' |
| demos/c/227_mod_shadowing_prevention/shadow/left/index.sa | left_seed_value | 19.056 | run_rc=1 stdout='error\n' |
| demos/c/227_mod_shadowing_prevention/shadow/registry/index.sa | left_value,right_value | 16.554 | run_rc=1 stdout='error\n' |
| demos/c/227_mod_shadowing_prevention/shadow/right/index.sa | right_seed_value | 17.244 | run_rc=1 stdout='error\n' |
| demos/c/228_mod_iface_separation/main.sa | contract_score | 16.201 | run_rc=1 stdout='error\n' |
| demos/c/229_mod_layout_injection/main.sa | record_mix | 24.539 | run_rc=1 stdout='error\n' |
| demos/c/230_mod_std_prelude/main.sa | prelude_value | 11.484 | run_rc=0 stdout='230\n' |
| demos/c/230_mod_std_prelude/prelude/index.sa | prelude_seed | 18.262 | run_rc=0 stdout='230\n' |
| demos/c/231_mod_directory_module/main.sa | directory_value | 12.984 | run_rc=0 stdout='231\n' |
| demos/c/231_mod_directory_module/module/index.sa | module_tree_value | 18.317 | run_rc=0 stdout='231\n' |
| demos/c/231_mod_directory_module/module/tree/index.sa | module_leaf_value | 16.721 | run_rc=0 stdout='231\n' |
| demos/c/232_mod_conditional_import/main.sa | selected_value | 12.713 | run_rc=0 stdout='232\n' |
| demos/c/232_mod_conditional_import/profiles/index.sa | native_value | 17.590 | run_rc=0 stdout='232\n' |
| demos/c/232_mod_conditional_import/profiles/native/index.sa | native_seed | 13.724 | run_rc=0 stdout='232\n' |
| demos/c/232_mod_conditional_import/profiles/portable/index.sa | portable_seed | 13.437 | run_rc=0 stdout='232\n' |
| demos/c/233_mod_alias_import/alias/deep/index.sa | alias_seed | 12.975 | run_rc=0 stdout='233\n' |
| demos/c/233_mod_alias_import/alias/index.sa | alias_deep_value | 13.875 | run_rc=0 stdout='233\n' |
| demos/c/233_mod_alias_import/main.sa | alias_value | 12.637 | run_rc=0 stdout='233\n' |
| demos/c/234_mod_unused_import_lint/lint/index.sa | lint_used_value | 12.925 | run_rc=0 stdout='234\n' |
| demos/c/234_mod_unused_import_lint/lint/unused/index.sa | lint_unused_seed | 12.775 | run_rc=0 stdout='234\n' |
| demos/c/234_mod_unused_import_lint/lint/used/index.sa | lint_used_seed | 12.924 | run_rc=0 stdout='234\n' |
| demos/c/234_mod_unused_import_lint/main.sa | lint_value | 19.213 | run_rc=0 stdout='234\n' |
| demos/c/235_mod_transitive_dependency/dep/index.sa | dep_mid_value | 13.695 | run_rc=0 stdout='235\n' |
| demos/c/235_mod_transitive_dependency/dep/mid.sa | dep_leaf_value | 15.256 | run_rc=0 stdout='235\n' |
| demos/c/235_mod_transitive_dependency/main.sa | transitive_value | 13.367 | run_rc=0 stdout='235\n' |
| demos/c/235_mod_transitive_dependency/mid.sa | leaf_value | 16.127 | run_rc=0 stdout='235\n' |
| demos/c/236_mod_extern_block_grouping/ffi/group/bridge.sa | ffi_seed | 11.762 | run_rc=1 stdout='error\n' |
| demos/c/236_mod_extern_block_grouping/ffi/group/index.sa | ffi_probe,ffi_reset | 19.942 | run_rc=1 stdout='error\n' |
| demos/c/236_mod_extern_block_grouping/main.sa | ffi_group_value | 17.254 | run_rc=1 stdout='error\n' |
| demos/c/237_mod_inline_submodule/main.sa | submodule_value | 12.617 | run_rc=0 stdout='237\n' |
| demos/c/237_mod_inline_submodule/submodule/index.sa | inline_value | 19.947 | run_rc=0 stdout='237\n' |
| demos/c/237_mod_inline_submodule/submodule/inline/index.sa | inline_seed | 12.053 | run_rc=0 stdout='237\n' |
| demos/c/238_mod_path_resolution_order/main.sa | path_value | 17.770 | run_rc=0 stdout='238\n' |
| demos/c/238_mod_path_resolution_order/paths/first/index.sa | first_seed | 14.671 | run_rc=0 stdout='238\n' |
| demos/c/238_mod_path_resolution_order/paths/index.sa | first_path_value,second_path_value | 23.126 | run_rc=0 stdout='238\n' |
| demos/c/238_mod_path_resolution_order/paths/second/index.sa | second_seed | 13.222 | run_rc=0 stdout='238\n' |
| demos/c/239_mod_version_suffix_isolation/main.sa | versioned_value | 12.891 | run_rc=0 stdout='239\n' |
| demos/c/239_mod_version_suffix_isolation/versions/index.sa | v1_value,v2_value | 11.524 | run_rc=0 stdout='239\n' |
| demos/c/239_mod_version_suffix_isolation/versions/v1/index.sa | v1_seed | 22.633 | run_rc=0 stdout='239\n' |
| demos/c/239_mod_version_suffix_isolation/versions/v2/index.sa | v2_seed | 16.009 | run_rc=0 stdout='239\n' |
| demos/c/240_mod_entry_point_override/entry/default/index.sa | default_seed | 14.700 | run_rc=0 stdout='240\n' |
| demos/c/240_mod_entry_point_override/entry/index.sa | override_entry_value | 14.673 | run_rc=0 stdout='240\n' |
| demos/c/240_mod_entry_point_override/entry/override/index.sa | override_seed | 13.878 | run_rc=0 stdout='240\n' |
| demos/c/240_mod_entry_point_override/main.sa | entry_value | 13.810 | run_rc=0 stdout='240\n' |
| demos/c/241_contract_layout_stability/consumer/point_consumer.sa | point_bridge_value | 16.157 | run_rc=1 stdout='error\n' |
| demos/c/241_contract_layout_stability/main.sa | point_consumer_value | 11.690 | run_rc=1 stdout='error\n' |
| demos/c/242_contract_opaque_struct/consumer/opaque_consumer.sa | opaque_bridge_value | 13.822 | run_rc=-11 stdout='' |
| demos/c/242_contract_opaque_struct/main.sa | opaque_consumer_value | 12.080 | run_rc=-11 stdout='' |
| demos/c/243_contract_sig_mismatch_link/consumer/broken_consumer.sa | link_target | 11.570 | run_rc=0 stdout='243\n' |
| demos/c/243_contract_sig_mismatch_link/main.sa | broken_consumer_value | 13.830 | run_rc=0 stdout='243\n' |
| demos/c/244_contract_vtable_export/consumer/vtable_consumer.sa | BUTTON_VT | 17.868 | run_rc=-4 stdout='' |
| demos/c/244_contract_vtable_export/main.sa | vtable_consumer_value | 15.279 | run_rc=-11 stdout='' |
| demos/c/245_contract_generic_monomorph_share/consumer/generic_consumer.sa | shared_value | 15.190 | run_rc=0 stdout='245\n' |
| demos/c/245_contract_generic_monomorph_share/main.sa | generic_consumer_value | 15.705 | run_rc=0 stdout='245\n' |
| demos/c/246_contract_semver_minor_update/consumer/minor_consumer.sa | minor_value,minor_extension | 13.771 | run_rc=0 stdout='246\n' |
| demos/c/246_contract_semver_minor_update/main.sa | minor_consumer_value | 13.756 | run_rc=0 stdout='246\n' |
| demos/c/247_contract_semver_major_break/consumer/major_consumer.sa | major_value | 13.584 | run_rc=0 stdout='247\n' |
| demos/c/247_contract_semver_major_break/main.sa | major_consumer_value | 13.725 | run_rc=0 stdout='247\n' |
| demos/c/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa | boundary | 22.971 | run_rc=1 stdout='error\n' |
| demos/c/248_contract_ffi_boundary_trust/main.sa | boundary_consumer_value | 15.842 | run_rc=1 stdout='error\n' |
| demos/c/249_contract_macro_export/consumer/macro_consumer.sa | macro_value | 17.262 | run_rc=0 stdout='249\n' |
| demos/c/249_contract_macro_export/main.sa | macro_consumer_value | 13.926 | run_rc=0 stdout='249\n' |
| demos/c/250_contract_const_export/consumer/const_consumer.sa | const_value | 14.367 | run_rc=0 stdout='250\n' |
| demos/c/250_contract_const_export/main.sa | const_consumer_value | 14.814 | run_rc=0 stdout='250\n' |
| demos/c/251_contract_resource_ownership/consumer/ownership_consumer.sa | take_ownership | 12.241 | run_rc=1 stdout='error\n' |
| demos/c/251_contract_resource_ownership/main.sa | ownership_consumer_value | 12.050 | run_rc=1 stdout='error\n' |
| demos/c/252_contract_error_code_mapping/consumer/error_consumer.sa | map_error | 14.905 | run_rc=0 stdout='252\n' |
| demos/c/252_contract_error_code_mapping/main.sa | error_consumer_value | 13.886 | run_rc=0 stdout='252\n' |
| demos/c/253_contract_callback_registration/consumer/callback_consumer.sa | CALLBACK_VT,register | 23.995 | run_rc=-11 stdout='' |
| demos/c/253_contract_callback_registration/main.sa | callback_consumer_value | 15.315 | run_rc=-11 stdout='' |
| demos/c/254_contract_plugin_system/consumer/plugin_consumer.sa | plugin_dispatch | 15.239 | run_rc=0 stdout='254\n' |
| demos/c/254_contract_plugin_system/main.sa | plugin_consumer_value | 20.063 | run_rc=0 stdout='254\n' |
| demos/c/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa | allocator_swap | 27.110 | run_rc=1 stdout='error\n' |
| demos/c/255_contract_memory_allocator_swap/main.sa | allocator_consumer_value | 22.034 | run_rc=1 stdout='error\n' |
| demos/c/256_contract_panic_handler_propagate/consumer/panic_consumer.sa | panic_hook | 14.049 | run_rc=0 stdout='256\n' |
| demos/c/256_contract_panic_handler_propagate/main.sa | panic_consumer_value | 14.980 | run_rc=0 stdout='256\n' |
| demos/c/257_contract_log_facade/consumer/log_consumer.sa | log_emit | 15.443 | run_rc=0 stdout='257\n' |
| demos/c/257_contract_log_facade/main.sa | log_consumer_value | 14.007 | run_rc=0 stdout='257\n' |
| demos/c/258_contract_thread_local_isolation/consumer/tls_consumer.sa | tls_write | 15.043 | run_rc=1 stdout='error\n' |
| demos/c/258_contract_thread_local_isolation/main.sa | tls_consumer_value | 22.362 | run_rc=1 stdout='error\n' |
| demos/c/259_contract_static_init_order/consumer/init_consumer.sa | init_first,init_second | 18.001 | run_rc=0 stdout='259\n' |
| demos/c/259_contract_static_init_order/main.sa | init_consumer_value | 13.845 | run_rc=0 stdout='259\n' |
| demos/c/260_contract_deprecated_warning/consumer/deprecated_consumer.sa | legacy_value | 16.836 | run_rc=0 stdout='260\n' |
| demos/c/260_contract_deprecated_warning/main.sa | deprecated_consumer_value | 12.834 | run_rc=0 stdout='260\n' |
| demos/c/261_build_rs_codegen_saasm/main.sa | codegen_value | 13.093 | run_rc=0 stdout='261\n' |
| demos/c/262_build_bindgen_c_header/main.sa | bindgen_value | 11.602 | run_rc=0 stdout='262\n' |
| demos/c/263_build_asset_bundling/main.sa | asset_bundle_value | 11.874 | run_rc=0 stdout='263\n' |
| demos/c/264_build_env_var_injection/main.sa | env_profile_value | 16.325 | run_rc=0 stdout='264\n' |
| demos/c/265_build_custom_linker_script/main.sa | link_plan_value | 17.374 | run_rc=0 stdout='265\n' |
| demos/c/266_build_pre_compile_hook/main.sa | precompile_value | 20.287 | run_rc=0 stdout='266\n' |
| demos/c/267_build_post_compile_hook/main.sa | postcompile_value | 14.141 | run_rc=0 stdout='267\n' |
| demos/c/268_build_cross_compile_wasm/main.sa | wasm_profile_value,wasm_profile_count | 17.672 | run_rc=0 stdout='268\n' |
| demos/c/269_build_cross_compile_windows/main.sa | windows_profile_value,windows_profile_count | 12.874 | run_rc=0 stdout='269\n' |
| demos/c/270_build_sysroot_custom/main.sa | sysroot_layout_value,sysroot_layout_count | 14.148 | run_rc=0 stdout='270\n' |
| demos/c/271_build_optimization_passes/main.sa | optimization_passes_value,optimization_passes_count | 12.972 | run_rc=0 stdout='271\n' |
| demos/c/272_build_sanitizer_flags/main.sa | sanitizer_flags_value,sanitizer_flags_count | 13.305 | run_rc=0 stdout='272\n' |
| demos/c/273_build_test_harness/main.sa | harness_index_value,harness_index_count | 13.914 | run_rc=0 stdout='273\n' |
| demos/c/274_build_benchmark_runner/main.sa | benchmark_runner_value,benchmark_runner_count | 13.340 | run_rc=0 stdout='274\n' |
| demos/c/275_build_doc_generator/main.sa | doc_index_value,doc_index_count | 12.015 | run_rc=0 stdout='275\n' |
| demos/c/276_build_incremental_caching/main.sa | cache_state_value,cache_state_count | 14.751 | run_rc=0 stdout='276\n' |
| demos/c/277_build_parallel_compilation/main.sa | parallel_schedule_value,parallel_schedule_count | 13.190 | run_rc=0 stdout='277\n' |
| demos/c/278_build_reproducible_builds/main.sa | repro_build_value,repro_build_count | 11.779 | run_rc=0 stdout='278\n' |
| demos/c/279_build_artifact_caching_remote/main.sa | remote_cache_value,remote_cache_count | 13.629 | run_rc=0 stdout='279\n' |
| demos/c/280_build_ci_cd_integration/main.sa | ci_pipeline_value,ci_pipeline_count | 12.509 | run_rc=0 stdout='280\n' |
| demos/c/281_ffi_link_system_libc/main.sa | libc_probe_gate | 14.384 | run_rc=1 stdout='error\n' |
| demos/c/282_ffi_link_static_c_lib/main.sa | static_probe_gate | 16.733 | run_rc=1 stdout='error\n' |
| demos/c/283_ffi_link_dynamic_c_lib/main.sa | dynamic_probe_gate | 14.565 | run_rc=1 stdout='error\n' |
| demos/c/284_ffi_pkg_config_integration/main.sa | pkg_config_probe_gate | 17.895 | run_rc=1 stdout='error\n' |
| demos/c/285_ffi_objective_c_framework/main.sa | objc_framework_gate | 13.496 | run_rc=1 stdout='error\n' |
| demos/c/286_ffi_rust_staticlib_integration/main.sa | rust_staticlib_gate | 12.325 | run_rc=1 stdout='error\n' |
| demos/c/287_ffi_zig_export_integration/main.sa | zig_entry | 14.399 | run_rc=0 stdout='287\n' |
| demos/c/288_ffi_cxx_name_mangling/main.sa | cxx_name_gate | 13.995 | run_rc=1 stdout='error\n' |
| demos/c/289_ffi_opaque_handle_passing/main.sa | handle_gate | 12.565 | run_rc=1 stdout='error\n' |
| demos/c/290_ffi_callback_thunk/main.sa | CALLBACK_VT,callback_thunk | 13.094 | run_rc=-11 stdout='' |
| demos/c/291_eco_wasm_host_imports/main.sa | wasm_guest_entry | 18.611 | run_rc=1 stdout='error\n' |
| demos/c/292_eco_wasm_memory_export/main.sa | wasm_memory_export | 13.115 | run_rc=1 stdout='error\n' |
| demos/c/293_eco_embedded_no_os/main.sa | embedded_start | 12.411 | run_rc=1 stdout='error\n' |
| demos/c/294_eco_os_kernel_module/main.sa | kernel_module_entry | 12.020 | run_rc=1 stdout='error\n' |
| demos/c/295_eco_bpf_ebpf_bytecode/main.sa | ebpf_guest_entry | 12.549 | run_rc=1 stdout='error\n' |
| demos/c/296_eco_gpu_ptx_shader/main.sa | gpu_shader_entry | 13.531 | run_rc=1 stdout='error\n' |
| demos/c/297_eco_game_engine_ecs/main.sa | engine_scene_step | 12.734 | run_rc=1 stdout='error\n' |
| demos/c/298_eco_cryptography_simd/main.sa | crypto_hash_entry | 11.325 | run_rc=1 stdout='error\n' |
| demos/c/299_eco_language_server_protocol/main.sa | lsp_server_entry | 17.560 | run_rc=1 stdout='error\n' |
| demos/c/300_eco_sa_lang_registry_publish/main.sa | registry_publish_entry | 12.215 | run_rc=1 stdout='error\n' |
| demos/c/476_const_float/consumer/float_consumer.sa | float_const_value | 12.479 | run_rc=0 stdout='476\n' |
| demos/c/476_const_float/main.sa | float_consumer_value | 11.541 | run_rc=0 stdout='476\n' |
| demos/c/477_error_map_float/consumer/error_float_consumer.sa | map_code_to_float | 14.503 | run_rc=0 stdout='477\n' |
| demos/c/477_error_map_float/main.sa | error_float_consumer_value | 16.085 | run_rc=0 stdout='477\n' |
| demos/c/478_vtable_export_float/consumer/float_vtable_consumer.sa | FLOAT_VT | 15.506 | run_rc=0 stdout='478\n' |
| demos/c/478_vtable_export_float/main.sa | float_vtable_consumer_value | 14.914 | run_rc=0 stdout='478\n' |
| demos/c/479_ownership_float/consumer/ownership_float_consumer.sa | make_float_slot | 11.761 | run_rc=1 stdout='' |
| demos/c/479_ownership_float/main.sa | ownership_float_consumer_value | 11.956 | run_rc=1 stdout='' |
| demos/c/480_callback_reg_float/consumer/callback_float_consumer.sa | CALLBACK_FLOAT_VT | 12.757 | run_rc=0 stdout='480\n' |
| demos/c/480_callback_reg_float/main.sa | callback_float_consumer_value | 11.779 | run_rc=0 stdout='480\n' |
| demos/c/481_opaque_float/consumer/opaque_float_consumer.sa | opaque_float_bridge_value | 16.362 | run_rc=-7 stdout='' |
| demos/c/481_opaque_float/main.sa | opaque_float_consumer_value | 16.996 | run_rc=-7 stdout='' |
| demos/c/482_const_f32_float/consumer/float32_consumer.sa | float32_const_value | 11.993 | run_rc=0 stdout='482\n' |
| demos/c/482_const_f32_float/main.sa | float32_consumer_value | 13.168 | run_rc=0 stdout='482\n' |
| demos/c/483_impl_arith_float/consumer/impl_arith_consumer.sa | impl_arith_value | 11.202 | run_rc=0 stdout='483\n' |
| demos/c/483_impl_arith_float/main.sa | impl_arith_consumer_value | 17.020 | run_rc=0 stdout='483\n' |
| demos/c/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | map_code_to_float | 11.581 | run_rc=0 stdout='484\n' |
| demos/c/484_error_fallback_float/main.sa | error_float_fallback_consumer_value | 11.845 | run_rc=0 stdout='484\n' |
| demos/c/485_vtable_param_float/consumer/param_vtable_consumer.sa | PARAM_VT | 13.346 | run_rc=0 stdout='485\n' |
| demos/c/485_vtable_param_float/main.sa | param_vtable_consumer_value | 11.827 | run_rc=0 stdout='485\n' |
| demos/c/486_diamond_shared_leaf/left/a.sa | leaf_value | 15.120 | run_rc=0 stdout='486\n' |
| demos/c/486_diamond_shared_leaf/main.sa | a_value,b_value | 15.509 | run_rc=0 stdout='486\n' |
| demos/c/486_diamond_shared_leaf/right/b.sa | leaf_value | 19.560 | run_rc=0 stdout='486\n' |
| demos/c/487_four_level_chain/l1/a.sa | b_value | 17.689 | run_rc=0 stdout='487\n' |
| demos/c/487_four_level_chain/l1/l2/b.sa | c_value | 14.128 | run_rc=0 stdout='487\n' |
| demos/c/487_four_level_chain/l1/l2/l3/c.sa | seed_value | 11.897 | run_rc=0 stdout='487\n' |
| demos/c/487_four_level_chain/main.sa | a_value | 13.994 | run_rc=0 stdout='487\n' |
| demos/c/488_sibling_cross_import/east/alpha.sa | beta_value | 14.166 | run_rc=0 stdout='488\n' |
| demos/c/488_sibling_cross_import/main.sa | alpha_value | 12.917 | run_rc=0 stdout='488\n' |
| demos/c/489_same_basename_isolation/main.sa | foo_common_value,bar_common_value | 13.841 | run_rc=0 stdout='489\n' |
| demos/c/490_barrel_three_leaves/main.sa | barrel_value | 12.255 | run_rc=0 stdout='490\n' |
| demos/c/490_barrel_three_leaves/parts/index.sa | part_a,part_b,part_c | 11.893 | run_rc=0 stdout='490\n' |
| demos/c/491_shared_layout_two_bridges/consumer/sum.sa | left_write,right_write | 15.263 | run_rc=-7 stdout='' |
| demos/c/491_shared_layout_two_bridges/main.sa | consumer_sum | 16.035 | run_rc=-7 stdout='' |
| demos/c/492_stateful_shared_module/main.sa | make_acc,acc_add | 12.408 | run_rc=1 stdout='' |
| demos/c/493_float_deep_chain/f1/f2/mid.sa | seed_value | 11.123 | run_rc=0 stdout='493\n' |
| demos/c/493_float_deep_chain/f1/top.sa | mid_value | 15.394 | run_rc=0 stdout='493\n' |
| demos/c/493_float_deep_chain/main.sa | top_value | 13.095 | run_rc=0 stdout='493\n' |
| demos/c/494_versioned_float_iface/main.sa | versioned_float_value | 13.007 | run_rc=0 stdout='494\n' |
| demos/c/494_versioned_float_iface/versions/index.sa | v1_float_value,v2_float_value | 13.810 | run_rc=0 stdout='494\n' |
| demos/c/495_fanout_three_leaves/main.sa | fan_a,fan_b,fan_c | 15.643 | run_rc=0 stdout='495\n' |
| demos/c/502_bare_crossdir_import_reject/east/alpha.sa | beta_value | 12.552 | run_rc=232 stdout='' |
| demos/c/502_bare_crossdir_import_reject/main.sa | alpha_value | 12.069 | run_rc=232 stdout='' |
| demos/c/512_chain3_int/b/mid.sa | chain_a | 14.098 | run_rc=0 stdout='512\n' |
| demos/c/512_chain3_int/c/top.sa | chain_b | 11.534 | run_rc=0 stdout='512\n' |
| demos/c/512_chain3_int/main.sa | chain_c | 14.885 | run_rc=0 stdout='512\n' |
| demos/c/513_diamond_fallible/left/a.sa | shared_base | 11.244 | run_rc=0 stdout='513\n' |
| demos/c/513_diamond_fallible/main.sa | left_value,right_value | 13.398 | run_rc=0 stdout='513\n' |
| demos/c/513_diamond_fallible/right/b.sa | shared_base | 16.122 | run_rc=0 stdout='513\n' |
| demos/c/514_barrel_fallible/main.sa | barrel_sum | 15.409 | run_rc=0 stdout='514\n' |
| demos/c/514_barrel_fallible/parts/index.sa | part_a,part_b,part_c | 15.086 | run_rc=0 stdout='514\n' |
| demos/c/515_branchy_fallible/main.sa | pick_value | 12.011 | run_rc=0 stdout='515\n' |
| demos/c/515_branchy_fallible/picker/pick.sa | small_value,big_value | 12.177 | run_rc=0 stdout='515\n' |
| demos/c/516_loop_fallible/main.sa | step_once | 12.588 | run_rc=0 stdout='516\n' |
| demos/c/517_code_map/consumer/consume.sa | map_code | 12.370 | run_rc=0 stdout='517\n' |
| demos/c/517_code_map/main.sa | mapped_value | 14.733 | run_rc=0 stdout='517\n' |
| demos/c/518_nested3_fallible/l1/l2/mid.sa | l3_value | 12.384 | run_rc=0 stdout='518\n' |
| demos/c/518_nested3_fallible/l1/top.sa | l2_value | 13.740 | run_rc=0 stdout='518\n' |
| demos/c/518_nested3_fallible/main.sa | l1_value | 14.763 | run_rc=0 stdout='518\n' |
| demos/c/519_vtable_fallible_split/consumer/consume.sa | FALL_VT | 11.905 | run_rc=0 stdout='519\n' |
| demos/c/519_vtable_fallible_split/main.sa | consume_value | 13.225 | run_rc=0 stdout='519\n' |
| demos/c/520_mem_fallible_split/consumer/reader.sa | make_slot | 14.308 | run_rc=1 stdout='' |
| demos/c/520_mem_fallible_split/main.sa | read_slot | 13.208 | run_rc=1 stdout='' |
| demos/c/521_callback_fallible_split/consumer/invoke.sa | CB_VT | 14.050 | run_rc=0 stdout='521\n' |
| demos/c/521_callback_fallible_split/main.sa | invoke_add | 11.869 | run_rc=0 stdout='521\n' |
| demos/js/261_build_rs_codegen_saasm/main.sa | codegen_value | 12.094 | run_rc=0 stdout='261\n' |
| demos/js/262_build_bindgen_c_header/main.sa | bindgen_value | 14.478 | run_rc=0 stdout='262\n' |
| demos/js/263_build_asset_bundling/main.sa | asset_bundle_value | 13.920 | run_rc=0 stdout='263\n' |
| demos/js/264_build_env_var_injection/main.sa | env_profile_value | 12.998 | run_rc=0 stdout='264\n' |
| demos/js/265_build_custom_linker_script/main.sa | link_plan_value | 11.528 | run_rc=0 stdout='265\n' |
| demos/js/266_build_pre_compile_hook/main.sa | precompile_value | 13.897 | run_rc=0 stdout='266\n' |
| demos/js/267_build_post_compile_hook/main.sa | postcompile_value | 12.419 | run_rc=0 stdout='267\n' |
| demos/js/268_build_cross_compile_wasm/main.sa | wasm_profile_value,wasm_profile_count | 10.824 | run_rc=0 stdout='268\n' |
| demos/js/269_build_cross_compile_windows/main.sa | windows_profile_value,windows_profile_count | 12.458 | run_rc=0 stdout='269\n' |
| demos/js/270_build_sysroot_custom/main.sa | sysroot_layout_value,sysroot_layout_count | 13.275 | run_rc=0 stdout='270\n' |
| demos/js/271_build_optimization_passes/main.sa | optimization_passes_value,optimization_passes_count | 11.295 | run_rc=0 stdout='271\n' |
| demos/js/272_build_sanitizer_flags/main.sa | sanitizer_flags_value,sanitizer_flags_count | 11.815 | run_rc=0 stdout='272\n' |
| demos/js/273_build_test_harness/main.sa | harness_index_value,harness_index_count | 12.823 | run_rc=0 stdout='273\n' |
| demos/js/274_build_benchmark_runner/main.sa | benchmark_runner_value,benchmark_runner_count | 12.158 | run_rc=0 stdout='274\n' |
| demos/js/275_build_doc_generator/main.sa | doc_index_value,doc_index_count | 13.472 | run_rc=0 stdout='275\n' |
| demos/js/276_build_incremental_caching/main.sa | cache_state_value,cache_state_count | 12.688 | run_rc=0 stdout='276\n' |
| demos/js/277_build_parallel_compilation/main.sa | parallel_schedule_value,parallel_schedule_count | 12.475 | run_rc=0 stdout='277\n' |
| demos/js/278_build_reproducible_builds/main.sa | repro_build_value,repro_build_count | 12.951 | run_rc=0 stdout='278\n' |
| demos/js/279_build_artifact_caching_remote/main.sa | remote_cache_value,remote_cache_count | 14.099 | run_rc=0 stdout='279\n' |
| demos/js/280_build_ci_cd_integration/main.sa | ci_pipeline_value,ci_pipeline_count | 13.343 | run_rc=0 stdout='280\n' |
| demos/js/281_ffi_link_system_libc/main.sa | libc_probe_gate | 11.932 | run_rc=1 stdout='error\n' |
| demos/js/282_ffi_link_static_c_lib/main.sa | static_probe_gate | 12.383 | run_rc=1 stdout='error\n' |
| demos/js/283_ffi_link_dynamic_c_lib/main.sa | dynamic_probe_gate | 12.865 | run_rc=1 stdout='error\n' |
| demos/js/284_ffi_pkg_config_integration/main.sa | pkg_config_probe_gate | 11.581 | run_rc=1 stdout='error\n' |
| demos/js/285_ffi_objective_c_framework/main.sa | objc_framework_gate | 11.533 | run_rc=1 stdout='error\n' |
| demos/js/286_ffi_rust_staticlib_integration/main.sa | rust_staticlib_gate | 12.371 | run_rc=1 stdout='error\n' |
| demos/js/287_ffi_zig_export_integration/main.sa | zig_entry | 12.387 | run_rc=0 stdout='287\n' |
| demos/js/288_ffi_cxx_name_mangling/main.sa | cxx_name_gate | 12.190 | run_rc=1 stdout='error\n' |
| demos/js/289_ffi_opaque_handle_passing/main.sa | handle_gate | 13.976 | run_rc=1 stdout='error\n' |
| demos/js/290_ffi_callback_thunk/main.sa | CALLBACK_VT,callback_thunk | 13.382 | run_rc=-11 stdout='' |
| demos/js/291_eco_wasm_host_imports/main.sa | wasm_guest_entry | 13.052 | run_rc=1 stdout='error\n' |
| demos/js/292_eco_wasm_memory_export/main.sa | wasm_memory_export | 12.333 | run_rc=1 stdout='error\n' |
| demos/js/293_eco_embedded_no_os/main.sa | embedded_start | 12.233 | run_rc=1 stdout='error\n' |
| demos/js/294_eco_os_kernel_module/main.sa | kernel_module_entry | 13.111 | run_rc=1 stdout='error\n' |
| demos/js/295_eco_bpf_ebpf_bytecode/main.sa | ebpf_guest_entry | 12.477 | run_rc=1 stdout='error\n' |
| demos/js/296_eco_gpu_ptx_shader/main.sa | gpu_shader_entry | 12.116 | run_rc=1 stdout='error\n' |
| demos/js/297_eco_game_engine_ecs/main.sa | engine_scene_step | 13.898 | run_rc=1 stdout='error\n' |
| demos/js/298_eco_cryptography_simd/main.sa | crypto_hash_entry | 12.438 | run_rc=1 stdout='error\n' |
| demos/js/299_eco_language_server_protocol/main.sa | lsp_server_entry | 12.115 | run_rc=1 stdout='error\n' |
| demos/js/300_eco_sa_lang_registry_publish/main.sa | registry_publish_entry | 15.997 | run_rc=1 stdout='error\n' |
| demos/js/476_const_float/consumer/float_consumer.sa | float_const_value | 12.143 | run_rc=0 stdout='476\n' |
| demos/js/476_const_float/main.sa | float_consumer_value | 12.002 | run_rc=0 stdout='476\n' |
| demos/js/477_error_map_float/consumer/error_float_consumer.sa | map_code_to_float | 13.084 | run_rc=0 stdout='477\n' |
| demos/js/477_error_map_float/main.sa | error_float_consumer_value | 13.141 | run_rc=0 stdout='477\n' |
| demos/js/478_vtable_export_float/consumer/float_vtable_consumer.sa | FLOAT_VT | 13.563 | run_rc=0 stdout='478\n' |
| demos/js/478_vtable_export_float/main.sa | float_vtable_consumer_value | 12.636 | run_rc=0 stdout='478\n' |
| demos/js/479_ownership_float/consumer/ownership_float_consumer.sa | make_float_slot | 15.680 | run_rc=1 stdout='' |
| demos/js/479_ownership_float/main.sa | ownership_float_consumer_value | 12.783 | run_rc=1 stdout='' |
| demos/js/480_callback_reg_float/consumer/callback_float_consumer.sa | CALLBACK_FLOAT_VT | 12.062 | run_rc=0 stdout='480\n' |
| demos/js/480_callback_reg_float/main.sa | callback_float_consumer_value | 16.067 | run_rc=0 stdout='480\n' |
| demos/js/481_opaque_float/consumer/opaque_float_consumer.sa | opaque_float_bridge_value | 14.462 | run_rc=-7 stdout='' |
| demos/js/481_opaque_float/main.sa | opaque_float_consumer_value | 13.830 | run_rc=-7 stdout='' |
| demos/js/482_const_f32_float/consumer/float32_consumer.sa | float32_const_value | 13.925 | run_rc=0 stdout='482\n' |
| demos/js/482_const_f32_float/main.sa | float32_consumer_value | 13.136 | run_rc=0 stdout='482\n' |
| demos/js/483_impl_arith_float/consumer/impl_arith_consumer.sa | impl_arith_value | 11.886 | run_rc=0 stdout='483\n' |
| demos/js/483_impl_arith_float/main.sa | impl_arith_consumer_value | 17.878 | run_rc=0 stdout='483\n' |
| demos/js/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | map_code_to_float | 13.268 | run_rc=0 stdout='484\n' |
| demos/js/484_error_fallback_float/main.sa | error_float_fallback_consumer_value | 12.584 | run_rc=0 stdout='484\n' |
| demos/js/485_vtable_param_float/consumer/param_vtable_consumer.sa | PARAM_VT | 15.363 | run_rc=0 stdout='485\n' |
| demos/js/485_vtable_param_float/main.sa | param_vtable_consumer_value | 12.758 | run_rc=0 stdout='485\n' |
| demos/js/486_diamond_shared_leaf/left/a.sa | leaf_value | 19.388 | run_rc=0 stdout='486\n' |
| demos/js/486_diamond_shared_leaf/main.sa | a_value,b_value | 13.905 | run_rc=0 stdout='486\n' |
| demos/js/486_diamond_shared_leaf/right/b.sa | leaf_value | 12.346 | run_rc=0 stdout='486\n' |
| demos/js/487_four_level_chain/l1/a.sa | b_value | 11.472 | run_rc=0 stdout='487\n' |
| demos/js/487_four_level_chain/l1/l2/b.sa | c_value | 11.572 | run_rc=0 stdout='487\n' |
| demos/js/487_four_level_chain/l1/l2/l3/c.sa | seed_value | 11.560 | run_rc=0 stdout='487\n' |
| demos/js/487_four_level_chain/main.sa | a_value | 10.820 | run_rc=0 stdout='487\n' |
| demos/js/488_sibling_cross_import/east/alpha.sa | beta_value | 11.665 | run_rc=0 stdout='488\n' |
| demos/js/488_sibling_cross_import/main.sa | alpha_value | 11.742 | run_rc=0 stdout='488\n' |
| demos/js/489_same_basename_isolation/main.sa | foo_common_value,bar_common_value | 14.110 | run_rc=0 stdout='489\n' |
| demos/js/490_barrel_three_leaves/main.sa | barrel_value | 11.347 | run_rc=0 stdout='490\n' |
| demos/js/490_barrel_three_leaves/parts/index.sa | part_a,part_b,part_c | 10.756 | run_rc=0 stdout='490\n' |
| demos/js/491_shared_layout_two_bridges/consumer/sum.sa | left_write,right_write | 12.220 | run_rc=-7 stdout='' |
| demos/js/491_shared_layout_two_bridges/main.sa | consumer_sum | 14.396 | run_rc=-7 stdout='' |
| demos/js/492_stateful_shared_module/main.sa | make_acc,acc_add | 13.194 | run_rc=1 stdout='' |
| demos/js/493_float_deep_chain/f1/f2/mid.sa | seed_value | 15.406 | run_rc=0 stdout='493\n' |
| demos/js/493_float_deep_chain/f1/top.sa | mid_value | 12.419 | run_rc=0 stdout='493\n' |
| demos/js/493_float_deep_chain/main.sa | top_value | 11.890 | run_rc=0 stdout='493\n' |
| demos/js/494_versioned_float_iface/main.sa | versioned_float_value | 12.078 | run_rc=0 stdout='494\n' |
| demos/js/494_versioned_float_iface/versions/index.sa | v1_float_value,v2_float_value | 12.223 | run_rc=0 stdout='494\n' |
| demos/js/495_fanout_three_leaves/main.sa | fan_a,fan_b,fan_c | 16.574 | run_rc=0 stdout='495\n' |
| demos/js/512_chain3_int/b/mid.sa | chain_a | 13.397 | run_rc=0 stdout='512\n' |
| demos/js/512_chain3_int/c/top.sa | chain_b | 11.965 | run_rc=0 stdout='512\n' |
| demos/js/512_chain3_int/main.sa | chain_c | 12.705 | run_rc=0 stdout='512\n' |
| demos/js/513_diamond_fallible/left/a.sa | shared_base | 12.133 | run_rc=0 stdout='513\n' |
| demos/js/513_diamond_fallible/main.sa | left_value,right_value | 13.514 | run_rc=0 stdout='513\n' |
| demos/js/513_diamond_fallible/right/b.sa | shared_base | 12.428 | run_rc=0 stdout='513\n' |
| demos/js/514_barrel_fallible/main.sa | barrel_sum | 11.561 | run_rc=0 stdout='514\n' |
| demos/js/514_barrel_fallible/parts/index.sa | part_a,part_b,part_c | 11.883 | run_rc=0 stdout='514\n' |
| demos/js/515_branchy_fallible/main.sa | pick_value | 13.299 | run_rc=0 stdout='515\n' |
| demos/js/515_branchy_fallible/picker/pick.sa | small_value,big_value | 12.786 | run_rc=0 stdout='515\n' |
| demos/js/516_loop_fallible/main.sa | step_once | 13.644 | run_rc=0 stdout='516\n' |
| demos/js/517_code_map/consumer/consume.sa | map_code | 12.389 | run_rc=0 stdout='517\n' |
| demos/js/517_code_map/main.sa | mapped_value | 15.834 | run_rc=0 stdout='517\n' |
| demos/js/518_nested3_fallible/l1/l2/mid.sa | l3_value | 11.678 | run_rc=0 stdout='518\n' |
| demos/js/518_nested3_fallible/l1/top.sa | l2_value | 13.196 | run_rc=0 stdout='518\n' |
| demos/js/518_nested3_fallible/main.sa | l1_value | 11.357 | run_rc=0 stdout='518\n' |
| demos/js/519_vtable_fallible_split/consumer/consume.sa | FALL_VT | 11.902 | run_rc=0 stdout='519\n' |
| demos/js/519_vtable_fallible_split/main.sa | consume_value | 13.435 | run_rc=0 stdout='519\n' |
| demos/js/520_mem_fallible_split/consumer/reader.sa | make_slot | 11.963 | run_rc=1 stdout='' |
| demos/js/520_mem_fallible_split/main.sa | read_slot | 12.523 | run_rc=1 stdout='' |
| demos/js/521_callback_fallible_split/consumer/invoke.sa | CB_VT | 11.518 | run_rc=0 stdout='521\n' |
| demos/js/521_callback_fallible_split/main.sa | invoke_add | 12.861 | run_rc=0 stdout='521\n' |
| demos/rosetta/201_pkg_manifest_basic/main.sa | entry_value | 17.829 | run_rc=0 stdout='201\n' |
| demos/rosetta/201_pkg_manifest_basic/pkg/manifest.sa | meta_value | 11.877 | run_rc=0 stdout='201\n' |
| demos/rosetta/201_pkg_manifest_basic/src/entry.sa | manifest_value | 11.848 | run_rc=0 stdout='201\n' |
| demos/rosetta/202_pkg_dependencies_local/main.sa | lib_value | 12.837 | run_rc=0 stdout='202\n' |
| demos/rosetta/202_pkg_dependencies_local/src/lib.sa | local_dep_value | 14.644 | run_rc=0 stdout='202\n' |
| demos/rosetta/203_pkg_dependencies_git/main.sa | lib_value | 13.619 | run_rc=0 stdout='203\n' |
| demos/rosetta/203_pkg_dependencies_git/src/lib.sa | git_dep_value | 12.934 | run_rc=0 stdout='203\n' |
| demos/rosetta/204_pkg_dependencies_registry/main.sa | lib_value | 13.982 | run_rc=0 stdout='204\n' |
| demos/rosetta/204_pkg_dependencies_registry/src/lib.sa | codec_value | 11.662 | run_rc=0 stdout='204\n' |
| demos/rosetta/205_pkg_cyclic_dependency_reject/main.sa | pkg_a_value | 13.217 | run_rc=205 stdout='' |
| demos/rosetta/206_pkg_version_resolution/main.sa | resolved_value | 11.502 | run_rc=0 stdout='206\n' |
| demos/rosetta/206_pkg_version_resolution/resolver/index.sa | v123_package_offset,v140_package_offset | 12.567 | run_rc=0 stdout='206\n' |
| demos/rosetta/206_pkg_version_resolution/versions/v1_2_3/index.sa | v123_leaf_offset | 12.318 | run_rc=0 stdout='206\n' |
| demos/rosetta/206_pkg_version_resolution/versions/v1_4_0/index.sa | v140_leaf_offset | 12.416 | run_rc=0 stdout='206\n' |
| demos/rosetta/207_pkg_multiple_versions_conflict/packages/v1_0_0/index.sa | dep_value | 14.426 | run_rc=0 stdout='' |
| demos/rosetta/207_pkg_multiple_versions_conflict/packages/v2_0_0/index.sa | dep_value | 13.983 | run_rc=0 stdout='' |
| demos/rosetta/208_pkg_dev_dependencies/dev/tests/index.sa | dev_helper_value | 12.645 | run_rc=0 stdout='208\n' |
| demos/rosetta/208_pkg_dev_dependencies/src/index.sa | src_helper_value | 13.904 | run_rc=0 stdout='208\n' |
| demos/rosetta/209_pkg_build_dependencies/src/index.sa | src_helper_value,generated_artifact_offset | 12.130 | run_rc=0 stdout='209\n' |
| demos/rosetta/210_pkg_workspace_root/main.sa | workspace_total | 15.601 | run_rc=0 stdout='210\n' |
| demos/rosetta/210_pkg_workspace_root/workspace/index.sa | alpha_package_value,beta_package_value | 16.760 | run_rc=0 stdout='210\n' |
| demos/rosetta/210_pkg_workspace_root/workspace/members/alpha/index.sa | alpha_helper_value | 11.496 | run_rc=0 stdout='210\n' |
| demos/rosetta/210_pkg_workspace_root/workspace/members/beta/index.sa | beta_helper_value | 13.041 | run_rc=0 stdout='210\n' |
| demos/rosetta/211_pkg_workspace_inheritance/main.sa | workspace_total | 13.021 | run_rc=0 stdout='211\n' |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/index.sa | workspace_base_value,shared_config_value,app_package_value,t | 11.898 | run_rc=0 stdout='211\n' |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/members/app/index.sa | app_helper_value | 11.184 | run_rc=0 stdout='211\n' |
| demos/rosetta/211_pkg_workspace_inheritance/workspace/members/tool/index.sa | tool_helper_value | 12.510 | run_rc=0 stdout='211\n' |
| demos/rosetta/212_pkg_feature_flags/src/flags/index.sa | flags_helper_value | 13.115 | run_rc=0 stdout='212\n' |
| demos/rosetta/212_pkg_feature_flags/src/index.sa | flags_package_value | 12.700 | run_rc=0 stdout='212\n' |
| demos/rosetta/213_pkg_default_features/src/defaults/index.sa | defaults_helper_value | 14.526 | run_rc=0 stdout='213\n' |
| demos/rosetta/213_pkg_default_features/src/index.sa | defaults_package_value | 14.118 | run_rc=0 stdout='213\n' |
| demos/rosetta/214_pkg_target_specific_deps/src/index.sa | targets_package_value | 11.634 | run_rc=0 stdout='214\n' |
| demos/rosetta/214_pkg_target_specific_deps/src/targets/helpers/index.sa | native_target_value,portable_target_value | 12.507 | run_rc=0 stdout='214\n' |
| demos/rosetta/214_pkg_target_specific_deps/src/targets/index.sa | targets_helper_value | 12.695 | run_rc=0 stdout='214\n' |
| demos/rosetta/215_pkg_patch_override/src/index.sa | patches_package_value | 15.476 | run_rc=0 stdout='215\n' |
| demos/rosetta/215_pkg_patch_override/src/patches/helpers/index.sa | override_patch_value | 12.494 | run_rc=0 stdout='215\n' |
| demos/rosetta/215_pkg_patch_override/src/patches/helpers/override.sa | upstream_patch_value | 14.438 | run_rc=0 stdout='215\n' |
| demos/rosetta/215_pkg_patch_override/src/patches/index.sa | patches_helper_value | 11.772 | run_rc=0 stdout='215\n' |
| demos/rosetta/216_pkg_profile_release/src/index.sa | release_package_value | 14.430 | run_rc=0 stdout='216\n' |
| demos/rosetta/216_pkg_profile_release/src/profiles/release/index.sa | release_helper_value | 15.002 | run_rc=0 stdout='216\n' |
| demos/rosetta/217_pkg_profile_debug/src/index.sa | debug_package_value | 11.738 | run_rc=0 stdout='217\n' |
| demos/rosetta/217_pkg_profile_debug/src/profiles/debug/index.sa | debug_helper_value | 13.502 | run_rc=0 stdout='217\n' |
| demos/rosetta/218_pkg_metadata_custom/src/index.sa | metadata_package_value | 11.566 | run_rc=0 stdout='218\n' |
| demos/rosetta/218_pkg_metadata_custom/src/metadata/index.sa | metadata_helper_value | 11.687 | run_rc=0 stdout='218\n' |
| demos/rosetta/219_pkg_bin_multiple/bin/alpha/index.sa | alpha_impl_value | 12.331 | run_rc=0 stdout='219\n' |
| demos/rosetta/219_pkg_bin_multiple/bin/beta/index.sa | beta_impl_value | 12.012 | run_rc=0 stdout='219\n' |
| demos/rosetta/219_pkg_bin_multiple/bin/index.sa | alpha_total_value,beta_total_value | 12.121 | run_rc=0 stdout='219\n' |
| demos/rosetta/219_pkg_bin_multiple/main.sa | bins_total | 12.008 | run_rc=0 stdout='219\n' |
| demos/rosetta/220_pkg_lib_dynamic/host/index.sa | sa_library_dynamic_value,host_wrapper_bonus | 14.676 | run_rc=0 stdout='220\n' |
| demos/rosetta/220_pkg_lib_dynamic/lib/index.sa | library_impl_value | 12.160 | run_rc=0 stdout='220\n' |
| demos/rosetta/220_pkg_lib_dynamic/main.sa | host_total_value | 14.187 | run_rc=0 stdout='220\n' |
| demos/rosetta/221_mod_relative_import/chain/step.sa | seed_value | 12.566 | run_rc=0 stdout='221\n' |
| demos/rosetta/221_mod_relative_import/helper.sa | step_value | 14.867 | run_rc=0 stdout='221\n' |
| demos/rosetta/221_mod_relative_import/main.sa | helper_value | 13.108 | run_rc=0 stdout='221\n' |
| demos/rosetta/222_mod_absolute_import/main.sa | shared_root_value | 15.202 | run_rc=0 stdout='222\n' |
| demos/rosetta/222_mod_absolute_import/shared/root/codec/index.sa | shared_root_leaf | 14.577 | run_rc=0 stdout='222\n' |
| demos/rosetta/222_mod_absolute_import/shared/root/index.sa | shared_root_codec | 13.452 | run_rc=0 stdout='222\n' |
| demos/rosetta/223_mod_visibility_private/internal/bridge.sa | private_seed | 12.528 | run_rc=0 stdout='223\n' |
| demos/rosetta/223_mod_visibility_private/main.sa | public_value | 20.652 | run_rc=0 stdout='223\n' |
| demos/rosetta/223_mod_visibility_private/public/index.sa | internal_value | 13.859 | run_rc=0 stdout='223\n' |
| demos/rosetta/224_mod_reexport_pub_use/bridge/deep/value.sa | deep_seed | 13.567 | run_rc=0 stdout='224\n' |
| demos/rosetta/224_mod_reexport_pub_use/bridge/index.sa | deep_value | 14.557 | run_rc=0 stdout='224\n' |
| demos/rosetta/224_mod_reexport_pub_use/main.sa | bridge_value | 12.182 | run_rc=0 stdout='224\n' |
| demos/rosetta/225_mod_namespace_prefix/main.sa | ns_prefix_value | 12.923 | run_rc=0 stdout='225\n' |
| demos/rosetta/225_mod_namespace_prefix/ns/prefix/index.sa | ns_prefix_alpha,ns_prefix_beta | 13.761 | run_rc=0 stdout='225\n' |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/a.sa | cycle_a_seed | 12.446 | run_rc=226 stdout='' |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/b.sa | cycle_b_seed | 12.544 | run_rc=226 stdout='' |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/core/index.sa | cycle_a_value | 14.290 | run_rc=226 stdout='' |
| demos/rosetta/226_mod_cyclic_import_detect/cycle/index.sa | cycle_core_value | 13.551 | run_rc=226 stdout='' |
| demos/rosetta/226_mod_cyclic_import_detect/main.sa | cycle_value | 13.035 | run_rc=226 stdout='' |
| demos/rosetta/227_mod_shadowing_prevention/main.sa | shadow_registry_value | 13.479 | run_rc=1 stdout='error\n' |
| demos/rosetta/227_mod_shadowing_prevention/shadow/left/index.sa | left_seed_value | 12.668 | run_rc=1 stdout='error\n' |
| demos/rosetta/227_mod_shadowing_prevention/shadow/registry/index.sa | left_value,right_value | 11.905 | run_rc=1 stdout='error\n' |
| demos/rosetta/227_mod_shadowing_prevention/shadow/right/index.sa | right_seed_value | 17.124 | run_rc=1 stdout='error\n' |
| demos/rosetta/228_mod_iface_separation/main.sa | contract_score | 18.154 | run_rc=1 stdout='error\n' |
| demos/rosetta/229_mod_layout_injection/main.sa | record_mix | 12.404 | run_rc=1 stdout='error\n' |
| demos/rosetta/230_mod_std_prelude/main.sa | prelude_value | 11.301 | run_rc=0 stdout='230\n' |
| demos/rosetta/230_mod_std_prelude/prelude/index.sa | prelude_seed | 15.666 | run_rc=0 stdout='230\n' |
| demos/rosetta/231_mod_directory_module/main.sa | directory_value | 16.173 | run_rc=0 stdout='231\n' |
| demos/rosetta/231_mod_directory_module/module/index.sa | module_tree_value | 12.585 | run_rc=0 stdout='231\n' |
| demos/rosetta/231_mod_directory_module/module/tree/index.sa | module_leaf_value | 14.011 | run_rc=0 stdout='231\n' |
| demos/rosetta/232_mod_conditional_import/main.sa | selected_value | 13.017 | run_rc=0 stdout='232\n' |
| demos/rosetta/232_mod_conditional_import/profiles/index.sa | native_value | 13.655 | run_rc=0 stdout='232\n' |
| demos/rosetta/232_mod_conditional_import/profiles/native/index.sa | native_seed | 14.015 | run_rc=0 stdout='232\n' |
| demos/rosetta/232_mod_conditional_import/profiles/portable/index.sa | portable_seed | 11.557 | run_rc=0 stdout='232\n' |
| demos/rosetta/233_mod_alias_import/alias/deep/index.sa | alias_seed | 15.153 | run_rc=0 stdout='233\n' |
| demos/rosetta/233_mod_alias_import/alias/index.sa | alias_deep_value | 11.949 | run_rc=0 stdout='233\n' |
| demos/rosetta/233_mod_alias_import/main.sa | alias_value | 14.924 | run_rc=0 stdout='233\n' |
| demos/rosetta/234_mod_unused_import_lint/lint/index.sa | lint_used_value | 12.144 | run_rc=0 stdout='234\n' |
| demos/rosetta/234_mod_unused_import_lint/lint/unused/index.sa | lint_unused_seed | 13.181 | run_rc=0 stdout='234\n' |
| demos/rosetta/234_mod_unused_import_lint/lint/used/index.sa | lint_used_seed | 13.263 | run_rc=0 stdout='234\n' |
| demos/rosetta/234_mod_unused_import_lint/main.sa | lint_value | 14.791 | run_rc=0 stdout='234\n' |
| demos/rosetta/235_mod_transitive_dependency/dep/index.sa | dep_mid_value | 13.062 | run_rc=0 stdout='235\n' |
| demos/rosetta/235_mod_transitive_dependency/dep/mid.sa | dep_leaf_value | 12.714 | run_rc=0 stdout='235\n' |
| demos/rosetta/235_mod_transitive_dependency/main.sa | transitive_value | 12.381 | run_rc=0 stdout='235\n' |
| demos/rosetta/235_mod_transitive_dependency/mid.sa | leaf_value | 13.378 | run_rc=0 stdout='235\n' |
| demos/rosetta/236_mod_extern_block_grouping/ffi/group/bridge.sa | ffi_seed | 13.283 | run_rc=1 stdout='error\n' |
| demos/rosetta/236_mod_extern_block_grouping/ffi/group/index.sa | ffi_probe,ffi_reset | 16.229 | run_rc=1 stdout='error\n' |
| demos/rosetta/236_mod_extern_block_grouping/main.sa | ffi_group_value | 12.655 | run_rc=1 stdout='error\n' |
| demos/rosetta/237_mod_inline_submodule/main.sa | submodule_value | 12.270 | run_rc=0 stdout='237\n' |
| demos/rosetta/237_mod_inline_submodule/submodule/index.sa | inline_value | 11.590 | run_rc=0 stdout='237\n' |
| demos/rosetta/237_mod_inline_submodule/submodule/inline/index.sa | inline_seed | 12.593 | run_rc=0 stdout='237\n' |
| demos/rosetta/238_mod_path_resolution_order/main.sa | path_value | 11.337 | run_rc=0 stdout='238\n' |
| demos/rosetta/238_mod_path_resolution_order/paths/first/index.sa | first_seed | 13.348 | run_rc=0 stdout='238\n' |
| demos/rosetta/238_mod_path_resolution_order/paths/index.sa | first_path_value,second_path_value | 12.317 | run_rc=0 stdout='238\n' |
| demos/rosetta/238_mod_path_resolution_order/paths/second/index.sa | second_seed | 11.738 | run_rc=0 stdout='238\n' |
| demos/rosetta/239_mod_version_suffix_isolation/main.sa | versioned_value | 13.244 | run_rc=0 stdout='239\n' |
| demos/rosetta/239_mod_version_suffix_isolation/versions/index.sa | v1_value,v2_value | 20.352 | run_rc=0 stdout='239\n' |
| demos/rosetta/239_mod_version_suffix_isolation/versions/v1/index.sa | v1_seed | 14.130 | run_rc=0 stdout='239\n' |
| demos/rosetta/239_mod_version_suffix_isolation/versions/v2/index.sa | v2_seed | 11.698 | run_rc=0 stdout='239\n' |
| demos/rosetta/240_mod_entry_point_override/entry/default/index.sa | default_seed | 14.572 | run_rc=0 stdout='240\n' |
| demos/rosetta/240_mod_entry_point_override/entry/index.sa | override_entry_value | 15.944 | run_rc=0 stdout='240\n' |
| demos/rosetta/240_mod_entry_point_override/entry/override/index.sa | override_seed | 12.000 | run_rc=0 stdout='240\n' |
| demos/rosetta/240_mod_entry_point_override/main.sa | entry_value | 13.013 | run_rc=0 stdout='240\n' |
| demos/rosetta/241_contract_layout_stability/consumer/point_consumer.sa | point_bridge_value | 11.698 | run_rc=1 stdout='error\n' |
| demos/rosetta/241_contract_layout_stability/main.sa | point_consumer_value | 12.821 | run_rc=1 stdout='error\n' |
| demos/rosetta/242_contract_opaque_struct/consumer/opaque_consumer.sa | opaque_bridge_value | 12.088 | run_rc=-11 stdout='' |
| demos/rosetta/242_contract_opaque_struct/main.sa | opaque_consumer_value | 11.726 | run_rc=-11 stdout='' |
| demos/rosetta/243_contract_sig_mismatch_link/consumer/broken_consumer.sa | link_target | 11.331 | run_rc=0 stdout='243\n' |
| demos/rosetta/243_contract_sig_mismatch_link/main.sa | broken_consumer_value | 15.677 | run_rc=0 stdout='243\n' |
| demos/rosetta/244_contract_vtable_export/consumer/vtable_consumer.sa | BUTTON_VT | 17.527 | run_rc=-11 stdout='' |
| demos/rosetta/244_contract_vtable_export/main.sa | vtable_consumer_value | 12.751 | run_rc=-4 stdout='' |
| demos/rosetta/245_contract_generic_monomorph_share/consumer/generic_consumer.sa | shared_value | 11.981 | run_rc=0 stdout='245\n' |
| demos/rosetta/245_contract_generic_monomorph_share/main.sa | generic_consumer_value | 15.183 | run_rc=0 stdout='245\n' |
| demos/rosetta/246_contract_semver_minor_update/consumer/minor_consumer.sa | minor_value,minor_extension | 12.121 | run_rc=0 stdout='246\n' |
| demos/rosetta/246_contract_semver_minor_update/main.sa | minor_consumer_value | 13.034 | run_rc=0 stdout='246\n' |
| demos/rosetta/247_contract_semver_major_break/consumer/major_consumer.sa | major_value | 13.644 | run_rc=0 stdout='247\n' |
| demos/rosetta/247_contract_semver_major_break/main.sa | major_consumer_value | 12.012 | run_rc=0 stdout='247\n' |
| demos/rosetta/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa | boundary | 14.636 | run_rc=1 stdout='error\n' |
| demos/rosetta/248_contract_ffi_boundary_trust/main.sa | boundary_consumer_value | 12.128 | run_rc=1 stdout='error\n' |
| demos/rosetta/249_contract_macro_export/consumer/macro_consumer.sa | macro_value | 14.104 | run_rc=0 stdout='249\n' |
| demos/rosetta/249_contract_macro_export/main.sa | macro_consumer_value | 12.145 | run_rc=0 stdout='249\n' |
| demos/rosetta/250_contract_const_export/consumer/const_consumer.sa | const_value | 12.469 | run_rc=0 stdout='250\n' |
| demos/rosetta/250_contract_const_export/main.sa | const_consumer_value | 14.821 | run_rc=0 stdout='250\n' |
| demos/rosetta/251_contract_resource_ownership/consumer/ownership_consumer.sa | take_ownership | 17.934 | run_rc=1 stdout='error\n' |
| demos/rosetta/251_contract_resource_ownership/main.sa | ownership_consumer_value | 17.306 | run_rc=1 stdout='error\n' |
| demos/rosetta/252_contract_error_code_mapping/consumer/error_consumer.sa | map_error | 11.195 | run_rc=0 stdout='252\n' |
| demos/rosetta/252_contract_error_code_mapping/main.sa | error_consumer_value | 12.053 | run_rc=0 stdout='252\n' |
| demos/rosetta/253_contract_callback_registration/consumer/callback_consumer.sa | CALLBACK_VT,register | 11.585 | run_rc=-11 stdout='' |
| demos/rosetta/253_contract_callback_registration/main.sa | callback_consumer_value | 20.108 | run_rc=-4 stdout='' |
| demos/rosetta/254_contract_plugin_system/consumer/plugin_consumer.sa | plugin_dispatch | 12.263 | run_rc=0 stdout='254\n' |
| demos/rosetta/254_contract_plugin_system/main.sa | plugin_consumer_value | 13.061 | run_rc=0 stdout='254\n' |
| demos/rosetta/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa | allocator_swap | 12.036 | run_rc=1 stdout='error\n' |
| demos/rosetta/255_contract_memory_allocator_swap/main.sa | allocator_consumer_value | 12.345 | run_rc=1 stdout='error\n' |
| demos/rosetta/256_contract_panic_handler_propagate/consumer/panic_consumer.sa | panic_hook | 12.676 | run_rc=0 stdout='256\n' |
| demos/rosetta/256_contract_panic_handler_propagate/main.sa | panic_consumer_value | 12.465 | run_rc=0 stdout='256\n' |
| demos/rosetta/257_contract_log_facade/consumer/log_consumer.sa | log_emit | 12.018 | run_rc=0 stdout='257\n' |
| demos/rosetta/257_contract_log_facade/main.sa | log_consumer_value | 12.727 | run_rc=0 stdout='257\n' |
| demos/rosetta/258_contract_thread_local_isolation/consumer/tls_consumer.sa | tls_write | 11.600 | run_rc=1 stdout='error\n' |
| demos/rosetta/258_contract_thread_local_isolation/main.sa | tls_consumer_value | 11.244 | run_rc=1 stdout='error\n' |
| demos/rosetta/259_contract_static_init_order/consumer/init_consumer.sa | init_first,init_second | 14.109 | run_rc=0 stdout='259\n' |
| demos/rosetta/259_contract_static_init_order/main.sa | init_consumer_value | 11.626 | run_rc=0 stdout='259\n' |
| demos/rosetta/260_contract_deprecated_warning/consumer/deprecated_consumer.sa | legacy_value | 11.810 | run_rc=0 stdout='260\n' |
| demos/rosetta/260_contract_deprecated_warning/main.sa | deprecated_consumer_value | 16.828 | run_rc=0 stdout='260\n' |
| demos/rosetta/261_build_rs_codegen_saasm/main.sa | codegen_value | 11.243 | run_rc=0 stdout='261\n' |
| demos/rosetta/262_build_bindgen_c_header/main.sa | bindgen_value | 15.013 | run_rc=0 stdout='262\n' |
| demos/rosetta/263_build_asset_bundling/main.sa | asset_bundle_value | 15.551 | run_rc=0 stdout='263\n' |
| demos/rosetta/264_build_env_var_injection/main.sa | env_profile_value | 14.438 | run_rc=0 stdout='264\n' |
| demos/rosetta/265_build_custom_linker_script/main.sa | link_plan_value | 13.101 | run_rc=0 stdout='265\n' |
| demos/rosetta/266_build_pre_compile_hook/main.sa | precompile_value | 12.450 | run_rc=0 stdout='266\n' |
| demos/rosetta/267_build_post_compile_hook/main.sa | postcompile_value | 12.564 | run_rc=0 stdout='267\n' |
| demos/rosetta/268_build_cross_compile_wasm/main.sa | wasm_profile_value,wasm_profile_count | 12.406 | run_rc=0 stdout='268\n' |
| demos/rosetta/269_build_cross_compile_windows/main.sa | windows_profile_value,windows_profile_count | 12.549 | run_rc=0 stdout='269\n' |
| demos/rosetta/270_build_sysroot_custom/main.sa | sysroot_layout_value,sysroot_layout_count | 22.054 | run_rc=0 stdout='270\n' |
| demos/rosetta/271_build_optimization_passes/main.sa | optimization_passes_value,optimization_passes_count | 12.418 | run_rc=0 stdout='271\n' |
| demos/rosetta/272_build_sanitizer_flags/main.sa | sanitizer_flags_value,sanitizer_flags_count | 14.410 | run_rc=0 stdout='272\n' |
| demos/rosetta/273_build_test_harness/main.sa | harness_index_value,harness_index_count | 14.779 | run_rc=0 stdout='273\n' |
| demos/rosetta/274_build_benchmark_runner/main.sa | benchmark_runner_value,benchmark_runner_count | 12.779 | run_rc=0 stdout='274\n' |
| demos/rosetta/275_build_doc_generator/main.sa | doc_index_value,doc_index_count | 11.886 | run_rc=0 stdout='275\n' |
| demos/rosetta/276_build_incremental_caching/main.sa | cache_state_value,cache_state_count | 13.908 | run_rc=0 stdout='276\n' |
| demos/rosetta/277_build_parallel_compilation/main.sa | parallel_schedule_value,parallel_schedule_count | 12.474 | run_rc=0 stdout='277\n' |
| demos/rosetta/278_build_reproducible_builds/main.sa | repro_build_value,repro_build_count | 12.084 | run_rc=0 stdout='278\n' |
| demos/rosetta/279_build_artifact_caching_remote/main.sa | remote_cache_value,remote_cache_count | 13.256 | run_rc=0 stdout='279\n' |
| demos/rosetta/280_build_ci_cd_integration/main.sa | ci_pipeline_value,ci_pipeline_count | 13.308 | run_rc=0 stdout='280\n' |
| demos/rosetta/281_ffi_link_system_libc/main.sa | libc_probe_gate | 15.248 | run_rc=1 stdout='error\n' |
| demos/rosetta/282_ffi_link_static_c_lib/main.sa | static_probe_gate | 15.897 | run_rc=1 stdout='error\n' |
| demos/rosetta/283_ffi_link_dynamic_c_lib/main.sa | dynamic_probe_gate | 11.185 | run_rc=1 stdout='error\n' |
| demos/rosetta/284_ffi_pkg_config_integration/main.sa | pkg_config_probe_gate | 11.805 | run_rc=1 stdout='error\n' |
| demos/rosetta/285_ffi_objective_c_framework/main.sa | objc_framework_gate | 12.489 | run_rc=1 stdout='error\n' |
| demos/rosetta/286_ffi_rust_staticlib_integration/main.sa | rust_staticlib_gate | 15.148 | run_rc=1 stdout='error\n' |
| demos/rosetta/287_ffi_zig_export_integration/main.sa | zig_entry | 11.898 | run_rc=0 stdout='287\n' |
| demos/rosetta/288_ffi_cxx_name_mangling/main.sa | cxx_name_gate | 12.702 | run_rc=1 stdout='error\n' |
| demos/rosetta/289_ffi_opaque_handle_passing/main.sa | handle_gate | 21.774 | run_rc=1 stdout='error\n' |
| demos/rosetta/290_ffi_callback_thunk/main.sa | CALLBACK_VT,callback_thunk | 12.027 | run_rc=-11 stdout='' |
| demos/rosetta/291_eco_wasm_host_imports/main.sa | wasm_guest_entry | 11.636 | run_rc=1 stdout='error\n' |
| demos/rosetta/292_eco_wasm_memory_export/main.sa | wasm_memory_export | 12.022 | run_rc=1 stdout='error\n' |
| demos/rosetta/293_eco_embedded_no_os/main.sa | embedded_start | 12.185 | run_rc=1 stdout='error\n' |
| demos/rosetta/294_eco_os_kernel_module/main.sa | kernel_module_entry | 18.192 | run_rc=1 stdout='error\n' |
| demos/rosetta/295_eco_bpf_ebpf_bytecode/main.sa | ebpf_guest_entry | 11.710 | run_rc=1 stdout='error\n' |
| demos/rosetta/296_eco_gpu_ptx_shader/main.sa | gpu_shader_entry | 12.997 | run_rc=1 stdout='error\n' |
| demos/rosetta/297_eco_game_engine_ecs/main.sa | engine_scene_step | 12.823 | run_rc=1 stdout='error\n' |
| demos/rosetta/298_eco_cryptography_simd/main.sa | crypto_hash_entry | 11.297 | run_rc=1 stdout='error\n' |
| demos/rosetta/299_eco_language_server_protocol/main.sa | lsp_server_entry | 11.961 | run_rc=1 stdout='error\n' |
| demos/rosetta/300_eco_sa_lang_registry_publish/main.sa | registry_publish_entry | 12.028 | run_rc=1 stdout='error\n' |
| demos/rosetta/476_const_float/consumer/float_consumer.sa | float_const_value | 11.765 | run_rc=0 stdout='476\n' |
| demos/rosetta/476_const_float/main.sa | float_consumer_value | 11.121 | run_rc=0 stdout='476\n' |
| demos/rosetta/477_error_map_float/consumer/error_float_consumer.sa | map_code_to_float | 15.852 | run_rc=0 stdout='477\n' |
| demos/rosetta/477_error_map_float/main.sa | error_float_consumer_value | 11.835 | run_rc=0 stdout='477\n' |
| demos/rosetta/478_vtable_export_float/consumer/float_vtable_consumer.sa | FLOAT_VT | 12.377 | run_rc=0 stdout='478\n' |
| demos/rosetta/478_vtable_export_float/main.sa | float_vtable_consumer_value | 13.624 | run_rc=0 stdout='478\n' |
| demos/rosetta/479_ownership_float/consumer/ownership_float_consumer.sa | make_float_slot | 15.567 | run_rc=1 stdout='' |
| demos/rosetta/479_ownership_float/main.sa | ownership_float_consumer_value | 13.611 | run_rc=1 stdout='' |
| demos/rosetta/480_callback_reg_float/consumer/callback_float_consumer.sa | CALLBACK_FLOAT_VT | 12.276 | run_rc=0 stdout='480\n' |
| demos/rosetta/480_callback_reg_float/main.sa | callback_float_consumer_value | 13.634 | run_rc=0 stdout='480\n' |
| demos/rosetta/481_opaque_float/consumer/opaque_float_consumer.sa | opaque_float_bridge_value | 14.380 | run_rc=-7 stdout='' |
| demos/rosetta/481_opaque_float/main.sa | opaque_float_consumer_value | 17.964 | run_rc=-7 stdout='' |
| demos/rosetta/482_const_f32_float/consumer/float32_consumer.sa | float32_const_value | 14.889 | run_rc=0 stdout='482\n' |
| demos/rosetta/482_const_f32_float/main.sa | float32_consumer_value | 14.813 | run_rc=0 stdout='482\n' |
| demos/rosetta/483_impl_arith_float/consumer/impl_arith_consumer.sa | impl_arith_value | 14.890 | run_rc=0 stdout='483\n' |
| demos/rosetta/483_impl_arith_float/main.sa | impl_arith_consumer_value | 12.947 | run_rc=0 stdout='483\n' |
| demos/rosetta/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | map_code_to_float | 12.918 | run_rc=0 stdout='484\n' |
| demos/rosetta/484_error_fallback_float/main.sa | error_float_fallback_consumer_value | 16.381 | run_rc=0 stdout='484\n' |
| demos/rosetta/485_vtable_param_float/consumer/param_vtable_consumer.sa | PARAM_VT | 16.095 | run_rc=0 stdout='485\n' |
| demos/rosetta/485_vtable_param_float/main.sa | param_vtable_consumer_value | 15.210 | run_rc=0 stdout='485\n' |
| demos/rosetta/486_diamond_shared_leaf/left/a.sa | leaf_value | 13.996 | run_rc=0 stdout='486\n' |
| demos/rosetta/486_diamond_shared_leaf/main.sa | a_value,b_value | 12.192 | run_rc=0 stdout='486\n' |
| demos/rosetta/486_diamond_shared_leaf/right/b.sa | leaf_value | 17.149 | run_rc=0 stdout='486\n' |
| demos/rosetta/487_four_level_chain/l1/a.sa | b_value | 11.462 | run_rc=0 stdout='487\n' |
| demos/rosetta/487_four_level_chain/l1/l2/b.sa | c_value | 12.410 | run_rc=0 stdout='487\n' |
| demos/rosetta/487_four_level_chain/l1/l2/l3/c.sa | seed_value | 11.854 | run_rc=0 stdout='487\n' |
| demos/rosetta/487_four_level_chain/main.sa | a_value | 13.155 | run_rc=0 stdout='487\n' |
| demos/rosetta/488_sibling_cross_import/east/alpha.sa | beta_value | 17.902 | run_rc=0 stdout='488\n' |
| demos/rosetta/488_sibling_cross_import/main.sa | alpha_value | 12.901 | run_rc=0 stdout='488\n' |
| demos/rosetta/489_same_basename_isolation/main.sa | foo_common_value,bar_common_value | 13.766 | run_rc=0 stdout='489\n' |
| demos/rosetta/490_barrel_three_leaves/main.sa | barrel_value | 12.487 | run_rc=0 stdout='490\n' |
| demos/rosetta/490_barrel_three_leaves/parts/index.sa | part_a,part_b,part_c | 15.795 | run_rc=0 stdout='490\n' |
| demos/rosetta/491_shared_layout_two_bridges/consumer/sum.sa | left_write,right_write | 13.542 | run_rc=-7 stdout='' |
| demos/rosetta/491_shared_layout_two_bridges/main.sa | consumer_sum | 13.225 | run_rc=-7 stdout='' |
| demos/rosetta/492_stateful_shared_module/main.sa | make_acc,acc_add | 13.375 | run_rc=1 stdout='' |
| demos/rosetta/493_float_deep_chain/f1/f2/mid.sa | seed_value | 14.878 | run_rc=0 stdout='493\n' |
| demos/rosetta/493_float_deep_chain/f1/top.sa | mid_value | 10.933 | run_rc=0 stdout='493\n' |
| demos/rosetta/493_float_deep_chain/main.sa | top_value | 12.527 | run_rc=0 stdout='493\n' |
| demos/rosetta/494_versioned_float_iface/main.sa | versioned_float_value | 11.539 | run_rc=0 stdout='494\n' |
| demos/rosetta/494_versioned_float_iface/versions/index.sa | v1_float_value,v2_float_value | 11.919 | run_rc=0 stdout='494\n' |
| demos/rosetta/495_fanout_three_leaves/main.sa | fan_a,fan_b,fan_c | 12.032 | run_rc=0 stdout='495\n' |
| demos/rosetta/502_bare_crossdir_import_reject/east/alpha.sa | beta_value | 13.153 | run_rc=232 stdout='' |
| demos/rosetta/502_bare_crossdir_import_reject/main.sa | alpha_value | 12.134 | run_rc=232 stdout='' |
| demos/rosetta/512_chain3_int/b/mid.sa | chain_a | 13.419 | run_rc=0 stdout='512\n' |
| demos/rosetta/512_chain3_int/c/top.sa | chain_b | 13.747 | run_rc=0 stdout='512\n' |
| demos/rosetta/512_chain3_int/main.sa | chain_c | 13.750 | run_rc=0 stdout='512\n' |
| demos/rosetta/513_diamond_fallible/left/a.sa | shared_base | 19.250 | run_rc=0 stdout='513\n' |
| demos/rosetta/513_diamond_fallible/main.sa | left_value,right_value | 12.222 | run_rc=0 stdout='513\n' |
| demos/rosetta/513_diamond_fallible/right/b.sa | shared_base | 12.231 | run_rc=0 stdout='513\n' |
| demos/rosetta/514_barrel_fallible/main.sa | barrel_sum | 13.809 | run_rc=0 stdout='514\n' |
| demos/rosetta/514_barrel_fallible/parts/index.sa | part_a,part_b,part_c | 14.506 | run_rc=0 stdout='514\n' |
| demos/rosetta/515_branchy_fallible/main.sa | pick_value | 13.643 | run_rc=0 stdout='515\n' |
| demos/rosetta/515_branchy_fallible/picker/pick.sa | small_value,big_value | 11.869 | run_rc=0 stdout='515\n' |
| demos/rosetta/516_loop_fallible/main.sa | step_once | 26.756 | run_rc=0 stdout='516\n' |
| demos/rosetta/517_code_map/consumer/consume.sa | map_code | 15.059 | run_rc=0 stdout='517\n' |
| demos/rosetta/517_code_map/main.sa | mapped_value | 15.292 | run_rc=0 stdout='517\n' |
| demos/rosetta/518_nested3_fallible/l1/l2/mid.sa | l3_value | 11.382 | run_rc=0 stdout='518\n' |
| demos/rosetta/518_nested3_fallible/l1/top.sa | l2_value | 16.713 | run_rc=0 stdout='518\n' |
| demos/rosetta/518_nested3_fallible/main.sa | l1_value | 14.525 | run_rc=0 stdout='518\n' |
| demos/rosetta/519_vtable_fallible_split/consumer/consume.sa | FALL_VT | 13.459 | run_rc=0 stdout='519\n' |
| demos/rosetta/519_vtable_fallible_split/main.sa | consume_value | 11.578 | run_rc=0 stdout='519\n' |
| demos/rosetta/520_mem_fallible_split/consumer/reader.sa | make_slot | 12.479 | run_rc=1 stdout='' |
| demos/rosetta/520_mem_fallible_split/main.sa | read_slot | 14.354 | run_rc=1 stdout='' |
| demos/rosetta/521_callback_fallible_split/consumer/invoke.sa | CB_VT | 12.755 | run_rc=0 stdout='521\n' |
| demos/rosetta/521_callback_fallible_split/main.sa | invoke_add | 12.526 | run_rc=0 stdout='521\n' |

## 6. (c) 已通清单

| 文件 | S1 复验 asm 编译 (ms) | 证据 |
| --- | ---: | --- |
| （无：814 项在 S1 单文件口径下仍全部 HOST） | - | - |

## 7. 814 项逐项名单（归类 + 实测证据 + asm 耗时）

| # | 文件 | 归类 | S1 ms | S2 判定 | S2 ms | S2 证据 |
| ---: | --- | --- | ---: | --- | ---: | --- |
| 1 | demos/c/181_file_descriptor_raii/main.sa | STILL_HOST | 12.672 | STILL_HOST | 16.038 | fd_open,fd_read,fd_close |
| 2 | demos/c/182_mmap_memory_mapping/main.sa | STILL_HOST | 73.155 | STILL_HOST | 101.829 | fd_open,fd_close,_Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNA |
| 3 | demos/c/183_signal_handling_setup/main.sa | STILL_HOST | 92.804 | STILL_HOST | 77.603 | _Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC |
| 4 | demos/c/184_pthread_spawn_join/main.sa | STILL_HOST | 14.968 | STILL_HOST | 14.733 | pthread_spawn,sa_pthread_join,pthread_drop |
| 5 | demos/c/185_dynamic_lib_dlopen/main.sa | STILL_HOST | 93.387 | STILL_HOST | 100.945 | _Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC |
| 6 | demos/c/186_sqlite_c_api_binding/main.sa | STILL_HOST | 14.217 | STILL_HOST | 14.504 | sqlite3_prepare,sqlite3_step,sqlite3_finalize |
| 7 | demos/c/201_pkg_manifest_basic/main.sa | MULTIFILE_ARTIFACT | 13.953 | PASS | 14.072 | run_rc=0 stdout='201\n' |
| 8 | demos/c/201_pkg_manifest_basic/pkg/manifest.sa | MULTIFILE_ARTIFACT | 14.390 | PASS | 16.263 | run_rc=0 stdout='201\n' |
| 9 | demos/c/201_pkg_manifest_basic/src/entry.sa | MULTIFILE_ARTIFACT | 19.893 | PASS | 15.142 | run_rc=0 stdout='201\n' |
| 10 | demos/c/202_pkg_dependencies_local/main.sa | MULTIFILE_ARTIFACT | 19.382 | PASS | 14.621 | run_rc=0 stdout='202\n' |
| 11 | demos/c/202_pkg_dependencies_local/src/lib.sa | MULTIFILE_ARTIFACT | 12.771 | PASS | 13.397 | run_rc=0 stdout='202\n' |
| 12 | demos/c/203_pkg_dependencies_git/main.sa | MULTIFILE_ARTIFACT | 14.938 | PASS | 17.697 | run_rc=0 stdout='203\n' |
| 13 | demos/c/203_pkg_dependencies_git/src/lib.sa | MULTIFILE_ARTIFACT | 18.102 | PASS | 17.725 | run_rc=0 stdout='203\n' |
| 14 | demos/c/204_pkg_dependencies_registry/main.sa | MULTIFILE_ARTIFACT | 15.678 | PASS | 18.691 | run_rc=0 stdout='204\n' |
| 15 | demos/c/204_pkg_dependencies_registry/src/lib.sa | MULTIFILE_ARTIFACT | 12.798 | PASS | 16.881 | run_rc=0 stdout='204\n' |
| 16 | demos/c/205_pkg_cyclic_dependency_reject/main.sa | MULTIFILE_ARTIFACT | 15.457 | PASS | 14.874 | run_rc=205 stdout='' |
| 17 | demos/c/206_pkg_version_resolution/main.sa | MULTIFILE_ARTIFACT | 15.012 | PASS | 11.900 | run_rc=0 stdout='206\n' |
| 18 | demos/c/206_pkg_version_resolution/resolver/index.sa | MULTIFILE_ARTIFACT | 13.974 | PASS | 13.928 | run_rc=0 stdout='206\n' |
| 19 | demos/c/206_pkg_version_resolution/versions/v1_2_3/index.sa | MULTIFILE_ARTIFACT | 13.524 | PASS | 14.384 | run_rc=0 stdout='206\n' |
| 20 | demos/c/206_pkg_version_resolution/versions/v1_4_0/index.sa | MULTIFILE_ARTIFACT | 11.066 | PASS | 13.217 | run_rc=0 stdout='206\n' |
| 21 | demos/c/207_pkg_multiple_versions_conflict/main.sa | SOURCE_DUP_DEF | 12.018 | SOURCE_DUP_DEF | 6.046 | duplicate source symbol: dep_value |
| 22 | demos/c/207_pkg_multiple_versions_conflict/packages/v1_0_0/index.sa | MULTIFILE_ARTIFACT | 12.497 | PASS | 12.353 | run_rc=0 stdout='' |
| 23 | demos/c/207_pkg_multiple_versions_conflict/packages/v2_0_0/index.sa | MULTIFILE_ARTIFACT | 13.380 | PASS | 13.576 | run_rc=0 stdout='' |
| 24 | demos/c/207_pkg_multiple_versions_conflict/resolver/index.sa | SOURCE_DUP_DEF | 13.554 | SOURCE_DUP_DEF | 7.801 | duplicate source symbol: dep_value |
| 25 | demos/c/208_pkg_dev_dependencies/dev/tests/index.sa | MULTIFILE_ARTIFACT | 29.196 | PASS | 14.725 | run_rc=0 stdout='208\n' |
| 26 | demos/c/208_pkg_dev_dependencies/main.sa | MULTIFILE_ARTIFACT | 17.750 | PASS | 18.782 | run_rc=0 stdout='208\n' |
| 27 | demos/c/208_pkg_dev_dependencies/src/index.sa | MULTIFILE_ARTIFACT | 15.347 | PASS | 15.233 | run_rc=0 stdout='208\n' |
| 28 | demos/c/209_pkg_build_dependencies/main.sa | MULTIFILE_ARTIFACT | 14.840 | PASS | 15.436 | run_rc=0 stdout='209\n' |
| 29 | demos/c/209_pkg_build_dependencies/src/index.sa | MULTIFILE_ARTIFACT | 25.112 | PASS | 18.054 | run_rc=0 stdout='209\n' |
| 30 | demos/c/210_pkg_workspace_root/main.sa | MULTIFILE_ARTIFACT | 14.418 | PASS | 16.048 | run_rc=0 stdout='210\n' |
| 31 | demos/c/210_pkg_workspace_root/workspace/index.sa | MULTIFILE_ARTIFACT | 13.142 | PASS | 12.014 | run_rc=0 stdout='210\n' |
| 32 | demos/c/210_pkg_workspace_root/workspace/members/alpha/index.sa | MULTIFILE_ARTIFACT | 12.624 | PASS | 14.911 | run_rc=0 stdout='210\n' |
| 33 | demos/c/210_pkg_workspace_root/workspace/members/beta/index.sa | MULTIFILE_ARTIFACT | 18.082 | PASS | 13.414 | run_rc=0 stdout='210\n' |
| 34 | demos/c/211_pkg_workspace_inheritance/main.sa | MULTIFILE_ARTIFACT | 12.781 | PASS | 17.358 | run_rc=0 stdout='211\n' |
| 35 | demos/c/211_pkg_workspace_inheritance/workspace/index.sa | MULTIFILE_ARTIFACT | 12.154 | PASS | 13.038 | run_rc=0 stdout='211\n' |
| 36 | demos/c/211_pkg_workspace_inheritance/workspace/members/app/index.sa | MULTIFILE_ARTIFACT | 12.875 | PASS | 12.265 | run_rc=0 stdout='211\n' |
| 37 | demos/c/211_pkg_workspace_inheritance/workspace/members/tool/index.sa | MULTIFILE_ARTIFACT | 14.804 | PASS | 12.643 | run_rc=0 stdout='211\n' |
| 38 | demos/c/212_pkg_feature_flags/main.sa | MULTIFILE_ARTIFACT | 12.174 | PASS | 13.288 | run_rc=0 stdout='212\n' |
| 39 | demos/c/212_pkg_feature_flags/src/flags/index.sa | MULTIFILE_ARTIFACT | 13.408 | PASS | 13.228 | run_rc=0 stdout='212\n' |
| 40 | demos/c/212_pkg_feature_flags/src/index.sa | MULTIFILE_ARTIFACT | 11.948 | PASS | 11.812 | run_rc=0 stdout='212\n' |
| 41 | demos/c/213_pkg_default_features/main.sa | MULTIFILE_ARTIFACT | 13.356 | PASS | 12.150 | run_rc=0 stdout='213\n' |
| 42 | demos/c/213_pkg_default_features/src/defaults/index.sa | MULTIFILE_ARTIFACT | 14.774 | PASS | 13.399 | run_rc=0 stdout='213\n' |
| 43 | demos/c/213_pkg_default_features/src/index.sa | MULTIFILE_ARTIFACT | 15.188 | PASS | 18.274 | run_rc=0 stdout='213\n' |
| 44 | demos/c/214_pkg_target_specific_deps/main.sa | MULTIFILE_ARTIFACT | 12.007 | PASS | 17.710 | run_rc=0 stdout='214\n' |
| 45 | demos/c/214_pkg_target_specific_deps/src/index.sa | MULTIFILE_ARTIFACT | 14.241 | PASS | 13.311 | run_rc=0 stdout='214\n' |
| 46 | demos/c/214_pkg_target_specific_deps/src/targets/helpers/index.sa | MULTIFILE_ARTIFACT | 12.075 | PASS | 15.442 | run_rc=0 stdout='214\n' |
| 47 | demos/c/214_pkg_target_specific_deps/src/targets/index.sa | MULTIFILE_ARTIFACT | 15.615 | PASS | 12.447 | run_rc=0 stdout='214\n' |
| 48 | demos/c/215_pkg_patch_override/main.sa | MULTIFILE_ARTIFACT | 14.856 | PASS | 12.446 | run_rc=0 stdout='215\n' |
| 49 | demos/c/215_pkg_patch_override/src/index.sa | MULTIFILE_ARTIFACT | 14.928 | PASS | 11.916 | run_rc=0 stdout='215\n' |
| 50 | demos/c/215_pkg_patch_override/src/patches/helpers/index.sa | MULTIFILE_ARTIFACT | 13.319 | PASS | 13.978 | run_rc=0 stdout='215\n' |
| 51 | demos/c/215_pkg_patch_override/src/patches/helpers/override.sa | MULTIFILE_ARTIFACT | 18.738 | PASS | 14.593 | run_rc=0 stdout='215\n' |
| 52 | demos/c/215_pkg_patch_override/src/patches/index.sa | MULTIFILE_ARTIFACT | 12.086 | PASS | 14.630 | run_rc=0 stdout='215\n' |
| 53 | demos/c/216_pkg_profile_release/main.sa | MULTIFILE_ARTIFACT | 12.136 | PASS | 12.976 | run_rc=0 stdout='216\n' |
| 54 | demos/c/216_pkg_profile_release/src/index.sa | MULTIFILE_ARTIFACT | 20.249 | PASS | 14.849 | run_rc=0 stdout='216\n' |
| 55 | demos/c/216_pkg_profile_release/src/profiles/release/index.sa | MULTIFILE_ARTIFACT | 15.087 | PASS | 13.546 | run_rc=0 stdout='216\n' |
| 56 | demos/c/217_pkg_profile_debug/main.sa | MULTIFILE_ARTIFACT | 13.074 | PASS | 12.905 | run_rc=0 stdout='217\n' |
| 57 | demos/c/217_pkg_profile_debug/src/index.sa | MULTIFILE_ARTIFACT | 14.701 | PASS | 14.375 | run_rc=0 stdout='217\n' |
| 58 | demos/c/217_pkg_profile_debug/src/profiles/debug/index.sa | MULTIFILE_ARTIFACT | 12.823 | PASS | 12.639 | run_rc=0 stdout='217\n' |
| 59 | demos/c/218_pkg_metadata_custom/main.sa | MULTIFILE_ARTIFACT | 15.292 | PASS | 12.563 | run_rc=0 stdout='218\n' |
| 60 | demos/c/218_pkg_metadata_custom/src/index.sa | MULTIFILE_ARTIFACT | 12.428 | PASS | 15.457 | run_rc=0 stdout='218\n' |
| 61 | demos/c/218_pkg_metadata_custom/src/metadata/index.sa | MULTIFILE_ARTIFACT | 12.058 | PASS | 12.140 | run_rc=0 stdout='218\n' |
| 62 | demos/c/219_pkg_bin_multiple/bin/alpha/index.sa | MULTIFILE_ARTIFACT | 18.542 | PASS | 12.594 | run_rc=0 stdout='219\n' |
| 63 | demos/c/219_pkg_bin_multiple/bin/beta/index.sa | MULTIFILE_ARTIFACT | 13.784 | PASS | 13.371 | run_rc=0 stdout='219\n' |
| 64 | demos/c/219_pkg_bin_multiple/bin/index.sa | MULTIFILE_ARTIFACT | 11.678 | PASS | 12.760 | run_rc=0 stdout='219\n' |
| 65 | demos/c/219_pkg_bin_multiple/main.sa | MULTIFILE_ARTIFACT | 11.641 | PASS | 13.465 | run_rc=0 stdout='219\n' |
| 66 | demos/c/220_pkg_lib_dynamic/host/index.sa | MULTIFILE_ARTIFACT | 12.706 | PASS | 13.119 | run_rc=0 stdout='220\n' |
| 67 | demos/c/220_pkg_lib_dynamic/lib/index.sa | MULTIFILE_ARTIFACT | 13.357 | PASS | 22.180 | run_rc=0 stdout='220\n' |
| 68 | demos/c/220_pkg_lib_dynamic/main.sa | MULTIFILE_ARTIFACT | 12.643 | PASS | 16.614 | run_rc=0 stdout='220\n' |
| 69 | demos/c/221_mod_relative_import/chain/step.sa | MULTIFILE_ARTIFACT | 11.059 | PASS | 17.077 | run_rc=0 stdout='221\n' |
| 70 | demos/c/221_mod_relative_import/helper.sa | MULTIFILE_ARTIFACT | 14.472 | PASS | 14.786 | run_rc=0 stdout='221\n' |
| 71 | demos/c/221_mod_relative_import/main.sa | MULTIFILE_ARTIFACT | 18.144 | PASS | 14.686 | run_rc=0 stdout='221\n' |
| 72 | demos/c/222_mod_absolute_import/main.sa | MULTIFILE_ARTIFACT | 13.966 | PASS | 14.420 | run_rc=0 stdout='222\n' |
| 73 | demos/c/222_mod_absolute_import/shared/root/codec/index.sa | MULTIFILE_ARTIFACT | 13.896 | PASS | 17.866 | run_rc=0 stdout='222\n' |
| 74 | demos/c/222_mod_absolute_import/shared/root/index.sa | MULTIFILE_ARTIFACT | 12.389 | PASS | 12.179 | run_rc=0 stdout='222\n' |
| 75 | demos/c/223_mod_visibility_private/internal/bridge.sa | MULTIFILE_ARTIFACT | 10.592 | PASS | 12.729 | run_rc=0 stdout='223\n' |
| 76 | demos/c/223_mod_visibility_private/main.sa | MULTIFILE_ARTIFACT | 18.772 | PASS | 11.732 | run_rc=0 stdout='223\n' |
| 77 | demos/c/223_mod_visibility_private/public/index.sa | MULTIFILE_ARTIFACT | 12.326 | PASS | 11.943 | run_rc=0 stdout='223\n' |
| 78 | demos/c/224_mod_reexport_pub_use/bridge/deep/value.sa | MULTIFILE_ARTIFACT | 12.816 | PASS | 14.420 | run_rc=0 stdout='224\n' |
| 79 | demos/c/224_mod_reexport_pub_use/bridge/index.sa | MULTIFILE_ARTIFACT | 12.907 | PASS | 12.843 | run_rc=0 stdout='224\n' |
| 80 | demos/c/224_mod_reexport_pub_use/main.sa | MULTIFILE_ARTIFACT | 11.469 | PASS | 13.456 | run_rc=0 stdout='224\n' |
| 81 | demos/c/225_mod_namespace_prefix/main.sa | MULTIFILE_ARTIFACT | 12.503 | PASS | 12.863 | run_rc=0 stdout='225\n' |
| 82 | demos/c/225_mod_namespace_prefix/ns/prefix/index.sa | MULTIFILE_ARTIFACT | 11.608 | PASS | 21.204 | run_rc=0 stdout='225\n' |
| 83 | demos/c/226_mod_cyclic_import_detect/cycle/core/a.sa | MULTIFILE_ARTIFACT | 15.170 | PASS | 12.578 | run_rc=226 stdout='' |
| 84 | demos/c/226_mod_cyclic_import_detect/cycle/core/b.sa | MULTIFILE_ARTIFACT | 11.983 | PASS | 13.200 | run_rc=226 stdout='' |
| 85 | demos/c/226_mod_cyclic_import_detect/cycle/core/index.sa | MULTIFILE_ARTIFACT | 13.994 | PASS | 15.655 | run_rc=226 stdout='' |
| 86 | demos/c/226_mod_cyclic_import_detect/cycle/index.sa | MULTIFILE_ARTIFACT | 12.510 | PASS | 16.982 | run_rc=226 stdout='' |
| 87 | demos/c/226_mod_cyclic_import_detect/main.sa | MULTIFILE_ARTIFACT | 13.695 | PASS | 13.126 | run_rc=226 stdout='' |
| 88 | demos/c/227_mod_shadowing_prevention/main.sa | MULTIFILE_ARTIFACT | 11.526 | PASS | 14.258 | run_rc=1 stdout='error\n' |
| 89 | demos/c/227_mod_shadowing_prevention/shadow/left/index.sa | MULTIFILE_ARTIFACT | 17.494 | PASS | 19.056 | run_rc=1 stdout='error\n' |
| 90 | demos/c/227_mod_shadowing_prevention/shadow/registry/index.sa | MULTIFILE_ARTIFACT | 14.748 | PASS | 16.554 | run_rc=1 stdout='error\n' |
| 91 | demos/c/227_mod_shadowing_prevention/shadow/right/index.sa | MULTIFILE_ARTIFACT | 16.088 | PASS | 17.244 | run_rc=1 stdout='error\n' |
| 92 | demos/c/228_mod_iface_separation/main.sa | MULTIFILE_ARTIFACT | 15.492 | PASS | 16.201 | run_rc=1 stdout='error\n' |
| 93 | demos/c/229_mod_layout_injection/main.sa | MULTIFILE_ARTIFACT | 12.862 | PASS | 24.539 | run_rc=1 stdout='error\n' |
| 94 | demos/c/230_mod_std_prelude/main.sa | MULTIFILE_ARTIFACT | 13.715 | PASS | 11.484 | run_rc=0 stdout='230\n' |
| 95 | demos/c/230_mod_std_prelude/prelude/index.sa | MULTIFILE_ARTIFACT | 11.655 | PASS | 18.262 | run_rc=0 stdout='230\n' |
| 96 | demos/c/231_mod_directory_module/main.sa | MULTIFILE_ARTIFACT | 17.825 | PASS | 12.984 | run_rc=0 stdout='231\n' |
| 97 | demos/c/231_mod_directory_module/module/index.sa | MULTIFILE_ARTIFACT | 17.571 | PASS | 18.317 | run_rc=0 stdout='231\n' |
| 98 | demos/c/231_mod_directory_module/module/tree/index.sa | MULTIFILE_ARTIFACT | 15.257 | PASS | 16.721 | run_rc=0 stdout='231\n' |
| 99 | demos/c/232_mod_conditional_import/main.sa | MULTIFILE_ARTIFACT | 14.948 | PASS | 12.713 | run_rc=0 stdout='232\n' |
| 100 | demos/c/232_mod_conditional_import/profiles/index.sa | MULTIFILE_ARTIFACT | 13.175 | PASS | 17.590 | run_rc=0 stdout='232\n' |
| 101 | demos/c/232_mod_conditional_import/profiles/native/index.sa | MULTIFILE_ARTIFACT | 16.492 | PASS | 13.724 | run_rc=0 stdout='232\n' |
| 102 | demos/c/232_mod_conditional_import/profiles/portable/index.sa | MULTIFILE_ARTIFACT | 13.717 | PASS | 13.437 | run_rc=0 stdout='232\n' |
| 103 | demos/c/233_mod_alias_import/alias/deep/index.sa | MULTIFILE_ARTIFACT | 12.124 | PASS | 12.975 | run_rc=0 stdout='233\n' |
| 104 | demos/c/233_mod_alias_import/alias/index.sa | MULTIFILE_ARTIFACT | 11.665 | PASS | 13.875 | run_rc=0 stdout='233\n' |
| 105 | demos/c/233_mod_alias_import/main.sa | MULTIFILE_ARTIFACT | 12.280 | PASS | 12.637 | run_rc=0 stdout='233\n' |
| 106 | demos/c/234_mod_unused_import_lint/lint/index.sa | MULTIFILE_ARTIFACT | 13.289 | PASS | 12.925 | run_rc=0 stdout='234\n' |
| 107 | demos/c/234_mod_unused_import_lint/lint/unused/index.sa | MULTIFILE_ARTIFACT | 11.703 | PASS | 12.775 | run_rc=0 stdout='234\n' |
| 108 | demos/c/234_mod_unused_import_lint/lint/used/index.sa | MULTIFILE_ARTIFACT | 11.842 | PASS | 12.924 | run_rc=0 stdout='234\n' |
| 109 | demos/c/234_mod_unused_import_lint/main.sa | MULTIFILE_ARTIFACT | 12.278 | PASS | 19.213 | run_rc=0 stdout='234\n' |
| 110 | demos/c/235_mod_transitive_dependency/dep/index.sa | MULTIFILE_ARTIFACT | 14.189 | PASS | 13.695 | run_rc=0 stdout='235\n' |
| 111 | demos/c/235_mod_transitive_dependency/dep/mid.sa | MULTIFILE_ARTIFACT | 23.427 | PASS | 15.256 | run_rc=0 stdout='235\n' |
| 112 | demos/c/235_mod_transitive_dependency/main.sa | MULTIFILE_ARTIFACT | 12.555 | PASS | 13.367 | run_rc=0 stdout='235\n' |
| 113 | demos/c/235_mod_transitive_dependency/mid.sa | MULTIFILE_ARTIFACT | 12.849 | PASS | 16.127 | run_rc=0 stdout='235\n' |
| 114 | demos/c/236_mod_extern_block_grouping/ffi/group/bridge.sa | MULTIFILE_ARTIFACT | 14.158 | PASS | 11.762 | run_rc=1 stdout='error\n' |
| 115 | demos/c/236_mod_extern_block_grouping/ffi/group/index.sa | MULTIFILE_ARTIFACT | 13.519 | PASS | 19.942 | run_rc=1 stdout='error\n' |
| 116 | demos/c/236_mod_extern_block_grouping/main.sa | MULTIFILE_ARTIFACT | 16.797 | PASS | 17.254 | run_rc=1 stdout='error\n' |
| 117 | demos/c/237_mod_inline_submodule/main.sa | MULTIFILE_ARTIFACT | 15.026 | PASS | 12.617 | run_rc=0 stdout='237\n' |
| 118 | demos/c/237_mod_inline_submodule/submodule/index.sa | MULTIFILE_ARTIFACT | 15.165 | PASS | 19.947 | run_rc=0 stdout='237\n' |
| 119 | demos/c/237_mod_inline_submodule/submodule/inline/index.sa | MULTIFILE_ARTIFACT | 17.517 | PASS | 12.053 | run_rc=0 stdout='237\n' |
| 120 | demos/c/238_mod_path_resolution_order/main.sa | MULTIFILE_ARTIFACT | 11.942 | PASS | 17.770 | run_rc=0 stdout='238\n' |
| 121 | demos/c/238_mod_path_resolution_order/paths/first/index.sa | MULTIFILE_ARTIFACT | 16.587 | PASS | 14.671 | run_rc=0 stdout='238\n' |
| 122 | demos/c/238_mod_path_resolution_order/paths/index.sa | MULTIFILE_ARTIFACT | 12.615 | PASS | 23.126 | run_rc=0 stdout='238\n' |
| 123 | demos/c/238_mod_path_resolution_order/paths/second/index.sa | MULTIFILE_ARTIFACT | 15.319 | PASS | 13.222 | run_rc=0 stdout='238\n' |
| 124 | demos/c/239_mod_version_suffix_isolation/main.sa | MULTIFILE_ARTIFACT | 15.207 | PASS | 12.891 | run_rc=0 stdout='239\n' |
| 125 | demos/c/239_mod_version_suffix_isolation/versions/index.sa | MULTIFILE_ARTIFACT | 11.174 | PASS | 11.524 | run_rc=0 stdout='239\n' |
| 126 | demos/c/239_mod_version_suffix_isolation/versions/v1/index.sa | MULTIFILE_ARTIFACT | 12.677 | PASS | 22.633 | run_rc=0 stdout='239\n' |
| 127 | demos/c/239_mod_version_suffix_isolation/versions/v2/index.sa | MULTIFILE_ARTIFACT | 16.498 | PASS | 16.009 | run_rc=0 stdout='239\n' |
| 128 | demos/c/240_mod_entry_point_override/entry/default/index.sa | MULTIFILE_ARTIFACT | 13.254 | PASS | 14.700 | run_rc=0 stdout='240\n' |
| 129 | demos/c/240_mod_entry_point_override/entry/index.sa | MULTIFILE_ARTIFACT | 14.473 | PASS | 14.673 | run_rc=0 stdout='240\n' |
| 130 | demos/c/240_mod_entry_point_override/entry/override/index.sa | MULTIFILE_ARTIFACT | 16.954 | PASS | 13.878 | run_rc=0 stdout='240\n' |
| 131 | demos/c/240_mod_entry_point_override/main.sa | MULTIFILE_ARTIFACT | 17.364 | PASS | 13.810 | run_rc=0 stdout='240\n' |
| 132 | demos/c/241_contract_layout_stability/consumer/point_consumer.sa | MULTIFILE_ARTIFACT | 13.659 | PASS | 16.157 | run_rc=1 stdout='error\n' |
| 133 | demos/c/241_contract_layout_stability/main.sa | MULTIFILE_ARTIFACT | 13.525 | PASS | 11.690 | run_rc=1 stdout='error\n' |
| 134 | demos/c/242_contract_opaque_struct/consumer/opaque_consumer.sa | MULTIFILE_ARTIFACT | 10.644 | PASS | 13.822 | run_rc=-11 stdout='' |
| 135 | demos/c/242_contract_opaque_struct/main.sa | MULTIFILE_ARTIFACT | 10.660 | PASS | 12.080 | run_rc=-11 stdout='' |
| 136 | demos/c/243_contract_sig_mismatch_link/consumer/broken_consumer.sa | MULTIFILE_ARTIFACT | 16.580 | PASS | 11.570 | run_rc=0 stdout='243\n' |
| 137 | demos/c/243_contract_sig_mismatch_link/main.sa | MULTIFILE_ARTIFACT | 14.170 | PASS | 13.830 | run_rc=0 stdout='243\n' |
| 138 | demos/c/244_contract_vtable_export/consumer/vtable_consumer.sa | MULTIFILE_ARTIFACT | 15.577 | PASS | 17.868 | run_rc=-4 stdout='' |
| 139 | demos/c/244_contract_vtable_export/main.sa | MULTIFILE_ARTIFACT | 14.737 | PASS | 15.279 | run_rc=-11 stdout='' |
| 140 | demos/c/245_contract_generic_monomorph_share/consumer/generic_consumer.sa | MULTIFILE_ARTIFACT | 16.019 | PASS | 15.190 | run_rc=0 stdout='245\n' |
| 141 | demos/c/245_contract_generic_monomorph_share/main.sa | MULTIFILE_ARTIFACT | 14.957 | PASS | 15.705 | run_rc=0 stdout='245\n' |
| 142 | demos/c/246_contract_semver_minor_update/consumer/minor_consumer.sa | MULTIFILE_ARTIFACT | 15.772 | PASS | 13.771 | run_rc=0 stdout='246\n' |
| 143 | demos/c/246_contract_semver_minor_update/main.sa | MULTIFILE_ARTIFACT | 13.015 | PASS | 13.756 | run_rc=0 stdout='246\n' |
| 144 | demos/c/247_contract_semver_major_break/consumer/major_consumer.sa | MULTIFILE_ARTIFACT | 12.435 | PASS | 13.584 | run_rc=0 stdout='247\n' |
| 145 | demos/c/247_contract_semver_major_break/main.sa | MULTIFILE_ARTIFACT | 13.643 | PASS | 13.725 | run_rc=0 stdout='247\n' |
| 146 | demos/c/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa | MULTIFILE_ARTIFACT | 12.841 | PASS | 22.971 | run_rc=1 stdout='error\n' |
| 147 | demos/c/248_contract_ffi_boundary_trust/main.sa | MULTIFILE_ARTIFACT | 15.761 | PASS | 15.842 | run_rc=1 stdout='error\n' |
| 148 | demos/c/249_contract_macro_export/consumer/macro_consumer.sa | MULTIFILE_ARTIFACT | 17.399 | PASS | 17.262 | run_rc=0 stdout='249\n' |
| 149 | demos/c/249_contract_macro_export/main.sa | MULTIFILE_ARTIFACT | 13.899 | PASS | 13.926 | run_rc=0 stdout='249\n' |
| 150 | demos/c/250_contract_const_export/consumer/const_consumer.sa | MULTIFILE_ARTIFACT | 16.519 | PASS | 14.367 | run_rc=0 stdout='250\n' |
| 151 | demos/c/250_contract_const_export/main.sa | MULTIFILE_ARTIFACT | 14.830 | PASS | 14.814 | run_rc=0 stdout='250\n' |
| 152 | demos/c/251_contract_resource_ownership/consumer/ownership_consumer.sa | MULTIFILE_ARTIFACT | 15.661 | PASS | 12.241 | run_rc=1 stdout='error\n' |
| 153 | demos/c/251_contract_resource_ownership/main.sa | MULTIFILE_ARTIFACT | 13.575 | PASS | 12.050 | run_rc=1 stdout='error\n' |
| 154 | demos/c/252_contract_error_code_mapping/consumer/error_consumer.sa | MULTIFILE_ARTIFACT | 20.365 | PASS | 14.905 | run_rc=0 stdout='252\n' |
| 155 | demos/c/252_contract_error_code_mapping/main.sa | MULTIFILE_ARTIFACT | 13.575 | PASS | 13.886 | run_rc=0 stdout='252\n' |
| 156 | demos/c/253_contract_callback_registration/consumer/callback_consumer.sa | MULTIFILE_ARTIFACT | 16.233 | PASS | 23.995 | run_rc=-11 stdout='' |
| 157 | demos/c/253_contract_callback_registration/main.sa | MULTIFILE_ARTIFACT | 14.379 | PASS | 15.315 | run_rc=-11 stdout='' |
| 158 | demos/c/254_contract_plugin_system/consumer/plugin_consumer.sa | MULTIFILE_ARTIFACT | 14.480 | PASS | 15.239 | run_rc=0 stdout='254\n' |
| 159 | demos/c/254_contract_plugin_system/main.sa | MULTIFILE_ARTIFACT | 16.012 | PASS | 20.063 | run_rc=0 stdout='254\n' |
| 160 | demos/c/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa | MULTIFILE_ARTIFACT | 16.039 | PASS | 27.110 | run_rc=1 stdout='error\n' |
| 161 | demos/c/255_contract_memory_allocator_swap/main.sa | MULTIFILE_ARTIFACT | 15.070 | PASS | 22.034 | run_rc=1 stdout='error\n' |
| 162 | demos/c/256_contract_panic_handler_propagate/consumer/panic_consumer.sa | MULTIFILE_ARTIFACT | 17.463 | PASS | 14.049 | run_rc=0 stdout='256\n' |
| 163 | demos/c/256_contract_panic_handler_propagate/main.sa | MULTIFILE_ARTIFACT | 12.694 | PASS | 14.980 | run_rc=0 stdout='256\n' |
| 164 | demos/c/257_contract_log_facade/consumer/log_consumer.sa | MULTIFILE_ARTIFACT | 18.534 | PASS | 15.443 | run_rc=0 stdout='257\n' |
| 165 | demos/c/257_contract_log_facade/main.sa | MULTIFILE_ARTIFACT | 16.983 | PASS | 14.007 | run_rc=0 stdout='257\n' |
| 166 | demos/c/258_contract_thread_local_isolation/consumer/tls_consumer.sa | MULTIFILE_ARTIFACT | 15.466 | PASS | 15.043 | run_rc=1 stdout='error\n' |
| 167 | demos/c/258_contract_thread_local_isolation/main.sa | MULTIFILE_ARTIFACT | 13.608 | PASS | 22.362 | run_rc=1 stdout='error\n' |
| 168 | demos/c/259_contract_static_init_order/consumer/init_consumer.sa | MULTIFILE_ARTIFACT | 18.996 | PASS | 18.001 | run_rc=0 stdout='259\n' |
| 169 | demos/c/259_contract_static_init_order/main.sa | MULTIFILE_ARTIFACT | 12.793 | PASS | 13.845 | run_rc=0 stdout='259\n' |
| 170 | demos/c/260_contract_deprecated_warning/consumer/deprecated_consumer.sa | MULTIFILE_ARTIFACT | 14.543 | PASS | 16.836 | run_rc=0 stdout='260\n' |
| 171 | demos/c/260_contract_deprecated_warning/main.sa | MULTIFILE_ARTIFACT | 13.352 | PASS | 12.834 | run_rc=0 stdout='260\n' |
| 172 | demos/c/261_build_rs_codegen_saasm/main.sa | MULTIFILE_ARTIFACT | 12.385 | PASS | 13.093 | run_rc=0 stdout='261\n' |
| 173 | demos/c/262_build_bindgen_c_header/main.sa | MULTIFILE_ARTIFACT | 12.110 | PASS | 11.602 | run_rc=0 stdout='262\n' |
| 174 | demos/c/263_build_asset_bundling/main.sa | MULTIFILE_ARTIFACT | 10.709 | PASS | 11.874 | run_rc=0 stdout='263\n' |
| 175 | demos/c/264_build_env_var_injection/main.sa | MULTIFILE_ARTIFACT | 13.234 | PASS | 16.325 | run_rc=0 stdout='264\n' |
| 176 | demos/c/265_build_custom_linker_script/main.sa | MULTIFILE_ARTIFACT | 17.428 | PASS | 17.374 | run_rc=0 stdout='265\n' |
| 177 | demos/c/266_build_pre_compile_hook/main.sa | MULTIFILE_ARTIFACT | 19.750 | PASS | 20.287 | run_rc=0 stdout='266\n' |
| 178 | demos/c/267_build_post_compile_hook/main.sa | MULTIFILE_ARTIFACT | 15.822 | PASS | 14.141 | run_rc=0 stdout='267\n' |
| 179 | demos/c/268_build_cross_compile_wasm/main.sa | MULTIFILE_ARTIFACT | 15.586 | PASS | 17.672 | run_rc=0 stdout='268\n' |
| 180 | demos/c/269_build_cross_compile_windows/main.sa | MULTIFILE_ARTIFACT | 13.994 | PASS | 12.874 | run_rc=0 stdout='269\n' |
| 181 | demos/c/270_build_sysroot_custom/main.sa | MULTIFILE_ARTIFACT | 18.064 | PASS | 14.148 | run_rc=0 stdout='270\n' |
| 182 | demos/c/271_build_optimization_passes/main.sa | MULTIFILE_ARTIFACT | 13.551 | PASS | 12.972 | run_rc=0 stdout='271\n' |
| 183 | demos/c/272_build_sanitizer_flags/main.sa | MULTIFILE_ARTIFACT | 11.631 | PASS | 13.305 | run_rc=0 stdout='272\n' |
| 184 | demos/c/273_build_test_harness/main.sa | MULTIFILE_ARTIFACT | 12.471 | PASS | 13.914 | run_rc=0 stdout='273\n' |
| 185 | demos/c/274_build_benchmark_runner/main.sa | MULTIFILE_ARTIFACT | 12.980 | PASS | 13.340 | run_rc=0 stdout='274\n' |
| 186 | demos/c/275_build_doc_generator/main.sa | MULTIFILE_ARTIFACT | 11.376 | PASS | 12.015 | run_rc=0 stdout='275\n' |
| 187 | demos/c/276_build_incremental_caching/main.sa | MULTIFILE_ARTIFACT | 17.109 | PASS | 14.751 | run_rc=0 stdout='276\n' |
| 188 | demos/c/277_build_parallel_compilation/main.sa | MULTIFILE_ARTIFACT | 13.572 | PASS | 13.190 | run_rc=0 stdout='277\n' |
| 189 | demos/c/278_build_reproducible_builds/main.sa | MULTIFILE_ARTIFACT | 12.438 | PASS | 11.779 | run_rc=0 stdout='278\n' |
| 190 | demos/c/279_build_artifact_caching_remote/main.sa | MULTIFILE_ARTIFACT | 12.106 | PASS | 13.629 | run_rc=0 stdout='279\n' |
| 191 | demos/c/280_build_ci_cd_integration/main.sa | MULTIFILE_ARTIFACT | 12.937 | PASS | 12.509 | run_rc=0 stdout='280\n' |
| 192 | demos/c/281_ffi_link_system_libc/main.sa | MULTIFILE_ARTIFACT | 13.060 | PASS | 14.384 | run_rc=1 stdout='error\n' |
| 193 | demos/c/282_ffi_link_static_c_lib/main.sa | MULTIFILE_ARTIFACT | 12.753 | PASS | 16.733 | run_rc=1 stdout='error\n' |
| 194 | demos/c/283_ffi_link_dynamic_c_lib/main.sa | MULTIFILE_ARTIFACT | 17.433 | PASS | 14.565 | run_rc=1 stdout='error\n' |
| 195 | demos/c/284_ffi_pkg_config_integration/main.sa | MULTIFILE_ARTIFACT | 14.087 | PASS | 17.895 | run_rc=1 stdout='error\n' |
| 196 | demos/c/285_ffi_objective_c_framework/main.sa | MULTIFILE_ARTIFACT | 15.003 | PASS | 13.496 | run_rc=1 stdout='error\n' |
| 197 | demos/c/286_ffi_rust_staticlib_integration/main.sa | MULTIFILE_ARTIFACT | 12.094 | PASS | 12.325 | run_rc=1 stdout='error\n' |
| 198 | demos/c/287_ffi_zig_export_integration/main.sa | MULTIFILE_ARTIFACT | 11.632 | PASS | 14.399 | run_rc=0 stdout='287\n' |
| 199 | demos/c/288_ffi_cxx_name_mangling/main.sa | MULTIFILE_ARTIFACT | 13.364 | PASS | 13.995 | run_rc=1 stdout='error\n' |
| 200 | demos/c/289_ffi_opaque_handle_passing/main.sa | MULTIFILE_ARTIFACT | 17.652 | PASS | 12.565 | run_rc=1 stdout='error\n' |
| 201 | demos/c/290_ffi_callback_thunk/main.sa | MULTIFILE_ARTIFACT | 15.113 | PASS | 13.094 | run_rc=-11 stdout='' |
| 202 | demos/c/291_eco_wasm_host_imports/main.sa | MULTIFILE_ARTIFACT | 12.445 | PASS | 18.611 | run_rc=1 stdout='error\n' |
| 203 | demos/c/292_eco_wasm_memory_export/main.sa | MULTIFILE_ARTIFACT | 15.360 | PASS | 13.115 | run_rc=1 stdout='error\n' |
| 204 | demos/c/293_eco_embedded_no_os/main.sa | MULTIFILE_ARTIFACT | 13.238 | PASS | 12.411 | run_rc=1 stdout='error\n' |
| 205 | demos/c/294_eco_os_kernel_module/main.sa | MULTIFILE_ARTIFACT | 12.555 | PASS | 12.020 | run_rc=1 stdout='error\n' |
| 206 | demos/c/295_eco_bpf_ebpf_bytecode/main.sa | MULTIFILE_ARTIFACT | 18.935 | PASS | 12.549 | run_rc=1 stdout='error\n' |
| 207 | demos/c/296_eco_gpu_ptx_shader/main.sa | MULTIFILE_ARTIFACT | 12.648 | PASS | 13.531 | run_rc=1 stdout='error\n' |
| 208 | demos/c/297_eco_game_engine_ecs/main.sa | MULTIFILE_ARTIFACT | 15.030 | PASS | 12.734 | run_rc=1 stdout='error\n' |
| 209 | demos/c/298_eco_cryptography_simd/main.sa | MULTIFILE_ARTIFACT | 14.851 | PASS | 11.325 | run_rc=1 stdout='error\n' |
| 210 | demos/c/299_eco_language_server_protocol/main.sa | MULTIFILE_ARTIFACT | 11.708 | PASS | 17.560 | run_rc=1 stdout='error\n' |
| 211 | demos/c/300_eco_sa_lang_registry_publish/main.sa | MULTIFILE_ARTIFACT | 11.949 | PASS | 12.215 | run_rc=1 stdout='error\n' |
| 212 | demos/c/301_http_client_saasm/main.sa | STILL_HOST | 14.464 | STILL_HOST | 16.142 | sa_http_client_new,sa_http_client_req_new,sa_http_client_req_add_heade |
| 213 | demos/c/302_http_server_saasm/main.sa | STILL_HOST | 17.032 | STILL_HOST | 13.044 | sa_http_server_new,sa_http_server_start,sa_http_server_accept,sa_http_ |
| 214 | demos/c/335_ts_slice_inverted_bounds/main.sa | STILL_HOST | 11.687 | STILL_HOST | 11.979 | ts_str_slice |
| 215 | demos/c/476_const_float/consumer/float_consumer.sa | MULTIFILE_ARTIFACT | 12.075 | PASS | 12.479 | run_rc=0 stdout='476\n' |
| 216 | demos/c/476_const_float/main.sa | MULTIFILE_ARTIFACT | 12.122 | PASS | 11.541 | run_rc=0 stdout='476\n' |
| 217 | demos/c/477_error_map_float/consumer/error_float_consumer.sa | MULTIFILE_ARTIFACT | 10.906 | PASS | 14.503 | run_rc=0 stdout='477\n' |
| 218 | demos/c/477_error_map_float/main.sa | MULTIFILE_ARTIFACT | 13.596 | PASS | 16.085 | run_rc=0 stdout='477\n' |
| 219 | demos/c/478_vtable_export_float/consumer/float_vtable_consumer.sa | MULTIFILE_ARTIFACT | 13.221 | PASS | 15.506 | run_rc=0 stdout='478\n' |
| 220 | demos/c/478_vtable_export_float/main.sa | MULTIFILE_ARTIFACT | 11.333 | PASS | 14.914 | run_rc=0 stdout='478\n' |
| 221 | demos/c/479_ownership_float/consumer/ownership_float_consumer.sa | MULTIFILE_ARTIFACT | 10.733 | PASS | 11.761 | run_rc=1 stdout='' |
| 222 | demos/c/479_ownership_float/main.sa | MULTIFILE_ARTIFACT | 13.051 | PASS | 11.956 | run_rc=1 stdout='' |
| 223 | demos/c/480_callback_reg_float/consumer/callback_float_consumer.sa | MULTIFILE_ARTIFACT | 12.053 | PASS | 12.757 | run_rc=0 stdout='480\n' |
| 224 | demos/c/480_callback_reg_float/main.sa | MULTIFILE_ARTIFACT | 12.328 | PASS | 11.779 | run_rc=0 stdout='480\n' |
| 225 | demos/c/481_opaque_float/consumer/opaque_float_consumer.sa | MULTIFILE_ARTIFACT | 15.839 | PASS | 16.362 | run_rc=-7 stdout='' |
| 226 | demos/c/481_opaque_float/main.sa | MULTIFILE_ARTIFACT | 12.369 | PASS | 16.996 | run_rc=-7 stdout='' |
| 227 | demos/c/482_const_f32_float/consumer/float32_consumer.sa | MULTIFILE_ARTIFACT | 14.728 | PASS | 11.993 | run_rc=0 stdout='482\n' |
| 228 | demos/c/482_const_f32_float/main.sa | MULTIFILE_ARTIFACT | 12.169 | PASS | 13.168 | run_rc=0 stdout='482\n' |
| 229 | demos/c/483_impl_arith_float/consumer/impl_arith_consumer.sa | MULTIFILE_ARTIFACT | 14.735 | PASS | 11.202 | run_rc=0 stdout='483\n' |
| 230 | demos/c/483_impl_arith_float/main.sa | MULTIFILE_ARTIFACT | 10.776 | PASS | 17.020 | run_rc=0 stdout='483\n' |
| 231 | demos/c/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | MULTIFILE_ARTIFACT | 10.323 | PASS | 11.581 | run_rc=0 stdout='484\n' |
| 232 | demos/c/484_error_fallback_float/main.sa | MULTIFILE_ARTIFACT | 14.282 | PASS | 11.845 | run_rc=0 stdout='484\n' |
| 233 | demos/c/485_vtable_param_float/consumer/param_vtable_consumer.sa | MULTIFILE_ARTIFACT | 13.651 | PASS | 13.346 | run_rc=0 stdout='485\n' |
| 234 | demos/c/485_vtable_param_float/main.sa | MULTIFILE_ARTIFACT | 12.195 | PASS | 11.827 | run_rc=0 stdout='485\n' |
| 235 | demos/c/486_diamond_shared_leaf/left/a.sa | MULTIFILE_ARTIFACT | 15.392 | PASS | 15.120 | run_rc=0 stdout='486\n' |
| 236 | demos/c/486_diamond_shared_leaf/main.sa | MULTIFILE_ARTIFACT | 13.123 | PASS | 15.509 | run_rc=0 stdout='486\n' |
| 237 | demos/c/486_diamond_shared_leaf/right/b.sa | MULTIFILE_ARTIFACT | 13.284 | PASS | 19.560 | run_rc=0 stdout='486\n' |
| 238 | demos/c/487_four_level_chain/l1/a.sa | MULTIFILE_ARTIFACT | 13.789 | PASS | 17.689 | run_rc=0 stdout='487\n' |
| 239 | demos/c/487_four_level_chain/l1/l2/b.sa | MULTIFILE_ARTIFACT | 14.476 | PASS | 14.128 | run_rc=0 stdout='487\n' |
| 240 | demos/c/487_four_level_chain/l1/l2/l3/c.sa | MULTIFILE_ARTIFACT | 18.531 | PASS | 11.897 | run_rc=0 stdout='487\n' |
| 241 | demos/c/487_four_level_chain/main.sa | MULTIFILE_ARTIFACT | 17.648 | PASS | 13.994 | run_rc=0 stdout='487\n' |
| 242 | demos/c/488_sibling_cross_import/east/alpha.sa | MULTIFILE_ARTIFACT | 12.543 | PASS | 14.166 | run_rc=0 stdout='488\n' |
| 243 | demos/c/488_sibling_cross_import/main.sa | MULTIFILE_ARTIFACT | 13.732 | PASS | 12.917 | run_rc=0 stdout='488\n' |
| 244 | demos/c/489_same_basename_isolation/main.sa | MULTIFILE_ARTIFACT | 12.522 | PASS | 13.841 | run_rc=0 stdout='489\n' |
| 245 | demos/c/490_barrel_three_leaves/main.sa | MULTIFILE_ARTIFACT | 12.684 | PASS | 12.255 | run_rc=0 stdout='490\n' |
| 246 | demos/c/490_barrel_three_leaves/parts/index.sa | MULTIFILE_ARTIFACT | 11.364 | PASS | 11.893 | run_rc=0 stdout='490\n' |
| 247 | demos/c/491_shared_layout_two_bridges/consumer/sum.sa | MULTIFILE_ARTIFACT | 11.510 | PASS | 15.263 | run_rc=-7 stdout='' |
| 248 | demos/c/491_shared_layout_two_bridges/main.sa | MULTIFILE_ARTIFACT | 14.607 | PASS | 16.035 | run_rc=-7 stdout='' |
| 249 | demos/c/492_stateful_shared_module/main.sa | MULTIFILE_ARTIFACT | 14.984 | PASS | 12.408 | run_rc=1 stdout='' |
| 250 | demos/c/493_float_deep_chain/f1/f2/mid.sa | MULTIFILE_ARTIFACT | 10.968 | PASS | 11.123 | run_rc=0 stdout='493\n' |
| 251 | demos/c/493_float_deep_chain/f1/top.sa | MULTIFILE_ARTIFACT | 16.850 | PASS | 15.394 | run_rc=0 stdout='493\n' |
| 252 | demos/c/493_float_deep_chain/main.sa | MULTIFILE_ARTIFACT | 10.883 | PASS | 13.095 | run_rc=0 stdout='493\n' |
| 253 | demos/c/494_versioned_float_iface/main.sa | MULTIFILE_ARTIFACT | 13.677 | PASS | 13.007 | run_rc=0 stdout='494\n' |
| 254 | demos/c/494_versioned_float_iface/versions/index.sa | MULTIFILE_ARTIFACT | 14.938 | PASS | 13.810 | run_rc=0 stdout='494\n' |
| 255 | demos/c/495_fanout_three_leaves/main.sa | MULTIFILE_ARTIFACT | 22.106 | PASS | 15.643 | run_rc=0 stdout='495\n' |
| 256 | demos/c/496_npm_os_totalmem/main.sa | STILL_HOST | 15.043 | STILL_HOST | 13.616 | npm_totalmem |
| 257 | demos/c/497_npm_os_parallelism/main.sa | STILL_HOST | 14.952 | STILL_HOST | 12.141 | npm_parallelism |
| 258 | demos/c/498_npm_path_isabs/main.sa | STILL_HOST | 12.554 | STILL_HOST | 12.003 | npm_isabs |
| 259 | demos/c/499_npm_util_isequal/main.sa | STILL_HOST | 13.763 | STILL_HOST | 17.228 | npm_iseq |
| 260 | demos/c/500_npm_ns_isabs/main.sa | STILL_HOST | 12.292 | STILL_HOST | 10.745 | npm_ns_isabs |
| 261 | demos/c/501_npm_ns_isequal/main.sa | STILL_HOST | 13.020 | STILL_HOST | 13.365 | npm_ns_iseq |
| 262 | demos/c/502_bare_crossdir_import_reject/east/alpha.sa | MULTIFILE_ARTIFACT | 13.624 | PASS | 12.552 | run_rc=232 stdout='' |
| 263 | demos/c/502_bare_crossdir_import_reject/main.sa | MULTIFILE_ARTIFACT | 16.309 | PASS | 12.069 | run_rc=232 stdout='' |
| 264 | demos/c/512_chain3_int/b/mid.sa | MULTIFILE_ARTIFACT | 12.120 | PASS | 14.098 | run_rc=0 stdout='512\n' |
| 265 | demos/c/512_chain3_int/c/top.sa | MULTIFILE_ARTIFACT | 11.998 | PASS | 11.534 | run_rc=0 stdout='512\n' |
| 266 | demos/c/512_chain3_int/main.sa | MULTIFILE_ARTIFACT | 13.135 | PASS | 14.885 | run_rc=0 stdout='512\n' |
| 267 | demos/c/513_diamond_fallible/left/a.sa | MULTIFILE_ARTIFACT | 12.775 | PASS | 11.244 | run_rc=0 stdout='513\n' |
| 268 | demos/c/513_diamond_fallible/main.sa | MULTIFILE_ARTIFACT | 14.741 | PASS | 13.398 | run_rc=0 stdout='513\n' |
| 269 | demos/c/513_diamond_fallible/right/b.sa | MULTIFILE_ARTIFACT | 14.500 | PASS | 16.122 | run_rc=0 stdout='513\n' |
| 270 | demos/c/514_barrel_fallible/main.sa | MULTIFILE_ARTIFACT | 12.636 | PASS | 15.409 | run_rc=0 stdout='514\n' |
| 271 | demos/c/514_barrel_fallible/parts/index.sa | MULTIFILE_ARTIFACT | 12.285 | PASS | 15.086 | run_rc=0 stdout='514\n' |
| 272 | demos/c/515_branchy_fallible/main.sa | MULTIFILE_ARTIFACT | 10.092 | PASS | 12.011 | run_rc=0 stdout='515\n' |
| 273 | demos/c/515_branchy_fallible/picker/pick.sa | MULTIFILE_ARTIFACT | 24.751 | PASS | 12.177 | run_rc=0 stdout='515\n' |
| 274 | demos/c/516_loop_fallible/main.sa | MULTIFILE_ARTIFACT | 15.227 | PASS | 12.588 | run_rc=0 stdout='516\n' |
| 275 | demos/c/517_code_map/consumer/consume.sa | MULTIFILE_ARTIFACT | 10.318 | PASS | 12.370 | run_rc=0 stdout='517\n' |
| 276 | demos/c/517_code_map/main.sa | MULTIFILE_ARTIFACT | 12.417 | PASS | 14.733 | run_rc=0 stdout='517\n' |
| 277 | demos/c/518_nested3_fallible/l1/l2/mid.sa | MULTIFILE_ARTIFACT | 12.759 | PASS | 12.384 | run_rc=0 stdout='518\n' |
| 278 | demos/c/518_nested3_fallible/l1/top.sa | MULTIFILE_ARTIFACT | 11.990 | PASS | 13.740 | run_rc=0 stdout='518\n' |
| 279 | demos/c/518_nested3_fallible/main.sa | MULTIFILE_ARTIFACT | 10.515 | PASS | 14.763 | run_rc=0 stdout='518\n' |
| 280 | demos/c/519_vtable_fallible_split/consumer/consume.sa | MULTIFILE_ARTIFACT | 11.645 | PASS | 11.905 | run_rc=0 stdout='519\n' |
| 281 | demos/c/519_vtable_fallible_split/main.sa | MULTIFILE_ARTIFACT | 17.301 | PASS | 13.225 | run_rc=0 stdout='519\n' |
| 282 | demos/c/520_mem_fallible_split/consumer/reader.sa | MULTIFILE_ARTIFACT | 10.708 | PASS | 14.308 | run_rc=1 stdout='' |
| 283 | demos/c/520_mem_fallible_split/main.sa | MULTIFILE_ARTIFACT | 11.328 | PASS | 13.208 | run_rc=1 stdout='' |
| 284 | demos/c/521_callback_fallible_split/consumer/invoke.sa | MULTIFILE_ARTIFACT | 11.265 | PASS | 14.050 | run_rc=0 stdout='521\n' |
| 285 | demos/c/521_callback_fallible_split/main.sa | MULTIFILE_ARTIFACT | 12.655 | PASS | 11.869 | run_rc=0 stdout='521\n' |
| 286 | demos/c/964_cookie_jar/main.sa | STILL_HOST | 11.877 | STILL_HOST | 16.875 | sa_cookie_jar_new,sa_cookie_jar_store,sa_cookie_jar_count,sa_cookie_ja |
| 287 | demos/c/965_tls_config/main.sa | STILL_HOST | 20.799 | STILL_HOST | 13.603 | sa_std_tls_client_config_new,sa_std_tls_client_config_add_ca_memory,sa |
| 288 | demos/c/966_sockopt_loopback/main.sa | STILL_HOST | 16.441 | STILL_HOST | 13.597 | sa_std_net_udp_bind,sa_std_net_socket_setsockopt_int,sa_std_net_socket |
| 289 | demos/c/974_sab_call_dest/main.sa | STILL_HOST | 14.257 | STILL_HOST | 11.663 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 290 | demos/compare/macro_hell.sa | STILL_HOST | 194.361 | STILL_HOST | 188.127 | ecs_0,ecs_1,ecs_2,ecs_3,ecs_4,ecs_5,ecs_6,ecs_7 |
| 291 | demos/compare/peer_b64.sa | STILL_HOST | 14.728 | STILL_HOST | 14.944 | sa_b64dec |
| 292 | demos/compare/peer_b645000.sa | STILL_HOST | 13.062 | STILL_HOST | 12.288 | sa_b64dec |
| 293 | demos/compare/peer_b64bad.sa | STILL_HOST | 11.678 | STILL_HOST | 11.823 | sa_b64dec_simd |
| 294 | demos/compare/peer_b64mid.sa | STILL_HOST | 13.094 | STILL_HOST | 14.202 | sa_b64dec_simd |
| 295 | demos/compare/peer_b64n.sa | STILL_HOST | 14.207 | STILL_HOST | 15.419 | sa_b64dec_simd |
| 296 | demos/compare/peer_b64n20000.sa | STILL_HOST | 15.041 | STILL_HOST | 13.052 | sa_b64dec_simd |
| 297 | demos/compare/peer_b64n5000.sa | STILL_HOST | 11.917 | STILL_HOST | 14.110 | sa_b64dec_simd |
| 298 | demos/compare/peer_b64nbig.sa | STILL_HOST | 12.619 | STILL_HOST | 13.848 | sa_b64dec_simd |
| 299 | demos/compare/peer_b64t.sa | STILL_HOST | 11.745 | STILL_HOST | 13.001 | sa_b64dec_simd |
| 300 | demos/compare/peer_esc.sa | STILL_HOST | 11.998 | STILL_HOST | 15.822 | sa_esc_html |
| 301 | demos/compare/peer_esc500.sa | STILL_HOST | 15.440 | STILL_HOST | 12.664 | sa_esc_html |
| 302 | demos/compare/peer_findj.sa | STILL_HOST | 12.106 | STILL_HOST | 16.166 | sa_mfind_u8 |
| 303 | demos/compare/peer_findj5000.sa | STILL_HOST | 15.186 | STILL_HOST | 16.455 | sa_mfind_u8 |
| 304 | demos/compare/peer_findjh.sa | STILL_HOST | 13.168 | STILL_HOST | 17.046 | sa_mfind_u8 |
| 305 | demos/compare/peer_findm.sa | STILL_HOST | 14.532 | STILL_HOST | 12.902 | sa_mfind_u8 |
| 306 | demos/compare/peer_findm100k.sa | STILL_HOST | 12.271 | STILL_HOST | 11.591 | sa_mfind_u8 |
| 307 | demos/compare/peer_findm5000.sa | STILL_HOST | 13.109 | STILL_HOST | 13.551 | sa_mfind_u8 |
| 308 | demos/compare/peer_findr.sa | STILL_HOST | 16.440 | STILL_HOST | 12.771 | sa_mfind_u32 |
| 309 | demos/compare/peer_findr20000.sa | STILL_HOST | 14.390 | STILL_HOST | 11.904 | sa_mfind_u32 |
| 310 | demos/compare/peer_findu32.sa | STILL_HOST | 11.192 | STILL_HOST | 13.259 | sa_mfind_u32 |
| 311 | demos/compare/peer_findu325000.sa | STILL_HOST | 14.975 | STILL_HOST | 12.548 | sa_mfind_u32 |
| 312 | demos/compare/peer_hex.sa | STILL_HOST | 14.517 | STILL_HOST | 15.543 | sa_hexdec |
| 313 | demos/compare/peer_hex5000.sa | STILL_HOST | 13.022 | STILL_HOST | 14.017 | sa_hexdec |
| 314 | demos/compare/peer_hexbad.sa | STILL_HOST | 12.436 | STILL_HOST | 13.086 | sa_hexdec_simd |
| 315 | demos/compare/peer_hexbig.sa | STILL_HOST | 14.043 | STILL_HOST | 13.778 | sa_hexdec |
| 316 | demos/compare/peer_hexmid.sa | STILL_HOST | 13.362 | STILL_HOST | 16.000 | sa_hexdec_simd |
| 317 | demos/compare/peer_hexn.sa | STILL_HOST | 15.962 | STILL_HOST | 14.771 | sa_hexdec_simd |
| 318 | demos/compare/peer_hexn20000.sa | STILL_HOST | 11.934 | STILL_HOST | 12.752 | sa_hexdec_simd |
| 319 | demos/compare/peer_hexn5000.sa | STILL_HOST | 13.338 | STILL_HOST | 14.683 | sa_hexdec_simd |
| 320 | demos/compare/peer_hexnbig.sa | STILL_HOST | 16.026 | STILL_HOST | 13.237 | sa_hexdec_simd |
| 321 | demos/compare/peer_hext.sa | STILL_HOST | 11.524 | STILL_HOST | 13.520 | sa_hexdec_simd |
| 322 | demos/compare/thread_bench.sa | STILL_HOST | 13.451 | STILL_HOST | 12.342 | pthread_spawn,sa_pthread_join |
| 323 | demos/js/181_file_descriptor_raii/main.sa | STILL_HOST | 14.159 | STILL_HOST | 11.924 | fd_open,fd_read,fd_close |
| 324 | demos/js/182_mmap_memory_mapping/main.sa | STILL_HOST | 68.439 | STILL_HOST | 79.515 | fd_open,fd_close,_Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNA |
| 325 | demos/js/183_signal_handling_setup/main.sa | STILL_HOST | 79.832 | STILL_HOST | 89.591 | _Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC |
| 326 | demos/js/184_pthread_spawn_join/main.sa | STILL_HOST | 13.636 | STILL_HOST | 18.313 | pthread_spawn,sa_pthread_join,pthread_drop |
| 327 | demos/js/185_dynamic_lib_dlopen/main.sa | STILL_HOST | 70.584 | STILL_HOST | 71.132 | _Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC |
| 328 | demos/js/186_sqlite_c_api_binding/main.sa | STILL_HOST | 12.589 | STILL_HOST | 12.201 | sqlite3_prepare,sqlite3_step,sqlite3_finalize |
| 329 | demos/js/201_pkg_manifest_basic/main.sa | INCOMPLETE_SOURCE | 15.749 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/entry.sa |
| 330 | demos/js/202_pkg_dependencies_local/main.sa | INCOMPLETE_SOURCE | 15.781 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/lib.sa |
| 331 | demos/js/203_pkg_dependencies_git/main.sa | INCOMPLETE_SOURCE | 31.737 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/lib.sa |
| 332 | demos/js/204_pkg_dependencies_registry/main.sa | INCOMPLETE_SOURCE | 14.062 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/lib.sa |
| 333 | demos/js/206_pkg_version_resolution/main.sa | INCOMPLETE_SOURCE | 12.146 | INCOMPLETE_SOURCE | 0.000 | missing @import: resolver/index.sa |
| 334 | demos/js/208_pkg_dev_dependencies/main.sa | INCOMPLETE_SOURCE | 12.188 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 335 | demos/js/209_pkg_build_dependencies/main.sa | INCOMPLETE_SOURCE | 13.859 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 336 | demos/js/210_pkg_workspace_root/main.sa | INCOMPLETE_SOURCE | 15.347 | INCOMPLETE_SOURCE | 0.000 | missing @import: workspace/index.sa |
| 337 | demos/js/211_pkg_workspace_inheritance/main.sa | INCOMPLETE_SOURCE | 13.733 | INCOMPLETE_SOURCE | 0.000 | missing @import: workspace/index.sa |
| 338 | demos/js/212_pkg_feature_flags/main.sa | INCOMPLETE_SOURCE | 13.721 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 339 | demos/js/213_pkg_default_features/main.sa | INCOMPLETE_SOURCE | 12.901 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 340 | demos/js/214_pkg_target_specific_deps/main.sa | INCOMPLETE_SOURCE | 12.689 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 341 | demos/js/215_pkg_patch_override/main.sa | INCOMPLETE_SOURCE | 19.759 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 342 | demos/js/216_pkg_profile_release/main.sa | INCOMPLETE_SOURCE | 15.333 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 343 | demos/js/217_pkg_profile_debug/main.sa | INCOMPLETE_SOURCE | 14.279 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 344 | demos/js/218_pkg_metadata_custom/main.sa | INCOMPLETE_SOURCE | 13.758 | INCOMPLETE_SOURCE | 0.000 | missing @import: src/index.sa |
| 345 | demos/js/219_pkg_bin_multiple/main.sa | INCOMPLETE_SOURCE | 13.482 | INCOMPLETE_SOURCE | 0.000 | missing @import: bin/index.sa |
| 346 | demos/js/220_pkg_lib_dynamic/main.sa | INCOMPLETE_SOURCE | 13.082 | INCOMPLETE_SOURCE | 0.000 | missing @import: host/index.sa,lib/index.sa |
| 347 | demos/js/221_mod_relative_import/main.sa | INCOMPLETE_SOURCE | 17.473 | INCOMPLETE_SOURCE | 0.000 | missing @import: helper.sa |
| 348 | demos/js/222_mod_absolute_import/main.sa | INCOMPLETE_SOURCE | 18.298 | INCOMPLETE_SOURCE | 0.000 | missing @import: shared/root/index.sa |
| 349 | demos/js/223_mod_visibility_private/main.sa | INCOMPLETE_SOURCE | 15.948 | INCOMPLETE_SOURCE | 0.000 | missing @import: public/index.sa |
| 350 | demos/js/224_mod_reexport_pub_use/main.sa | INCOMPLETE_SOURCE | 15.268 | INCOMPLETE_SOURCE | 0.000 | missing @import: bridge/index.sa |
| 351 | demos/js/225_mod_namespace_prefix/main.sa | INCOMPLETE_SOURCE | 14.822 | INCOMPLETE_SOURCE | 0.000 | missing @import: ns/prefix/index.sa |
| 352 | demos/js/228_mod_iface_separation/main.sa | INCOMPLETE_SOURCE | 16.135 | INCOMPLETE_SOURCE | 0.000 | missing @import: api/contract.sai,layout/contract.sal,impl/contract.sa |
| 353 | demos/js/229_mod_layout_injection/main.sa | INCOMPLETE_SOURCE | 15.275 | INCOMPLETE_SOURCE | 0.000 | missing @import: api/record.sai,layout/record.sal,bridge/record.sa |
| 354 | demos/js/230_mod_std_prelude/main.sa | INCOMPLETE_SOURCE | 20.593 | INCOMPLETE_SOURCE | 0.000 | missing @import: prelude/index.sa |
| 355 | demos/js/231_mod_directory_module/main.sa | INCOMPLETE_SOURCE | 14.478 | INCOMPLETE_SOURCE | 0.000 | missing @import: module/index.sa |
| 356 | demos/js/232_mod_conditional_import/main.sa | INCOMPLETE_SOURCE | 17.821 | INCOMPLETE_SOURCE | 0.000 | missing @import: profiles/index.sa |
| 357 | demos/js/233_mod_alias_import/main.sa | INCOMPLETE_SOURCE | 13.230 | INCOMPLETE_SOURCE | 0.000 | missing @import: alias/index.sa |
| 358 | demos/js/234_mod_unused_import_lint/main.sa | INCOMPLETE_SOURCE | 13.982 | INCOMPLETE_SOURCE | 0.000 | missing @import: lint/index.sa |
| 359 | demos/js/235_mod_transitive_dependency/main.sa | INCOMPLETE_SOURCE | 12.755 | INCOMPLETE_SOURCE | 0.000 | missing @import: dep/index.sa |
| 360 | demos/js/236_mod_extern_block_grouping/main.sa | INCOMPLETE_SOURCE | 14.471 | INCOMPLETE_SOURCE | 0.000 | missing @import: ffi/group/index.sa |
| 361 | demos/js/237_mod_inline_submodule/main.sa | INCOMPLETE_SOURCE | 12.915 | INCOMPLETE_SOURCE | 0.000 | missing @import: submodule/index.sa |
| 362 | demos/js/238_mod_path_resolution_order/main.sa | INCOMPLETE_SOURCE | 13.971 | INCOMPLETE_SOURCE | 0.000 | missing @import: paths/index.sa |
| 363 | demos/js/239_mod_version_suffix_isolation/main.sa | INCOMPLETE_SOURCE | 12.430 | INCOMPLETE_SOURCE | 0.000 | missing @import: versions/index.sa |
| 364 | demos/js/240_mod_entry_point_override/main.sa | INCOMPLETE_SOURCE | 13.349 | INCOMPLETE_SOURCE | 0.000 | missing @import: entry/index.sa |
| 365 | demos/js/241_contract_layout_stability/main.sa | INCOMPLETE_SOURCE | 11.592 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/point_consumer.sa |
| 366 | demos/js/242_contract_opaque_struct/main.sa | INCOMPLETE_SOURCE | 13.000 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/opaque_consumer.sa |
| 367 | demos/js/244_contract_vtable_export/main.sa | INCOMPLETE_SOURCE | 11.669 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/vtable_consumer.sa |
| 368 | demos/js/245_contract_generic_monomorph_share/main.sa | INCOMPLETE_SOURCE | 12.637 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/generic_consumer.sa |
| 369 | demos/js/246_contract_semver_minor_update/main.sa | INCOMPLETE_SOURCE | 13.251 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/minor_consumer.sa |
| 370 | demos/js/247_contract_semver_major_break/main.sa | INCOMPLETE_SOURCE | 15.651 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/major_consumer.sa |
| 371 | demos/js/248_contract_ffi_boundary_trust/main.sa | INCOMPLETE_SOURCE | 13.190 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/boundary_consumer.sa |
| 372 | demos/js/249_contract_macro_export/main.sa | INCOMPLETE_SOURCE | 12.185 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/macro_consumer.sa |
| 373 | demos/js/250_contract_const_export/main.sa | INCOMPLETE_SOURCE | 12.116 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/const_consumer.sa |
| 374 | demos/js/251_contract_resource_ownership/main.sa | INCOMPLETE_SOURCE | 14.986 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/ownership_consumer.sa |
| 375 | demos/js/252_contract_error_code_mapping/main.sa | INCOMPLETE_SOURCE | 12.510 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/error_consumer.sa |
| 376 | demos/js/253_contract_callback_registration/main.sa | INCOMPLETE_SOURCE | 12.659 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/callback_consumer.sa |
| 377 | demos/js/254_contract_plugin_system/main.sa | INCOMPLETE_SOURCE | 12.150 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/plugin_consumer.sa |
| 378 | demos/js/255_contract_memory_allocator_swap/main.sa | INCOMPLETE_SOURCE | 11.950 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/allocator_consumer.sa |
| 379 | demos/js/256_contract_panic_handler_propagate/main.sa | INCOMPLETE_SOURCE | 14.992 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/panic_consumer.sa |
| 380 | demos/js/257_contract_log_facade/main.sa | INCOMPLETE_SOURCE | 13.202 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/log_consumer.sa |
| 381 | demos/js/258_contract_thread_local_isolation/main.sa | INCOMPLETE_SOURCE | 14.368 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/tls_consumer.sa |
| 382 | demos/js/259_contract_static_init_order/main.sa | INCOMPLETE_SOURCE | 11.311 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/init_consumer.sa |
| 383 | demos/js/260_contract_deprecated_warning/main.sa | INCOMPLETE_SOURCE | 11.347 | INCOMPLETE_SOURCE | 0.000 | missing @import: consumer/deprecated_consumer.sa |
| 384 | demos/js/261_build_rs_codegen_saasm/main.sa | MULTIFILE_ARTIFACT | 12.320 | PASS | 12.094 | run_rc=0 stdout='261\n' |
| 385 | demos/js/262_build_bindgen_c_header/main.sa | MULTIFILE_ARTIFACT | 12.978 | PASS | 14.478 | run_rc=0 stdout='262\n' |
| 386 | demos/js/263_build_asset_bundling/main.sa | MULTIFILE_ARTIFACT | 13.809 | PASS | 13.920 | run_rc=0 stdout='263\n' |
| 387 | demos/js/264_build_env_var_injection/main.sa | MULTIFILE_ARTIFACT | 14.138 | PASS | 12.998 | run_rc=0 stdout='264\n' |
| 388 | demos/js/265_build_custom_linker_script/main.sa | MULTIFILE_ARTIFACT | 11.071 | PASS | 11.528 | run_rc=0 stdout='265\n' |
| 389 | demos/js/266_build_pre_compile_hook/main.sa | MULTIFILE_ARTIFACT | 13.186 | PASS | 13.897 | run_rc=0 stdout='266\n' |
| 390 | demos/js/267_build_post_compile_hook/main.sa | MULTIFILE_ARTIFACT | 13.157 | PASS | 12.419 | run_rc=0 stdout='267\n' |
| 391 | demos/js/268_build_cross_compile_wasm/main.sa | MULTIFILE_ARTIFACT | 12.102 | PASS | 10.824 | run_rc=0 stdout='268\n' |
| 392 | demos/js/269_build_cross_compile_windows/main.sa | MULTIFILE_ARTIFACT | 12.368 | PASS | 12.458 | run_rc=0 stdout='269\n' |
| 393 | demos/js/270_build_sysroot_custom/main.sa | MULTIFILE_ARTIFACT | 13.976 | PASS | 13.275 | run_rc=0 stdout='270\n' |
| 394 | demos/js/271_build_optimization_passes/main.sa | MULTIFILE_ARTIFACT | 11.001 | PASS | 11.295 | run_rc=0 stdout='271\n' |
| 395 | demos/js/272_build_sanitizer_flags/main.sa | MULTIFILE_ARTIFACT | 10.472 | PASS | 11.815 | run_rc=0 stdout='272\n' |
| 396 | demos/js/273_build_test_harness/main.sa | MULTIFILE_ARTIFACT | 13.513 | PASS | 12.823 | run_rc=0 stdout='273\n' |
| 397 | demos/js/274_build_benchmark_runner/main.sa | MULTIFILE_ARTIFACT | 12.755 | PASS | 12.158 | run_rc=0 stdout='274\n' |
| 398 | demos/js/275_build_doc_generator/main.sa | MULTIFILE_ARTIFACT | 12.860 | PASS | 13.472 | run_rc=0 stdout='275\n' |
| 399 | demos/js/276_build_incremental_caching/main.sa | MULTIFILE_ARTIFACT | 11.733 | PASS | 12.688 | run_rc=0 stdout='276\n' |
| 400 | demos/js/277_build_parallel_compilation/main.sa | MULTIFILE_ARTIFACT | 11.658 | PASS | 12.475 | run_rc=0 stdout='277\n' |
| 401 | demos/js/278_build_reproducible_builds/main.sa | MULTIFILE_ARTIFACT | 12.763 | PASS | 12.951 | run_rc=0 stdout='278\n' |
| 402 | demos/js/279_build_artifact_caching_remote/main.sa | MULTIFILE_ARTIFACT | 12.319 | PASS | 14.099 | run_rc=0 stdout='279\n' |
| 403 | demos/js/280_build_ci_cd_integration/main.sa | MULTIFILE_ARTIFACT | 14.207 | PASS | 13.343 | run_rc=0 stdout='280\n' |
| 404 | demos/js/281_ffi_link_system_libc/main.sa | MULTIFILE_ARTIFACT | 16.204 | PASS | 11.932 | run_rc=1 stdout='error\n' |
| 405 | demos/js/282_ffi_link_static_c_lib/main.sa | MULTIFILE_ARTIFACT | 14.642 | PASS | 12.383 | run_rc=1 stdout='error\n' |
| 406 | demos/js/283_ffi_link_dynamic_c_lib/main.sa | MULTIFILE_ARTIFACT | 13.759 | PASS | 12.865 | run_rc=1 stdout='error\n' |
| 407 | demos/js/284_ffi_pkg_config_integration/main.sa | MULTIFILE_ARTIFACT | 16.245 | PASS | 11.581 | run_rc=1 stdout='error\n' |
| 408 | demos/js/285_ffi_objective_c_framework/main.sa | MULTIFILE_ARTIFACT | 12.141 | PASS | 11.533 | run_rc=1 stdout='error\n' |
| 409 | demos/js/286_ffi_rust_staticlib_integration/main.sa | MULTIFILE_ARTIFACT | 10.682 | PASS | 12.371 | run_rc=1 stdout='error\n' |
| 410 | demos/js/287_ffi_zig_export_integration/main.sa | MULTIFILE_ARTIFACT | 13.034 | PASS | 12.387 | run_rc=0 stdout='287\n' |
| 411 | demos/js/288_ffi_cxx_name_mangling/main.sa | MULTIFILE_ARTIFACT | 12.220 | PASS | 12.190 | run_rc=1 stdout='error\n' |
| 412 | demos/js/289_ffi_opaque_handle_passing/main.sa | MULTIFILE_ARTIFACT | 15.515 | PASS | 13.976 | run_rc=1 stdout='error\n' |
| 413 | demos/js/290_ffi_callback_thunk/main.sa | MULTIFILE_ARTIFACT | 13.911 | PASS | 13.382 | run_rc=-11 stdout='' |
| 414 | demos/js/291_eco_wasm_host_imports/main.sa | MULTIFILE_ARTIFACT | 13.447 | PASS | 13.052 | run_rc=1 stdout='error\n' |
| 415 | demos/js/292_eco_wasm_memory_export/main.sa | MULTIFILE_ARTIFACT | 13.455 | PASS | 12.333 | run_rc=1 stdout='error\n' |
| 416 | demos/js/293_eco_embedded_no_os/main.sa | MULTIFILE_ARTIFACT | 15.509 | PASS | 12.233 | run_rc=1 stdout='error\n' |
| 417 | demos/js/294_eco_os_kernel_module/main.sa | MULTIFILE_ARTIFACT | 13.039 | PASS | 13.111 | run_rc=1 stdout='error\n' |
| 418 | demos/js/295_eco_bpf_ebpf_bytecode/main.sa | MULTIFILE_ARTIFACT | 11.477 | PASS | 12.477 | run_rc=1 stdout='error\n' |
| 419 | demos/js/296_eco_gpu_ptx_shader/main.sa | MULTIFILE_ARTIFACT | 14.498 | PASS | 12.116 | run_rc=1 stdout='error\n' |
| 420 | demos/js/297_eco_game_engine_ecs/main.sa | MULTIFILE_ARTIFACT | 10.543 | PASS | 13.898 | run_rc=1 stdout='error\n' |
| 421 | demos/js/298_eco_cryptography_simd/main.sa | MULTIFILE_ARTIFACT | 13.293 | PASS | 12.438 | run_rc=1 stdout='error\n' |
| 422 | demos/js/299_eco_language_server_protocol/main.sa | MULTIFILE_ARTIFACT | 12.760 | PASS | 12.115 | run_rc=1 stdout='error\n' |
| 423 | demos/js/300_eco_sa_lang_registry_publish/main.sa | MULTIFILE_ARTIFACT | 13.161 | PASS | 15.997 | run_rc=1 stdout='error\n' |
| 424 | demos/js/301_http_client_saasm/main.sa | STILL_HOST | 14.562 | STILL_HOST | 14.516 | sa_http_client_new,sa_http_client_req_new,sa_http_client_req_add_heade |
| 425 | demos/js/302_http_server_saasm/main.sa | STILL_HOST | 16.282 | STILL_HOST | 20.380 | sa_http_server_new,sa_http_server_start,sa_http_server_accept,sa_http_ |
| 426 | demos/js/335_ts_slice_inverted_bounds/main.sa | STILL_HOST | 22.555 | STILL_HOST | 12.704 | ts_str_slice |
| 427 | demos/js/476_const_float/consumer/float_consumer.sa | MULTIFILE_ARTIFACT | 11.894 | PASS | 12.143 | run_rc=0 stdout='476\n' |
| 428 | demos/js/476_const_float/main.sa | MULTIFILE_ARTIFACT | 11.707 | PASS | 12.002 | run_rc=0 stdout='476\n' |
| 429 | demos/js/477_error_map_float/consumer/error_float_consumer.sa | MULTIFILE_ARTIFACT | 13.325 | PASS | 13.084 | run_rc=0 stdout='477\n' |
| 430 | demos/js/477_error_map_float/main.sa | MULTIFILE_ARTIFACT | 12.768 | PASS | 13.141 | run_rc=0 stdout='477\n' |
| 431 | demos/js/478_vtable_export_float/consumer/float_vtable_consumer.sa | MULTIFILE_ARTIFACT | 13.913 | PASS | 13.563 | run_rc=0 stdout='478\n' |
| 432 | demos/js/478_vtable_export_float/main.sa | MULTIFILE_ARTIFACT | 12.552 | PASS | 12.636 | run_rc=0 stdout='478\n' |
| 433 | demos/js/479_ownership_float/consumer/ownership_float_consumer.sa | MULTIFILE_ARTIFACT | 14.179 | PASS | 15.680 | run_rc=1 stdout='' |
| 434 | demos/js/479_ownership_float/main.sa | MULTIFILE_ARTIFACT | 12.872 | PASS | 12.783 | run_rc=1 stdout='' |
| 435 | demos/js/480_callback_reg_float/consumer/callback_float_consumer.sa | MULTIFILE_ARTIFACT | 11.716 | PASS | 12.062 | run_rc=0 stdout='480\n' |
| 436 | demos/js/480_callback_reg_float/main.sa | MULTIFILE_ARTIFACT | 12.994 | PASS | 16.067 | run_rc=0 stdout='480\n' |
| 437 | demos/js/481_opaque_float/consumer/opaque_float_consumer.sa | MULTIFILE_ARTIFACT | 12.447 | PASS | 14.462 | run_rc=-7 stdout='' |
| 438 | demos/js/481_opaque_float/main.sa | MULTIFILE_ARTIFACT | 14.914 | PASS | 13.830 | run_rc=-7 stdout='' |
| 439 | demos/js/482_const_f32_float/consumer/float32_consumer.sa | MULTIFILE_ARTIFACT | 13.106 | PASS | 13.925 | run_rc=0 stdout='482\n' |
| 440 | demos/js/482_const_f32_float/main.sa | MULTIFILE_ARTIFACT | 11.810 | PASS | 13.136 | run_rc=0 stdout='482\n' |
| 441 | demos/js/483_impl_arith_float/consumer/impl_arith_consumer.sa | MULTIFILE_ARTIFACT | 12.375 | PASS | 11.886 | run_rc=0 stdout='483\n' |
| 442 | demos/js/483_impl_arith_float/main.sa | MULTIFILE_ARTIFACT | 12.882 | PASS | 17.878 | run_rc=0 stdout='483\n' |
| 443 | demos/js/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | MULTIFILE_ARTIFACT | 16.926 | PASS | 13.268 | run_rc=0 stdout='484\n' |
| 444 | demos/js/484_error_fallback_float/main.sa | MULTIFILE_ARTIFACT | 14.930 | PASS | 12.584 | run_rc=0 stdout='484\n' |
| 445 | demos/js/485_vtable_param_float/consumer/param_vtable_consumer.sa | MULTIFILE_ARTIFACT | 12.791 | PASS | 15.363 | run_rc=0 stdout='485\n' |
| 446 | demos/js/485_vtable_param_float/main.sa | MULTIFILE_ARTIFACT | 13.026 | PASS | 12.758 | run_rc=0 stdout='485\n' |
| 447 | demos/js/486_diamond_shared_leaf/left/a.sa | MULTIFILE_ARTIFACT | 14.475 | PASS | 19.388 | run_rc=0 stdout='486\n' |
| 448 | demos/js/486_diamond_shared_leaf/main.sa | MULTIFILE_ARTIFACT | 12.752 | PASS | 13.905 | run_rc=0 stdout='486\n' |
| 449 | demos/js/486_diamond_shared_leaf/right/b.sa | MULTIFILE_ARTIFACT | 14.425 | PASS | 12.346 | run_rc=0 stdout='486\n' |
| 450 | demos/js/487_four_level_chain/l1/a.sa | MULTIFILE_ARTIFACT | 10.798 | PASS | 11.472 | run_rc=0 stdout='487\n' |
| 451 | demos/js/487_four_level_chain/l1/l2/b.sa | MULTIFILE_ARTIFACT | 11.680 | PASS | 11.572 | run_rc=0 stdout='487\n' |
| 452 | demos/js/487_four_level_chain/l1/l2/l3/c.sa | MULTIFILE_ARTIFACT | 11.258 | PASS | 11.560 | run_rc=0 stdout='487\n' |
| 453 | demos/js/487_four_level_chain/main.sa | MULTIFILE_ARTIFACT | 13.334 | PASS | 10.820 | run_rc=0 stdout='487\n' |
| 454 | demos/js/488_sibling_cross_import/east/alpha.sa | MULTIFILE_ARTIFACT | 11.825 | PASS | 11.665 | run_rc=0 stdout='488\n' |
| 455 | demos/js/488_sibling_cross_import/main.sa | MULTIFILE_ARTIFACT | 11.398 | PASS | 11.742 | run_rc=0 stdout='488\n' |
| 456 | demos/js/489_same_basename_isolation/main.sa | MULTIFILE_ARTIFACT | 11.776 | PASS | 14.110 | run_rc=0 stdout='489\n' |
| 457 | demos/js/490_barrel_three_leaves/main.sa | MULTIFILE_ARTIFACT | 12.489 | PASS | 11.347 | run_rc=0 stdout='490\n' |
| 458 | demos/js/490_barrel_three_leaves/parts/index.sa | MULTIFILE_ARTIFACT | 12.643 | PASS | 10.756 | run_rc=0 stdout='490\n' |
| 459 | demos/js/491_shared_layout_two_bridges/consumer/sum.sa | MULTIFILE_ARTIFACT | 11.855 | PASS | 12.220 | run_rc=-7 stdout='' |
| 460 | demos/js/491_shared_layout_two_bridges/main.sa | MULTIFILE_ARTIFACT | 12.401 | PASS | 14.396 | run_rc=-7 stdout='' |
| 461 | demos/js/492_stateful_shared_module/main.sa | MULTIFILE_ARTIFACT | 14.489 | PASS | 13.194 | run_rc=1 stdout='' |
| 462 | demos/js/493_float_deep_chain/f1/f2/mid.sa | MULTIFILE_ARTIFACT | 12.602 | PASS | 15.406 | run_rc=0 stdout='493\n' |
| 463 | demos/js/493_float_deep_chain/f1/top.sa | MULTIFILE_ARTIFACT | 12.958 | PASS | 12.419 | run_rc=0 stdout='493\n' |
| 464 | demos/js/493_float_deep_chain/main.sa | MULTIFILE_ARTIFACT | 11.919 | PASS | 11.890 | run_rc=0 stdout='493\n' |
| 465 | demos/js/494_versioned_float_iface/main.sa | MULTIFILE_ARTIFACT | 12.350 | PASS | 12.078 | run_rc=0 stdout='494\n' |
| 466 | demos/js/494_versioned_float_iface/versions/index.sa | MULTIFILE_ARTIFACT | 11.607 | PASS | 12.223 | run_rc=0 stdout='494\n' |
| 467 | demos/js/495_fanout_three_leaves/main.sa | MULTIFILE_ARTIFACT | 11.926 | PASS | 16.574 | run_rc=0 stdout='495\n' |
| 468 | demos/js/496_npm_os_totalmem/main.sa | STILL_HOST | 11.755 | STILL_HOST | 11.853 | npm_totalmem |
| 469 | demos/js/497_npm_os_parallelism/main.sa | STILL_HOST | 12.225 | STILL_HOST | 12.558 | npm_parallelism |
| 470 | demos/js/498_npm_path_isabs/main.sa | STILL_HOST | 13.465 | STILL_HOST | 11.823 | npm_isabs |
| 471 | demos/js/499_npm_util_isequal/main.sa | STILL_HOST | 12.121 | STILL_HOST | 11.285 | npm_iseq |
| 472 | demos/js/500_npm_ns_isabs/main.sa | STILL_HOST | 11.746 | STILL_HOST | 12.534 | npm_ns_isabs |
| 473 | demos/js/501_npm_ns_isequal/main.sa | STILL_HOST | 12.070 | STILL_HOST | 13.534 | npm_ns_iseq |
| 474 | demos/js/512_chain3_int/b/mid.sa | MULTIFILE_ARTIFACT | 12.215 | PASS | 13.397 | run_rc=0 stdout='512\n' |
| 475 | demos/js/512_chain3_int/c/top.sa | MULTIFILE_ARTIFACT | 12.754 | PASS | 11.965 | run_rc=0 stdout='512\n' |
| 476 | demos/js/512_chain3_int/main.sa | MULTIFILE_ARTIFACT | 14.180 | PASS | 12.705 | run_rc=0 stdout='512\n' |
| 477 | demos/js/513_diamond_fallible/left/a.sa | MULTIFILE_ARTIFACT | 13.372 | PASS | 12.133 | run_rc=0 stdout='513\n' |
| 478 | demos/js/513_diamond_fallible/main.sa | MULTIFILE_ARTIFACT | 14.268 | PASS | 13.514 | run_rc=0 stdout='513\n' |
| 479 | demos/js/513_diamond_fallible/right/b.sa | MULTIFILE_ARTIFACT | 16.413 | PASS | 12.428 | run_rc=0 stdout='513\n' |
| 480 | demos/js/514_barrel_fallible/main.sa | MULTIFILE_ARTIFACT | 11.481 | PASS | 11.561 | run_rc=0 stdout='514\n' |
| 481 | demos/js/514_barrel_fallible/parts/index.sa | MULTIFILE_ARTIFACT | 12.357 | PASS | 11.883 | run_rc=0 stdout='514\n' |
| 482 | demos/js/515_branchy_fallible/main.sa | MULTIFILE_ARTIFACT | 11.198 | PASS | 13.299 | run_rc=0 stdout='515\n' |
| 483 | demos/js/515_branchy_fallible/picker/pick.sa | MULTIFILE_ARTIFACT | 11.757 | PASS | 12.786 | run_rc=0 stdout='515\n' |
| 484 | demos/js/516_loop_fallible/main.sa | MULTIFILE_ARTIFACT | 12.127 | PASS | 13.644 | run_rc=0 stdout='516\n' |
| 485 | demos/js/517_code_map/consumer/consume.sa | MULTIFILE_ARTIFACT | 12.379 | PASS | 12.389 | run_rc=0 stdout='517\n' |
| 486 | demos/js/517_code_map/main.sa | MULTIFILE_ARTIFACT | 12.863 | PASS | 15.834 | run_rc=0 stdout='517\n' |
| 487 | demos/js/518_nested3_fallible/l1/l2/mid.sa | MULTIFILE_ARTIFACT | 11.287 | PASS | 11.678 | run_rc=0 stdout='518\n' |
| 488 | demos/js/518_nested3_fallible/l1/top.sa | MULTIFILE_ARTIFACT | 11.415 | PASS | 13.196 | run_rc=0 stdout='518\n' |
| 489 | demos/js/518_nested3_fallible/main.sa | MULTIFILE_ARTIFACT | 13.949 | PASS | 11.357 | run_rc=0 stdout='518\n' |
| 490 | demos/js/519_vtable_fallible_split/consumer/consume.sa | MULTIFILE_ARTIFACT | 11.336 | PASS | 11.902 | run_rc=0 stdout='519\n' |
| 491 | demos/js/519_vtable_fallible_split/main.sa | MULTIFILE_ARTIFACT | 11.989 | PASS | 13.435 | run_rc=0 stdout='519\n' |
| 492 | demos/js/520_mem_fallible_split/consumer/reader.sa | MULTIFILE_ARTIFACT | 21.558 | PASS | 11.963 | run_rc=1 stdout='' |
| 493 | demos/js/520_mem_fallible_split/main.sa | MULTIFILE_ARTIFACT | 13.676 | PASS | 12.523 | run_rc=1 stdout='' |
| 494 | demos/js/521_callback_fallible_split/consumer/invoke.sa | MULTIFILE_ARTIFACT | 11.676 | PASS | 11.518 | run_rc=0 stdout='521\n' |
| 495 | demos/js/521_callback_fallible_split/main.sa | MULTIFILE_ARTIFACT | 14.775 | PASS | 12.861 | run_rc=0 stdout='521\n' |
| 496 | demos/js/962_vec_mem_free/main.sa | STILL_HOST | 15.065 | STILL_HOST | 13.568 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free |
| 497 | demos/js/963_stringbuf_mem_free/main.sa | STILL_HOST | 17.473 | STILL_HOST | 13.673 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free |
| 498 | demos/js/964_growvec_mem_free/main.sa | STILL_HOST | 84.245 | STILL_HOST | 77.173 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,_Un |
| 499 | demos/js/965_task_spawn_join/main.sa | STILL_HOST | 17.371 | STILL_HOST | 14.241 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 500 | demos/js/966_chan_rendezvous/main.sa | STILL_HOST | 11.817 | STILL_HOST | 17.824 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 501 | demos/js/967_chan_select_ready/main.sa | STILL_HOST | 12.461 | STILL_HOST | 12.010 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 502 | demos/js/968_chan_select_block/main.sa | STILL_HOST | 13.514 | STILL_HOST | 13.736 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 503 | demos/js/969_task_sleep_order/main.sa | STILL_HOST | 13.146 | STILL_HOST | 13.944 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 504 | demos/js/970_sync_mutex_contention/main.sa | STILL_HOST | 13.739 | STILL_HOST | 13.833 | sa_sync_mutex_lock,sa_task_sleep_ms,sa_sync_mutex_unlock,sa_fmt_u64,sa |
| 505 | demos/js/971_sync_waitgroup/main.sa | STILL_HOST | 13.129 | STILL_HOST | 14.366 | sa_sync_waitgroup_done,sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len |
| 506 | demos/js/972_coop_track/main.sa | STILL_HOST | 13.304 | STILL_HOST | 12.958 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 507 | demos/js/973_math_surface/main.sa | STILL_HOST | 14.182 | STILL_HOST | 16.419 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 508 | demos/js/974_sab_call_dest/main.sa | STILL_HOST | 12.128 | STILL_HOST | 11.226 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 509 | demos/js/975_sab_extern_outparam/main.sa | STILL_HOST | 13.299 | STILL_HOST | 12.633 | sa_global_u64_add,sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_f |
| 510 | demos/js/support_mpsc_probe/main.sa | STILL_HOST | 17.637 | STILL_HOST | 12.872 | chan |
| 511 | demos/rosetta/181_file_descriptor_raii/main.sa | STILL_HOST | 12.594 | STILL_HOST | 12.418 | fd_open,fd_read,fd_close |
| 512 | demos/rosetta/182_mmap_memory_mapping/main.sa | STILL_HOST | 71.868 | STILL_HOST | 83.140 | fd_open,fd_close,_Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNA |
| 513 | demos/rosetta/183_signal_handling_setup/main.sa | STILL_HOST | 97.690 | STILL_HOST | 74.141 | _Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC |
| 514 | demos/rosetta/184_pthread_spawn_join/main.sa | STILL_HOST | 14.604 | STILL_HOST | 13.697 | pthread_spawn,sa_pthread_join,pthread_drop |
| 515 | demos/rosetta/185_dynamic_lib_dlopen/main.sa | STILL_HOST | 81.023 | STILL_HOST | 79.211 | _Unwind_Resume,__gcc_personality_v0,_init,_fini,_DYNAMIC |
| 516 | demos/rosetta/186_sqlite_c_api_binding/main.sa | STILL_HOST | 12.869 | STILL_HOST | 12.681 | sqlite3_prepare,sqlite3_step,sqlite3_finalize |
| 517 | demos/rosetta/201_pkg_manifest_basic/main.sa | MULTIFILE_ARTIFACT | 12.571 | PASS | 17.829 | run_rc=0 stdout='201\n' |
| 518 | demos/rosetta/201_pkg_manifest_basic/pkg/manifest.sa | MULTIFILE_ARTIFACT | 12.586 | PASS | 11.877 | run_rc=0 stdout='201\n' |
| 519 | demos/rosetta/201_pkg_manifest_basic/src/entry.sa | MULTIFILE_ARTIFACT | 11.204 | PASS | 11.848 | run_rc=0 stdout='201\n' |
| 520 | demos/rosetta/202_pkg_dependencies_local/main.sa | MULTIFILE_ARTIFACT | 13.174 | PASS | 12.837 | run_rc=0 stdout='202\n' |
| 521 | demos/rosetta/202_pkg_dependencies_local/src/lib.sa | MULTIFILE_ARTIFACT | 12.542 | PASS | 14.644 | run_rc=0 stdout='202\n' |
| 522 | demos/rosetta/203_pkg_dependencies_git/main.sa | MULTIFILE_ARTIFACT | 16.222 | PASS | 13.619 | run_rc=0 stdout='203\n' |
| 523 | demos/rosetta/203_pkg_dependencies_git/src/lib.sa | MULTIFILE_ARTIFACT | 13.488 | PASS | 12.934 | run_rc=0 stdout='203\n' |
| 524 | demos/rosetta/204_pkg_dependencies_registry/main.sa | MULTIFILE_ARTIFACT | 16.736 | PASS | 13.982 | run_rc=0 stdout='204\n' |
| 525 | demos/rosetta/204_pkg_dependencies_registry/src/lib.sa | MULTIFILE_ARTIFACT | 13.628 | PASS | 11.662 | run_rc=0 stdout='204\n' |
| 526 | demos/rosetta/205_pkg_cyclic_dependency_reject/main.sa | MULTIFILE_ARTIFACT | 12.056 | PASS | 13.217 | run_rc=205 stdout='' |
| 527 | demos/rosetta/206_pkg_version_resolution/main.sa | MULTIFILE_ARTIFACT | 12.834 | PASS | 11.502 | run_rc=0 stdout='206\n' |
| 528 | demos/rosetta/206_pkg_version_resolution/resolver/index.sa | MULTIFILE_ARTIFACT | 14.129 | PASS | 12.567 | run_rc=0 stdout='206\n' |
| 529 | demos/rosetta/206_pkg_version_resolution/versions/v1_2_3/index.sa | MULTIFILE_ARTIFACT | 14.947 | PASS | 12.318 | run_rc=0 stdout='206\n' |
| 530 | demos/rosetta/206_pkg_version_resolution/versions/v1_4_0/index.sa | MULTIFILE_ARTIFACT | 12.284 | PASS | 12.416 | run_rc=0 stdout='206\n' |
| 531 | demos/rosetta/207_pkg_multiple_versions_conflict/main.sa | SOURCE_DUP_DEF | 14.172 | SOURCE_DUP_DEF | 6.308 | duplicate source symbol: dep_value |
| 532 | demos/rosetta/207_pkg_multiple_versions_conflict/packages/v1_0_0/index.sa | MULTIFILE_ARTIFACT | 13.040 | PASS | 14.426 | run_rc=0 stdout='' |
| 533 | demos/rosetta/207_pkg_multiple_versions_conflict/packages/v2_0_0/index.sa | MULTIFILE_ARTIFACT | 18.848 | PASS | 13.983 | run_rc=0 stdout='' |
| 534 | demos/rosetta/207_pkg_multiple_versions_conflict/resolver/index.sa | SOURCE_DUP_DEF | 15.174 | SOURCE_DUP_DEF | 6.156 | duplicate source symbol: dep_value |
| 535 | demos/rosetta/208_pkg_dev_dependencies/dev/tests/index.sa | MULTIFILE_ARTIFACT | 13.263 | PASS | 12.645 | run_rc=0 stdout='208\n' |
| 536 | demos/rosetta/208_pkg_dev_dependencies/main.sa | MULTIFILE_ARTIFACT | 12.661 | PASS | 17.563 | run_rc=0 stdout='208\n' |
| 537 | demos/rosetta/208_pkg_dev_dependencies/src/index.sa | MULTIFILE_ARTIFACT | 13.579 | PASS | 13.904 | run_rc=0 stdout='208\n' |
| 538 | demos/rosetta/209_pkg_build_dependencies/main.sa | MULTIFILE_ARTIFACT | 14.081 | PASS | 11.327 | run_rc=0 stdout='209\n' |
| 539 | demos/rosetta/209_pkg_build_dependencies/src/index.sa | MULTIFILE_ARTIFACT | 12.205 | PASS | 12.130 | run_rc=0 stdout='209\n' |
| 540 | demos/rosetta/210_pkg_workspace_root/main.sa | MULTIFILE_ARTIFACT | 13.447 | PASS | 15.601 | run_rc=0 stdout='210\n' |
| 541 | demos/rosetta/210_pkg_workspace_root/workspace/index.sa | MULTIFILE_ARTIFACT | 12.666 | PASS | 16.760 | run_rc=0 stdout='210\n' |
| 542 | demos/rosetta/210_pkg_workspace_root/workspace/members/alpha/index.sa | MULTIFILE_ARTIFACT | 12.023 | PASS | 11.496 | run_rc=0 stdout='210\n' |
| 543 | demos/rosetta/210_pkg_workspace_root/workspace/members/beta/index.sa | MULTIFILE_ARTIFACT | 13.886 | PASS | 13.041 | run_rc=0 stdout='210\n' |
| 544 | demos/rosetta/211_pkg_workspace_inheritance/main.sa | MULTIFILE_ARTIFACT | 11.872 | PASS | 13.021 | run_rc=0 stdout='211\n' |
| 545 | demos/rosetta/211_pkg_workspace_inheritance/workspace/index.sa | MULTIFILE_ARTIFACT | 12.483 | PASS | 11.898 | run_rc=0 stdout='211\n' |
| 546 | demos/rosetta/211_pkg_workspace_inheritance/workspace/members/app/index.sa | MULTIFILE_ARTIFACT | 13.566 | PASS | 11.184 | run_rc=0 stdout='211\n' |
| 547 | demos/rosetta/211_pkg_workspace_inheritance/workspace/members/tool/index.sa | MULTIFILE_ARTIFACT | 14.239 | PASS | 12.510 | run_rc=0 stdout='211\n' |
| 548 | demos/rosetta/212_pkg_feature_flags/main.sa | MULTIFILE_ARTIFACT | 12.169 | PASS | 14.555 | run_rc=0 stdout='212\n' |
| 549 | demos/rosetta/212_pkg_feature_flags/src/flags/index.sa | MULTIFILE_ARTIFACT | 12.826 | PASS | 13.115 | run_rc=0 stdout='212\n' |
| 550 | demos/rosetta/212_pkg_feature_flags/src/index.sa | MULTIFILE_ARTIFACT | 17.147 | PASS | 12.700 | run_rc=0 stdout='212\n' |
| 551 | demos/rosetta/213_pkg_default_features/main.sa | MULTIFILE_ARTIFACT | 15.199 | PASS | 12.420 | run_rc=0 stdout='213\n' |
| 552 | demos/rosetta/213_pkg_default_features/src/defaults/index.sa | MULTIFILE_ARTIFACT | 12.304 | PASS | 14.526 | run_rc=0 stdout='213\n' |
| 553 | demos/rosetta/213_pkg_default_features/src/index.sa | MULTIFILE_ARTIFACT | 12.448 | PASS | 14.118 | run_rc=0 stdout='213\n' |
| 554 | demos/rosetta/214_pkg_target_specific_deps/main.sa | MULTIFILE_ARTIFACT | 12.640 | PASS | 11.502 | run_rc=0 stdout='214\n' |
| 555 | demos/rosetta/214_pkg_target_specific_deps/src/index.sa | MULTIFILE_ARTIFACT | 12.065 | PASS | 11.634 | run_rc=0 stdout='214\n' |
| 556 | demos/rosetta/214_pkg_target_specific_deps/src/targets/helpers/index.sa | MULTIFILE_ARTIFACT | 13.712 | PASS | 12.507 | run_rc=0 stdout='214\n' |
| 557 | demos/rosetta/214_pkg_target_specific_deps/src/targets/index.sa | MULTIFILE_ARTIFACT | 13.084 | PASS | 12.695 | run_rc=0 stdout='214\n' |
| 558 | demos/rosetta/215_pkg_patch_override/main.sa | MULTIFILE_ARTIFACT | 11.885 | PASS | 12.387 | run_rc=0 stdout='215\n' |
| 559 | demos/rosetta/215_pkg_patch_override/src/index.sa | MULTIFILE_ARTIFACT | 11.663 | PASS | 15.476 | run_rc=0 stdout='215\n' |
| 560 | demos/rosetta/215_pkg_patch_override/src/patches/helpers/index.sa | MULTIFILE_ARTIFACT | 16.760 | PASS | 12.494 | run_rc=0 stdout='215\n' |
| 561 | demos/rosetta/215_pkg_patch_override/src/patches/helpers/override.sa | MULTIFILE_ARTIFACT | 13.347 | PASS | 14.438 | run_rc=0 stdout='215\n' |
| 562 | demos/rosetta/215_pkg_patch_override/src/patches/index.sa | MULTIFILE_ARTIFACT | 13.452 | PASS | 11.772 | run_rc=0 stdout='215\n' |
| 563 | demos/rosetta/216_pkg_profile_release/main.sa | MULTIFILE_ARTIFACT | 17.115 | PASS | 15.343 | run_rc=0 stdout='216\n' |
| 564 | demos/rosetta/216_pkg_profile_release/src/index.sa | MULTIFILE_ARTIFACT | 14.787 | PASS | 14.430 | run_rc=0 stdout='216\n' |
| 565 | demos/rosetta/216_pkg_profile_release/src/profiles/release/index.sa | MULTIFILE_ARTIFACT | 12.910 | PASS | 15.002 | run_rc=0 stdout='216\n' |
| 566 | demos/rosetta/217_pkg_profile_debug/main.sa | MULTIFILE_ARTIFACT | 11.553 | PASS | 11.804 | run_rc=0 stdout='217\n' |
| 567 | demos/rosetta/217_pkg_profile_debug/src/index.sa | MULTIFILE_ARTIFACT | 12.217 | PASS | 11.738 | run_rc=0 stdout='217\n' |
| 568 | demos/rosetta/217_pkg_profile_debug/src/profiles/debug/index.sa | MULTIFILE_ARTIFACT | 11.368 | PASS | 13.502 | run_rc=0 stdout='217\n' |
| 569 | demos/rosetta/218_pkg_metadata_custom/main.sa | MULTIFILE_ARTIFACT | 13.727 | PASS | 11.476 | run_rc=0 stdout='218\n' |
| 570 | demos/rosetta/218_pkg_metadata_custom/src/index.sa | MULTIFILE_ARTIFACT | 14.420 | PASS | 11.566 | run_rc=0 stdout='218\n' |
| 571 | demos/rosetta/218_pkg_metadata_custom/src/metadata/index.sa | MULTIFILE_ARTIFACT | 11.733 | PASS | 11.687 | run_rc=0 stdout='218\n' |
| 572 | demos/rosetta/219_pkg_bin_multiple/bin/alpha/index.sa | MULTIFILE_ARTIFACT | 11.612 | PASS | 12.331 | run_rc=0 stdout='219\n' |
| 573 | demos/rosetta/219_pkg_bin_multiple/bin/beta/index.sa | MULTIFILE_ARTIFACT | 13.489 | PASS | 12.012 | run_rc=0 stdout='219\n' |
| 574 | demos/rosetta/219_pkg_bin_multiple/bin/index.sa | MULTIFILE_ARTIFACT | 12.270 | PASS | 12.121 | run_rc=0 stdout='219\n' |
| 575 | demos/rosetta/219_pkg_bin_multiple/main.sa | MULTIFILE_ARTIFACT | 13.621 | PASS | 12.008 | run_rc=0 stdout='219\n' |
| 576 | demos/rosetta/220_pkg_lib_dynamic/host/index.sa | MULTIFILE_ARTIFACT | 12.360 | PASS | 14.676 | run_rc=0 stdout='220\n' |
| 577 | demos/rosetta/220_pkg_lib_dynamic/lib/index.sa | MULTIFILE_ARTIFACT | 13.014 | PASS | 12.160 | run_rc=0 stdout='220\n' |
| 578 | demos/rosetta/220_pkg_lib_dynamic/main.sa | MULTIFILE_ARTIFACT | 11.928 | PASS | 14.187 | run_rc=0 stdout='220\n' |
| 579 | demos/rosetta/221_mod_relative_import/chain/step.sa | MULTIFILE_ARTIFACT | 11.634 | PASS | 12.566 | run_rc=0 stdout='221\n' |
| 580 | demos/rosetta/221_mod_relative_import/helper.sa | MULTIFILE_ARTIFACT | 15.893 | PASS | 14.867 | run_rc=0 stdout='221\n' |
| 581 | demos/rosetta/221_mod_relative_import/main.sa | MULTIFILE_ARTIFACT | 13.591 | PASS | 13.108 | run_rc=0 stdout='221\n' |
| 582 | demos/rosetta/222_mod_absolute_import/main.sa | MULTIFILE_ARTIFACT | 12.416 | PASS | 15.202 | run_rc=0 stdout='222\n' |
| 583 | demos/rosetta/222_mod_absolute_import/shared/root/codec/index.sa | MULTIFILE_ARTIFACT | 13.258 | PASS | 14.577 | run_rc=0 stdout='222\n' |
| 584 | demos/rosetta/222_mod_absolute_import/shared/root/index.sa | MULTIFILE_ARTIFACT | 16.322 | PASS | 13.452 | run_rc=0 stdout='222\n' |
| 585 | demos/rosetta/223_mod_visibility_private/internal/bridge.sa | MULTIFILE_ARTIFACT | 15.211 | PASS | 12.528 | run_rc=0 stdout='223\n' |
| 586 | demos/rosetta/223_mod_visibility_private/main.sa | MULTIFILE_ARTIFACT | 13.991 | PASS | 20.652 | run_rc=0 stdout='223\n' |
| 587 | demos/rosetta/223_mod_visibility_private/public/index.sa | MULTIFILE_ARTIFACT | 13.313 | PASS | 13.859 | run_rc=0 stdout='223\n' |
| 588 | demos/rosetta/224_mod_reexport_pub_use/bridge/deep/value.sa | MULTIFILE_ARTIFACT | 11.130 | PASS | 13.567 | run_rc=0 stdout='224\n' |
| 589 | demos/rosetta/224_mod_reexport_pub_use/bridge/index.sa | MULTIFILE_ARTIFACT | 12.704 | PASS | 14.557 | run_rc=0 stdout='224\n' |
| 590 | demos/rosetta/224_mod_reexport_pub_use/main.sa | MULTIFILE_ARTIFACT | 12.067 | PASS | 12.182 | run_rc=0 stdout='224\n' |
| 591 | demos/rosetta/225_mod_namespace_prefix/main.sa | MULTIFILE_ARTIFACT | 12.592 | PASS | 12.923 | run_rc=0 stdout='225\n' |
| 592 | demos/rosetta/225_mod_namespace_prefix/ns/prefix/index.sa | MULTIFILE_ARTIFACT | 13.783 | PASS | 13.761 | run_rc=0 stdout='225\n' |
| 593 | demos/rosetta/226_mod_cyclic_import_detect/cycle/core/a.sa | MULTIFILE_ARTIFACT | 14.479 | PASS | 12.446 | run_rc=226 stdout='' |
| 594 | demos/rosetta/226_mod_cyclic_import_detect/cycle/core/b.sa | MULTIFILE_ARTIFACT | 13.014 | PASS | 12.544 | run_rc=226 stdout='' |
| 595 | demos/rosetta/226_mod_cyclic_import_detect/cycle/core/index.sa | MULTIFILE_ARTIFACT | 23.199 | PASS | 14.290 | run_rc=226 stdout='' |
| 596 | demos/rosetta/226_mod_cyclic_import_detect/cycle/index.sa | MULTIFILE_ARTIFACT | 14.826 | PASS | 13.551 | run_rc=226 stdout='' |
| 597 | demos/rosetta/226_mod_cyclic_import_detect/main.sa | MULTIFILE_ARTIFACT | 10.824 | PASS | 13.035 | run_rc=226 stdout='' |
| 598 | demos/rosetta/227_mod_shadowing_prevention/main.sa | MULTIFILE_ARTIFACT | 11.514 | PASS | 13.479 | run_rc=1 stdout='error\n' |
| 599 | demos/rosetta/227_mod_shadowing_prevention/shadow/left/index.sa | MULTIFILE_ARTIFACT | 12.713 | PASS | 12.668 | run_rc=1 stdout='error\n' |
| 600 | demos/rosetta/227_mod_shadowing_prevention/shadow/registry/index.sa | MULTIFILE_ARTIFACT | 12.809 | PASS | 11.905 | run_rc=1 stdout='error\n' |
| 601 | demos/rosetta/227_mod_shadowing_prevention/shadow/right/index.sa | MULTIFILE_ARTIFACT | 12.250 | PASS | 17.124 | run_rc=1 stdout='error\n' |
| 602 | demos/rosetta/228_mod_iface_separation/main.sa | MULTIFILE_ARTIFACT | 15.259 | PASS | 18.154 | run_rc=1 stdout='error\n' |
| 603 | demos/rosetta/229_mod_layout_injection/main.sa | MULTIFILE_ARTIFACT | 11.140 | PASS | 12.404 | run_rc=1 stdout='error\n' |
| 604 | demos/rosetta/230_mod_std_prelude/main.sa | MULTIFILE_ARTIFACT | 11.947 | PASS | 11.301 | run_rc=0 stdout='230\n' |
| 605 | demos/rosetta/230_mod_std_prelude/prelude/index.sa | MULTIFILE_ARTIFACT | 11.677 | PASS | 15.666 | run_rc=0 stdout='230\n' |
| 606 | demos/rosetta/231_mod_directory_module/main.sa | MULTIFILE_ARTIFACT | 12.864 | PASS | 16.173 | run_rc=0 stdout='231\n' |
| 607 | demos/rosetta/231_mod_directory_module/module/index.sa | MULTIFILE_ARTIFACT | 12.070 | PASS | 12.585 | run_rc=0 stdout='231\n' |
| 608 | demos/rosetta/231_mod_directory_module/module/tree/index.sa | MULTIFILE_ARTIFACT | 12.222 | PASS | 14.011 | run_rc=0 stdout='231\n' |
| 609 | demos/rosetta/232_mod_conditional_import/main.sa | MULTIFILE_ARTIFACT | 16.776 | PASS | 13.017 | run_rc=0 stdout='232\n' |
| 610 | demos/rosetta/232_mod_conditional_import/profiles/index.sa | MULTIFILE_ARTIFACT | 12.098 | PASS | 13.655 | run_rc=0 stdout='232\n' |
| 611 | demos/rosetta/232_mod_conditional_import/profiles/native/index.sa | MULTIFILE_ARTIFACT | 13.945 | PASS | 14.015 | run_rc=0 stdout='232\n' |
| 612 | demos/rosetta/232_mod_conditional_import/profiles/portable/index.sa | MULTIFILE_ARTIFACT | 14.313 | PASS | 11.557 | run_rc=0 stdout='232\n' |
| 613 | demos/rosetta/233_mod_alias_import/alias/deep/index.sa | MULTIFILE_ARTIFACT | 12.307 | PASS | 15.153 | run_rc=0 stdout='233\n' |
| 614 | demos/rosetta/233_mod_alias_import/alias/index.sa | MULTIFILE_ARTIFACT | 12.760 | PASS | 11.949 | run_rc=0 stdout='233\n' |
| 615 | demos/rosetta/233_mod_alias_import/main.sa | MULTIFILE_ARTIFACT | 12.939 | PASS | 14.924 | run_rc=0 stdout='233\n' |
| 616 | demos/rosetta/234_mod_unused_import_lint/lint/index.sa | MULTIFILE_ARTIFACT | 11.448 | PASS | 12.144 | run_rc=0 stdout='234\n' |
| 617 | demos/rosetta/234_mod_unused_import_lint/lint/unused/index.sa | MULTIFILE_ARTIFACT | 11.879 | PASS | 13.181 | run_rc=0 stdout='234\n' |
| 618 | demos/rosetta/234_mod_unused_import_lint/lint/used/index.sa | MULTIFILE_ARTIFACT | 14.457 | PASS | 13.263 | run_rc=0 stdout='234\n' |
| 619 | demos/rosetta/234_mod_unused_import_lint/main.sa | MULTIFILE_ARTIFACT | 13.523 | PASS | 14.791 | run_rc=0 stdout='234\n' |
| 620 | demos/rosetta/235_mod_transitive_dependency/dep/index.sa | MULTIFILE_ARTIFACT | 12.783 | PASS | 13.062 | run_rc=0 stdout='235\n' |
| 621 | demos/rosetta/235_mod_transitive_dependency/dep/mid.sa | MULTIFILE_ARTIFACT | 11.966 | PASS | 12.714 | run_rc=0 stdout='235\n' |
| 622 | demos/rosetta/235_mod_transitive_dependency/main.sa | MULTIFILE_ARTIFACT | 14.815 | PASS | 12.381 | run_rc=0 stdout='235\n' |
| 623 | demos/rosetta/235_mod_transitive_dependency/mid.sa | MULTIFILE_ARTIFACT | 11.869 | PASS | 13.378 | run_rc=0 stdout='235\n' |
| 624 | demos/rosetta/236_mod_extern_block_grouping/ffi/group/bridge.sa | MULTIFILE_ARTIFACT | 12.498 | PASS | 13.283 | run_rc=1 stdout='error\n' |
| 625 | demos/rosetta/236_mod_extern_block_grouping/ffi/group/index.sa | MULTIFILE_ARTIFACT | 14.477 | PASS | 16.229 | run_rc=1 stdout='error\n' |
| 626 | demos/rosetta/236_mod_extern_block_grouping/main.sa | MULTIFILE_ARTIFACT | 12.878 | PASS | 12.655 | run_rc=1 stdout='error\n' |
| 627 | demos/rosetta/237_mod_inline_submodule/main.sa | MULTIFILE_ARTIFACT | 16.907 | PASS | 12.270 | run_rc=0 stdout='237\n' |
| 628 | demos/rosetta/237_mod_inline_submodule/submodule/index.sa | MULTIFILE_ARTIFACT | 12.664 | PASS | 11.590 | run_rc=0 stdout='237\n' |
| 629 | demos/rosetta/237_mod_inline_submodule/submodule/inline/index.sa | MULTIFILE_ARTIFACT | 12.074 | PASS | 12.593 | run_rc=0 stdout='237\n' |
| 630 | demos/rosetta/238_mod_path_resolution_order/main.sa | MULTIFILE_ARTIFACT | 12.862 | PASS | 11.337 | run_rc=0 stdout='238\n' |
| 631 | demos/rosetta/238_mod_path_resolution_order/paths/first/index.sa | MULTIFILE_ARTIFACT | 12.380 | PASS | 13.348 | run_rc=0 stdout='238\n' |
| 632 | demos/rosetta/238_mod_path_resolution_order/paths/index.sa | MULTIFILE_ARTIFACT | 11.939 | PASS | 12.317 | run_rc=0 stdout='238\n' |
| 633 | demos/rosetta/238_mod_path_resolution_order/paths/second/index.sa | MULTIFILE_ARTIFACT | 12.349 | PASS | 11.738 | run_rc=0 stdout='238\n' |
| 634 | demos/rosetta/239_mod_version_suffix_isolation/main.sa | MULTIFILE_ARTIFACT | 14.634 | PASS | 13.244 | run_rc=0 stdout='239\n' |
| 635 | demos/rosetta/239_mod_version_suffix_isolation/versions/index.sa | MULTIFILE_ARTIFACT | 12.193 | PASS | 20.352 | run_rc=0 stdout='239\n' |
| 636 | demos/rosetta/239_mod_version_suffix_isolation/versions/v1/index.sa | MULTIFILE_ARTIFACT | 12.350 | PASS | 14.130 | run_rc=0 stdout='239\n' |
| 637 | demos/rosetta/239_mod_version_suffix_isolation/versions/v2/index.sa | MULTIFILE_ARTIFACT | 10.207 | PASS | 11.698 | run_rc=0 stdout='239\n' |
| 638 | demos/rosetta/240_mod_entry_point_override/entry/default/index.sa | MULTIFILE_ARTIFACT | 11.453 | PASS | 14.572 | run_rc=0 stdout='240\n' |
| 639 | demos/rosetta/240_mod_entry_point_override/entry/index.sa | MULTIFILE_ARTIFACT | 11.764 | PASS | 15.944 | run_rc=0 stdout='240\n' |
| 640 | demos/rosetta/240_mod_entry_point_override/entry/override/index.sa | MULTIFILE_ARTIFACT | 12.923 | PASS | 12.000 | run_rc=0 stdout='240\n' |
| 641 | demos/rosetta/240_mod_entry_point_override/main.sa | MULTIFILE_ARTIFACT | 14.804 | PASS | 13.013 | run_rc=0 stdout='240\n' |
| 642 | demos/rosetta/241_contract_layout_stability/consumer/point_consumer.sa | MULTIFILE_ARTIFACT | 11.162 | PASS | 11.698 | run_rc=1 stdout='error\n' |
| 643 | demos/rosetta/241_contract_layout_stability/main.sa | MULTIFILE_ARTIFACT | 10.881 | PASS | 12.821 | run_rc=1 stdout='error\n' |
| 644 | demos/rosetta/242_contract_opaque_struct/consumer/opaque_consumer.sa | MULTIFILE_ARTIFACT | 14.379 | PASS | 12.088 | run_rc=-11 stdout='' |
| 645 | demos/rosetta/242_contract_opaque_struct/main.sa | MULTIFILE_ARTIFACT | 13.408 | PASS | 11.726 | run_rc=-11 stdout='' |
| 646 | demos/rosetta/243_contract_sig_mismatch_link/consumer/broken_consumer.sa | MULTIFILE_ARTIFACT | 10.293 | PASS | 11.331 | run_rc=0 stdout='243\n' |
| 647 | demos/rosetta/243_contract_sig_mismatch_link/main.sa | MULTIFILE_ARTIFACT | 10.052 | PASS | 15.677 | run_rc=0 stdout='243\n' |
| 648 | demos/rosetta/244_contract_vtable_export/consumer/vtable_consumer.sa | MULTIFILE_ARTIFACT | 10.805 | PASS | 17.527 | run_rc=-11 stdout='' |
| 649 | demos/rosetta/244_contract_vtable_export/main.sa | MULTIFILE_ARTIFACT | 11.880 | PASS | 12.751 | run_rc=-4 stdout='' |
| 650 | demos/rosetta/245_contract_generic_monomorph_share/consumer/generic_consumer.sa | MULTIFILE_ARTIFACT | 12.879 | PASS | 11.981 | run_rc=0 stdout='245\n' |
| 651 | demos/rosetta/245_contract_generic_monomorph_share/main.sa | MULTIFILE_ARTIFACT | 11.289 | PASS | 15.183 | run_rc=0 stdout='245\n' |
| 652 | demos/rosetta/246_contract_semver_minor_update/consumer/minor_consumer.sa | MULTIFILE_ARTIFACT | 11.636 | PASS | 12.121 | run_rc=0 stdout='246\n' |
| 653 | demos/rosetta/246_contract_semver_minor_update/main.sa | MULTIFILE_ARTIFACT | 13.720 | PASS | 13.034 | run_rc=0 stdout='246\n' |
| 654 | demos/rosetta/247_contract_semver_major_break/consumer/major_consumer.sa | MULTIFILE_ARTIFACT | 10.891 | PASS | 13.644 | run_rc=0 stdout='247\n' |
| 655 | demos/rosetta/247_contract_semver_major_break/main.sa | MULTIFILE_ARTIFACT | 13.649 | PASS | 12.012 | run_rc=0 stdout='247\n' |
| 656 | demos/rosetta/248_contract_ffi_boundary_trust/consumer/boundary_consumer.sa | MULTIFILE_ARTIFACT | 13.301 | PASS | 14.636 | run_rc=1 stdout='error\n' |
| 657 | demos/rosetta/248_contract_ffi_boundary_trust/main.sa | MULTIFILE_ARTIFACT | 12.968 | PASS | 12.128 | run_rc=1 stdout='error\n' |
| 658 | demos/rosetta/249_contract_macro_export/consumer/macro_consumer.sa | MULTIFILE_ARTIFACT | 18.504 | PASS | 14.104 | run_rc=0 stdout='249\n' |
| 659 | demos/rosetta/249_contract_macro_export/main.sa | MULTIFILE_ARTIFACT | 12.584 | PASS | 12.145 | run_rc=0 stdout='249\n' |
| 660 | demos/rosetta/250_contract_const_export/consumer/const_consumer.sa | MULTIFILE_ARTIFACT | 11.961 | PASS | 12.469 | run_rc=0 stdout='250\n' |
| 661 | demos/rosetta/250_contract_const_export/main.sa | MULTIFILE_ARTIFACT | 13.373 | PASS | 14.821 | run_rc=0 stdout='250\n' |
| 662 | demos/rosetta/251_contract_resource_ownership/consumer/ownership_consumer.sa | MULTIFILE_ARTIFACT | 11.841 | PASS | 17.934 | run_rc=1 stdout='error\n' |
| 663 | demos/rosetta/251_contract_resource_ownership/main.sa | MULTIFILE_ARTIFACT | 10.920 | PASS | 17.306 | run_rc=1 stdout='error\n' |
| 664 | demos/rosetta/252_contract_error_code_mapping/consumer/error_consumer.sa | MULTIFILE_ARTIFACT | 11.789 | PASS | 11.195 | run_rc=0 stdout='252\n' |
| 665 | demos/rosetta/252_contract_error_code_mapping/main.sa | MULTIFILE_ARTIFACT | 12.447 | PASS | 12.053 | run_rc=0 stdout='252\n' |
| 666 | demos/rosetta/253_contract_callback_registration/consumer/callback_consumer.sa | MULTIFILE_ARTIFACT | 11.356 | PASS | 11.585 | run_rc=-11 stdout='' |
| 667 | demos/rosetta/253_contract_callback_registration/main.sa | MULTIFILE_ARTIFACT | 13.839 | PASS | 20.108 | run_rc=-4 stdout='' |
| 668 | demos/rosetta/254_contract_plugin_system/consumer/plugin_consumer.sa | MULTIFILE_ARTIFACT | 12.409 | PASS | 12.263 | run_rc=0 stdout='254\n' |
| 669 | demos/rosetta/254_contract_plugin_system/main.sa | MULTIFILE_ARTIFACT | 16.461 | PASS | 13.061 | run_rc=0 stdout='254\n' |
| 670 | demos/rosetta/255_contract_memory_allocator_swap/consumer/allocator_consumer.sa | MULTIFILE_ARTIFACT | 16.360 | PASS | 12.036 | run_rc=1 stdout='error\n' |
| 671 | demos/rosetta/255_contract_memory_allocator_swap/main.sa | MULTIFILE_ARTIFACT | 11.713 | PASS | 12.345 | run_rc=1 stdout='error\n' |
| 672 | demos/rosetta/256_contract_panic_handler_propagate/consumer/panic_consumer.sa | MULTIFILE_ARTIFACT | 11.743 | PASS | 12.676 | run_rc=0 stdout='256\n' |
| 673 | demos/rosetta/256_contract_panic_handler_propagate/main.sa | MULTIFILE_ARTIFACT | 12.403 | PASS | 12.465 | run_rc=0 stdout='256\n' |
| 674 | demos/rosetta/257_contract_log_facade/consumer/log_consumer.sa | MULTIFILE_ARTIFACT | 11.560 | PASS | 12.018 | run_rc=0 stdout='257\n' |
| 675 | demos/rosetta/257_contract_log_facade/main.sa | MULTIFILE_ARTIFACT | 16.935 | PASS | 12.727 | run_rc=0 stdout='257\n' |
| 676 | demos/rosetta/258_contract_thread_local_isolation/consumer/tls_consumer.sa | MULTIFILE_ARTIFACT | 11.844 | PASS | 11.600 | run_rc=1 stdout='error\n' |
| 677 | demos/rosetta/258_contract_thread_local_isolation/main.sa | MULTIFILE_ARTIFACT | 12.268 | PASS | 11.244 | run_rc=1 stdout='error\n' |
| 678 | demos/rosetta/259_contract_static_init_order/consumer/init_consumer.sa | MULTIFILE_ARTIFACT | 13.065 | PASS | 14.109 | run_rc=0 stdout='259\n' |
| 679 | demos/rosetta/259_contract_static_init_order/main.sa | MULTIFILE_ARTIFACT | 11.783 | PASS | 11.626 | run_rc=0 stdout='259\n' |
| 680 | demos/rosetta/260_contract_deprecated_warning/consumer/deprecated_consumer.sa | MULTIFILE_ARTIFACT | 14.027 | PASS | 11.810 | run_rc=0 stdout='260\n' |
| 681 | demos/rosetta/260_contract_deprecated_warning/main.sa | MULTIFILE_ARTIFACT | 12.485 | PASS | 16.828 | run_rc=0 stdout='260\n' |
| 682 | demos/rosetta/261_build_rs_codegen_saasm/main.sa | MULTIFILE_ARTIFACT | 13.156 | PASS | 11.243 | run_rc=0 stdout='261\n' |
| 683 | demos/rosetta/262_build_bindgen_c_header/main.sa | MULTIFILE_ARTIFACT | 14.167 | PASS | 15.013 | run_rc=0 stdout='262\n' |
| 684 | demos/rosetta/263_build_asset_bundling/main.sa | MULTIFILE_ARTIFACT | 15.246 | PASS | 15.551 | run_rc=0 stdout='263\n' |
| 685 | demos/rosetta/264_build_env_var_injection/main.sa | MULTIFILE_ARTIFACT | 15.495 | PASS | 14.438 | run_rc=0 stdout='264\n' |
| 686 | demos/rosetta/265_build_custom_linker_script/main.sa | MULTIFILE_ARTIFACT | 12.833 | PASS | 13.101 | run_rc=0 stdout='265\n' |
| 687 | demos/rosetta/266_build_pre_compile_hook/main.sa | MULTIFILE_ARTIFACT | 11.499 | PASS | 12.450 | run_rc=0 stdout='266\n' |
| 688 | demos/rosetta/267_build_post_compile_hook/main.sa | MULTIFILE_ARTIFACT | 14.785 | PASS | 12.564 | run_rc=0 stdout='267\n' |
| 689 | demos/rosetta/268_build_cross_compile_wasm/main.sa | MULTIFILE_ARTIFACT | 12.198 | PASS | 12.406 | run_rc=0 stdout='268\n' |
| 690 | demos/rosetta/269_build_cross_compile_windows/main.sa | MULTIFILE_ARTIFACT | 15.529 | PASS | 12.549 | run_rc=0 stdout='269\n' |
| 691 | demos/rosetta/270_build_sysroot_custom/main.sa | MULTIFILE_ARTIFACT | 14.223 | PASS | 22.054 | run_rc=0 stdout='270\n' |
| 692 | demos/rosetta/271_build_optimization_passes/main.sa | MULTIFILE_ARTIFACT | 13.883 | PASS | 12.418 | run_rc=0 stdout='271\n' |
| 693 | demos/rosetta/272_build_sanitizer_flags/main.sa | MULTIFILE_ARTIFACT | 12.869 | PASS | 14.410 | run_rc=0 stdout='272\n' |
| 694 | demos/rosetta/273_build_test_harness/main.sa | MULTIFILE_ARTIFACT | 15.130 | PASS | 14.779 | run_rc=0 stdout='273\n' |
| 695 | demos/rosetta/274_build_benchmark_runner/main.sa | MULTIFILE_ARTIFACT | 12.646 | PASS | 12.779 | run_rc=0 stdout='274\n' |
| 696 | demos/rosetta/275_build_doc_generator/main.sa | MULTIFILE_ARTIFACT | 16.075 | PASS | 11.886 | run_rc=0 stdout='275\n' |
| 697 | demos/rosetta/276_build_incremental_caching/main.sa | MULTIFILE_ARTIFACT | 12.035 | PASS | 13.908 | run_rc=0 stdout='276\n' |
| 698 | demos/rosetta/277_build_parallel_compilation/main.sa | MULTIFILE_ARTIFACT | 12.959 | PASS | 12.474 | run_rc=0 stdout='277\n' |
| 699 | demos/rosetta/278_build_reproducible_builds/main.sa | MULTIFILE_ARTIFACT | 12.531 | PASS | 12.084 | run_rc=0 stdout='278\n' |
| 700 | demos/rosetta/279_build_artifact_caching_remote/main.sa | MULTIFILE_ARTIFACT | 14.106 | PASS | 13.256 | run_rc=0 stdout='279\n' |
| 701 | demos/rosetta/280_build_ci_cd_integration/main.sa | MULTIFILE_ARTIFACT | 12.916 | PASS | 13.308 | run_rc=0 stdout='280\n' |
| 702 | demos/rosetta/281_ffi_link_system_libc/main.sa | MULTIFILE_ARTIFACT | 13.063 | PASS | 15.248 | run_rc=1 stdout='error\n' |
| 703 | demos/rosetta/282_ffi_link_static_c_lib/main.sa | MULTIFILE_ARTIFACT | 13.432 | PASS | 15.897 | run_rc=1 stdout='error\n' |
| 704 | demos/rosetta/283_ffi_link_dynamic_c_lib/main.sa | MULTIFILE_ARTIFACT | 13.020 | PASS | 11.185 | run_rc=1 stdout='error\n' |
| 705 | demos/rosetta/284_ffi_pkg_config_integration/main.sa | MULTIFILE_ARTIFACT | 12.065 | PASS | 11.805 | run_rc=1 stdout='error\n' |
| 706 | demos/rosetta/285_ffi_objective_c_framework/main.sa | MULTIFILE_ARTIFACT | 11.698 | PASS | 12.489 | run_rc=1 stdout='error\n' |
| 707 | demos/rosetta/286_ffi_rust_staticlib_integration/main.sa | MULTIFILE_ARTIFACT | 13.795 | PASS | 15.148 | run_rc=1 stdout='error\n' |
| 708 | demos/rosetta/287_ffi_zig_export_integration/main.sa | MULTIFILE_ARTIFACT | 12.207 | PASS | 11.898 | run_rc=0 stdout='287\n' |
| 709 | demos/rosetta/288_ffi_cxx_name_mangling/main.sa | MULTIFILE_ARTIFACT | 13.453 | PASS | 12.702 | run_rc=1 stdout='error\n' |
| 710 | demos/rosetta/289_ffi_opaque_handle_passing/main.sa | MULTIFILE_ARTIFACT | 11.619 | PASS | 21.774 | run_rc=1 stdout='error\n' |
| 711 | demos/rosetta/290_ffi_callback_thunk/main.sa | MULTIFILE_ARTIFACT | 11.356 | PASS | 12.027 | run_rc=-11 stdout='' |
| 712 | demos/rosetta/291_eco_wasm_host_imports/main.sa | MULTIFILE_ARTIFACT | 16.819 | PASS | 11.636 | run_rc=1 stdout='error\n' |
| 713 | demos/rosetta/292_eco_wasm_memory_export/main.sa | MULTIFILE_ARTIFACT | 12.317 | PASS | 12.022 | run_rc=1 stdout='error\n' |
| 714 | demos/rosetta/293_eco_embedded_no_os/main.sa | MULTIFILE_ARTIFACT | 11.336 | PASS | 12.185 | run_rc=1 stdout='error\n' |
| 715 | demos/rosetta/294_eco_os_kernel_module/main.sa | MULTIFILE_ARTIFACT | 12.039 | PASS | 18.192 | run_rc=1 stdout='error\n' |
| 716 | demos/rosetta/295_eco_bpf_ebpf_bytecode/main.sa | MULTIFILE_ARTIFACT | 11.450 | PASS | 11.710 | run_rc=1 stdout='error\n' |
| 717 | demos/rosetta/296_eco_gpu_ptx_shader/main.sa | MULTIFILE_ARTIFACT | 13.617 | PASS | 12.997 | run_rc=1 stdout='error\n' |
| 718 | demos/rosetta/297_eco_game_engine_ecs/main.sa | MULTIFILE_ARTIFACT | 11.196 | PASS | 12.823 | run_rc=1 stdout='error\n' |
| 719 | demos/rosetta/298_eco_cryptography_simd/main.sa | MULTIFILE_ARTIFACT | 11.667 | PASS | 11.297 | run_rc=1 stdout='error\n' |
| 720 | demos/rosetta/299_eco_language_server_protocol/main.sa | MULTIFILE_ARTIFACT | 12.545 | PASS | 11.961 | run_rc=1 stdout='error\n' |
| 721 | demos/rosetta/300_eco_sa_lang_registry_publish/main.sa | MULTIFILE_ARTIFACT | 17.309 | PASS | 12.028 | run_rc=1 stdout='error\n' |
| 722 | demos/rosetta/301_http_client_saasm/main.sa | STILL_HOST | 13.897 | STILL_HOST | 13.268 | sa_http_client_new,sa_http_client_req_new,sa_http_client_req_add_heade |
| 723 | demos/rosetta/302_http_server_saasm/main.sa | STILL_HOST | 18.622 | STILL_HOST | 15.324 | sa_http_server_new,sa_http_server_start,sa_http_server_accept,sa_http_ |
| 724 | demos/rosetta/335_ts_slice_inverted_bounds/main.sa | STILL_HOST | 14.928 | STILL_HOST | 12.811 | ts_str_slice |
| 725 | demos/rosetta/476_const_float/consumer/float_consumer.sa | MULTIFILE_ARTIFACT | 13.054 | PASS | 11.765 | run_rc=0 stdout='476\n' |
| 726 | demos/rosetta/476_const_float/main.sa | MULTIFILE_ARTIFACT | 15.006 | PASS | 11.121 | run_rc=0 stdout='476\n' |
| 727 | demos/rosetta/477_error_map_float/consumer/error_float_consumer.sa | MULTIFILE_ARTIFACT | 12.262 | PASS | 15.852 | run_rc=0 stdout='477\n' |
| 728 | demos/rosetta/477_error_map_float/main.sa | MULTIFILE_ARTIFACT | 12.390 | PASS | 11.835 | run_rc=0 stdout='477\n' |
| 729 | demos/rosetta/478_vtable_export_float/consumer/float_vtable_consumer.sa | MULTIFILE_ARTIFACT | 13.906 | PASS | 12.377 | run_rc=0 stdout='478\n' |
| 730 | demos/rosetta/478_vtable_export_float/main.sa | MULTIFILE_ARTIFACT | 13.420 | PASS | 13.624 | run_rc=0 stdout='478\n' |
| 731 | demos/rosetta/479_ownership_float/consumer/ownership_float_consumer.sa | MULTIFILE_ARTIFACT | 11.879 | PASS | 15.567 | run_rc=1 stdout='' |
| 732 | demos/rosetta/479_ownership_float/main.sa | MULTIFILE_ARTIFACT | 17.801 | PASS | 13.611 | run_rc=1 stdout='' |
| 733 | demos/rosetta/480_callback_reg_float/consumer/callback_float_consumer.sa | MULTIFILE_ARTIFACT | 11.753 | PASS | 12.276 | run_rc=0 stdout='480\n' |
| 734 | demos/rosetta/480_callback_reg_float/main.sa | MULTIFILE_ARTIFACT | 11.966 | PASS | 13.634 | run_rc=0 stdout='480\n' |
| 735 | demos/rosetta/481_opaque_float/consumer/opaque_float_consumer.sa | MULTIFILE_ARTIFACT | 13.763 | PASS | 14.380 | run_rc=-7 stdout='' |
| 736 | demos/rosetta/481_opaque_float/main.sa | MULTIFILE_ARTIFACT | 13.211 | PASS | 17.964 | run_rc=-7 stdout='' |
| 737 | demos/rosetta/482_const_f32_float/consumer/float32_consumer.sa | MULTIFILE_ARTIFACT | 16.787 | PASS | 14.889 | run_rc=0 stdout='482\n' |
| 738 | demos/rosetta/482_const_f32_float/main.sa | MULTIFILE_ARTIFACT | 19.240 | PASS | 14.813 | run_rc=0 stdout='482\n' |
| 739 | demos/rosetta/483_impl_arith_float/consumer/impl_arith_consumer.sa | MULTIFILE_ARTIFACT | 18.010 | PASS | 14.890 | run_rc=0 stdout='483\n' |
| 740 | demos/rosetta/483_impl_arith_float/main.sa | MULTIFILE_ARTIFACT | 13.361 | PASS | 12.947 | run_rc=0 stdout='483\n' |
| 741 | demos/rosetta/484_error_fallback_float/consumer/error_float_fallback_consumer.sa | MULTIFILE_ARTIFACT | 15.329 | PASS | 12.918 | run_rc=0 stdout='484\n' |
| 742 | demos/rosetta/484_error_fallback_float/main.sa | MULTIFILE_ARTIFACT | 16.075 | PASS | 16.381 | run_rc=0 stdout='484\n' |
| 743 | demos/rosetta/485_vtable_param_float/consumer/param_vtable_consumer.sa | MULTIFILE_ARTIFACT | 12.163 | PASS | 16.095 | run_rc=0 stdout='485\n' |
| 744 | demos/rosetta/485_vtable_param_float/main.sa | MULTIFILE_ARTIFACT | 11.305 | PASS | 15.210 | run_rc=0 stdout='485\n' |
| 745 | demos/rosetta/486_diamond_shared_leaf/left/a.sa | MULTIFILE_ARTIFACT | 16.292 | PASS | 13.996 | run_rc=0 stdout='486\n' |
| 746 | demos/rosetta/486_diamond_shared_leaf/main.sa | MULTIFILE_ARTIFACT | 15.384 | PASS | 12.192 | run_rc=0 stdout='486\n' |
| 747 | demos/rosetta/486_diamond_shared_leaf/right/b.sa | MULTIFILE_ARTIFACT | 10.998 | PASS | 17.149 | run_rc=0 stdout='486\n' |
| 748 | demos/rosetta/487_four_level_chain/l1/a.sa | MULTIFILE_ARTIFACT | 11.096 | PASS | 11.462 | run_rc=0 stdout='487\n' |
| 749 | demos/rosetta/487_four_level_chain/l1/l2/b.sa | MULTIFILE_ARTIFACT | 13.380 | PASS | 12.410 | run_rc=0 stdout='487\n' |
| 750 | demos/rosetta/487_four_level_chain/l1/l2/l3/c.sa | MULTIFILE_ARTIFACT | 15.656 | PASS | 11.854 | run_rc=0 stdout='487\n' |
| 751 | demos/rosetta/487_four_level_chain/main.sa | MULTIFILE_ARTIFACT | 15.353 | PASS | 13.155 | run_rc=0 stdout='487\n' |
| 752 | demos/rosetta/488_sibling_cross_import/east/alpha.sa | MULTIFILE_ARTIFACT | 17.108 | PASS | 17.902 | run_rc=0 stdout='488\n' |
| 753 | demos/rosetta/488_sibling_cross_import/main.sa | MULTIFILE_ARTIFACT | 15.107 | PASS | 12.901 | run_rc=0 stdout='488\n' |
| 754 | demos/rosetta/489_same_basename_isolation/main.sa | MULTIFILE_ARTIFACT | 12.673 | PASS | 13.766 | run_rc=0 stdout='489\n' |
| 755 | demos/rosetta/490_barrel_three_leaves/main.sa | MULTIFILE_ARTIFACT | 12.107 | PASS | 12.487 | run_rc=0 stdout='490\n' |
| 756 | demos/rosetta/490_barrel_three_leaves/parts/index.sa | MULTIFILE_ARTIFACT | 13.259 | PASS | 15.795 | run_rc=0 stdout='490\n' |
| 757 | demos/rosetta/491_shared_layout_two_bridges/consumer/sum.sa | MULTIFILE_ARTIFACT | 14.402 | PASS | 13.542 | run_rc=-7 stdout='' |
| 758 | demos/rosetta/491_shared_layout_two_bridges/main.sa | MULTIFILE_ARTIFACT | 11.760 | PASS | 13.225 | run_rc=-7 stdout='' |
| 759 | demos/rosetta/492_stateful_shared_module/main.sa | MULTIFILE_ARTIFACT | 12.797 | PASS | 13.375 | run_rc=1 stdout='' |
| 760 | demos/rosetta/493_float_deep_chain/f1/f2/mid.sa | MULTIFILE_ARTIFACT | 12.667 | PASS | 14.878 | run_rc=0 stdout='493\n' |
| 761 | demos/rosetta/493_float_deep_chain/f1/top.sa | MULTIFILE_ARTIFACT | 13.666 | PASS | 10.933 | run_rc=0 stdout='493\n' |
| 762 | demos/rosetta/493_float_deep_chain/main.sa | MULTIFILE_ARTIFACT | 12.193 | PASS | 12.527 | run_rc=0 stdout='493\n' |
| 763 | demos/rosetta/494_versioned_float_iface/main.sa | MULTIFILE_ARTIFACT | 11.615 | PASS | 11.539 | run_rc=0 stdout='494\n' |
| 764 | demos/rosetta/494_versioned_float_iface/versions/index.sa | MULTIFILE_ARTIFACT | 11.511 | PASS | 11.919 | run_rc=0 stdout='494\n' |
| 765 | demos/rosetta/495_fanout_three_leaves/main.sa | MULTIFILE_ARTIFACT | 11.609 | PASS | 12.032 | run_rc=0 stdout='495\n' |
| 766 | demos/rosetta/496_npm_os_totalmem/main.sa | STILL_HOST | 14.053 | STILL_HOST | 10.737 | npm_totalmem |
| 767 | demos/rosetta/497_npm_os_parallelism/main.sa | STILL_HOST | 11.333 | STILL_HOST | 12.428 | npm_parallelism |
| 768 | demos/rosetta/498_npm_path_isabs/main.sa | STILL_HOST | 12.979 | STILL_HOST | 12.076 | npm_isabs |
| 769 | demos/rosetta/499_npm_util_isequal/main.sa | STILL_HOST | 12.265 | STILL_HOST | 11.981 | npm_iseq |
| 770 | demos/rosetta/500_npm_ns_isabs/main.sa | STILL_HOST | 12.250 | STILL_HOST | 13.958 | npm_ns_isabs |
| 771 | demos/rosetta/501_npm_ns_isequal/main.sa | STILL_HOST | 15.268 | STILL_HOST | 11.302 | npm_ns_iseq |
| 772 | demos/rosetta/502_bare_crossdir_import_reject/east/alpha.sa | MULTIFILE_ARTIFACT | 16.913 | PASS | 13.153 | run_rc=232 stdout='' |
| 773 | demos/rosetta/502_bare_crossdir_import_reject/main.sa | MULTIFILE_ARTIFACT | 17.195 | PASS | 12.134 | run_rc=232 stdout='' |
| 774 | demos/rosetta/512_chain3_int/b/mid.sa | MULTIFILE_ARTIFACT | 15.938 | PASS | 13.419 | run_rc=0 stdout='512\n' |
| 775 | demos/rosetta/512_chain3_int/c/top.sa | MULTIFILE_ARTIFACT | 16.144 | PASS | 13.747 | run_rc=0 stdout='512\n' |
| 776 | demos/rosetta/512_chain3_int/main.sa | MULTIFILE_ARTIFACT | 13.408 | PASS | 13.750 | run_rc=0 stdout='512\n' |
| 777 | demos/rosetta/513_diamond_fallible/left/a.sa | MULTIFILE_ARTIFACT | 12.856 | PASS | 19.250 | run_rc=0 stdout='513\n' |
| 778 | demos/rosetta/513_diamond_fallible/main.sa | MULTIFILE_ARTIFACT | 14.046 | PASS | 12.222 | run_rc=0 stdout='513\n' |
| 779 | demos/rosetta/513_diamond_fallible/right/b.sa | MULTIFILE_ARTIFACT | 12.553 | PASS | 12.231 | run_rc=0 stdout='513\n' |
| 780 | demos/rosetta/514_barrel_fallible/main.sa | MULTIFILE_ARTIFACT | 16.799 | PASS | 13.809 | run_rc=0 stdout='514\n' |
| 781 | demos/rosetta/514_barrel_fallible/parts/index.sa | MULTIFILE_ARTIFACT | 12.779 | PASS | 14.506 | run_rc=0 stdout='514\n' |
| 782 | demos/rosetta/515_branchy_fallible/main.sa | MULTIFILE_ARTIFACT | 12.718 | PASS | 13.643 | run_rc=0 stdout='515\n' |
| 783 | demos/rosetta/515_branchy_fallible/picker/pick.sa | MULTIFILE_ARTIFACT | 12.134 | PASS | 11.869 | run_rc=0 stdout='515\n' |
| 784 | demos/rosetta/516_loop_fallible/main.sa | MULTIFILE_ARTIFACT | 12.518 | PASS | 26.756 | run_rc=0 stdout='516\n' |
| 785 | demos/rosetta/517_code_map/consumer/consume.sa | MULTIFILE_ARTIFACT | 13.480 | PASS | 15.059 | run_rc=0 stdout='517\n' |
| 786 | demos/rosetta/517_code_map/main.sa | MULTIFILE_ARTIFACT | 13.677 | PASS | 15.292 | run_rc=0 stdout='517\n' |
| 787 | demos/rosetta/518_nested3_fallible/l1/l2/mid.sa | MULTIFILE_ARTIFACT | 14.024 | PASS | 11.382 | run_rc=0 stdout='518\n' |
| 788 | demos/rosetta/518_nested3_fallible/l1/top.sa | MULTIFILE_ARTIFACT | 13.548 | PASS | 16.713 | run_rc=0 stdout='518\n' |
| 789 | demos/rosetta/518_nested3_fallible/main.sa | MULTIFILE_ARTIFACT | 10.573 | PASS | 14.525 | run_rc=0 stdout='518\n' |
| 790 | demos/rosetta/519_vtable_fallible_split/consumer/consume.sa | MULTIFILE_ARTIFACT | 14.470 | PASS | 13.459 | run_rc=0 stdout='519\n' |
| 791 | demos/rosetta/519_vtable_fallible_split/main.sa | MULTIFILE_ARTIFACT | 11.869 | PASS | 11.578 | run_rc=0 stdout='519\n' |
| 792 | demos/rosetta/520_mem_fallible_split/consumer/reader.sa | MULTIFILE_ARTIFACT | 11.036 | PASS | 12.479 | run_rc=1 stdout='' |
| 793 | demos/rosetta/520_mem_fallible_split/main.sa | MULTIFILE_ARTIFACT | 13.747 | PASS | 14.354 | run_rc=1 stdout='' |
| 794 | demos/rosetta/521_callback_fallible_split/consumer/invoke.sa | MULTIFILE_ARTIFACT | 20.654 | PASS | 12.755 | run_rc=0 stdout='521\n' |
| 795 | demos/rosetta/521_callback_fallible_split/main.sa | MULTIFILE_ARTIFACT | 15.276 | PASS | 12.526 | run_rc=0 stdout='521\n' |
| 796 | demos/rosetta/963_compress_checksum/main.sa | STILL_HOST | 14.861 | STILL_HOST | 15.341 | sa_std_compress_supported,sa_std_compress_encode,sa_std_compress_buffe |
| 797 | demos/rosetta/964_multipart_checksum/main.sa | STILL_HOST | 15.355 | STILL_HOST | 15.478 | sa_std_multipart_parse,sa_std_multipart_count,sa_std_multipart_part_bo |
| 798 | demos/rosetta/965_npm_handle_ctor_method/main.sa | STILL_HOST | 17.397 | STILL_HOST | 11.932 | ee_new,ee_max_listeners,sa_js_value_release |
| 799 | demos/rosetta/966_npm_handle_string_out/main.sa | STILL_HOST | 15.742 | STILL_HOST | 15.316 | os_user_info,ui_username,sa_js_value_release |
| 800 | demos/rosetta/967_npm_handle_bytes_view/main.sa | STILL_HOST | 12.828 | STILL_HOST | 14.120 | hash_new,hash_update,hash_digest,buf_length,sa_js_value_release |
| 801 | demos/rosetta/968_npm_handle_callback/main.sa | STILL_HOST | 17.198 | STILL_HOST | 13.564 | ee_new,sa_js_make_callback,ee_on,sa_js_callback_poll,ee_emit,sa_js_val |
| 802 | demos/support/airlock_probe.sa | STILL_HOST | 12.712 | STILL_HOST | 12.301 | sys_print |
| 803 | demos/support/io_probe.sa | STILL_HOST | 17.363 | STILL_HOST | 11.990 | sa_std_fs_open_write,sa_fs_file_write_all,sa_fs_file_flush,sa_fs_file_ |
| 804 | demos/support/jsh_double_release.sa | STILL_HOST | 10.889 | STILL_HOST | 11.779 | ee_new,sa_js_value_release |
| 805 | demos/support/jsh_invalid_handle.sa | STILL_HOST | 11.893 | STILL_HOST | 10.812 | ee_max_listeners |
| 806 | demos/support/jsh_make_callback_bad.sa | STILL_HOST | 11.016 | STILL_HOST | 15.715 | sa_js_make_callback |
| 807 | demos/support/jsh_reject_ctor_ns.sa | STILL_HOST | 16.207 | STILL_HOST | 11.105 | bad_ctor |
| 808 | demos/support/jsh_use_after_release.sa | STILL_HOST | 13.260 | STILL_HOST | 22.013 | ee_new,sa_js_value_release,ee_max_listeners |
| 809 | demos/support/jstask_deadlock_probe.sa | STILL_HOST | 15.717 | STILL_HOST | 11.978 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 810 | demos/support/jstask_mutex_deadlock_probe.sa | STILL_HOST | 12.336 | STILL_HOST | 12.747 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 811 | demos/support/jstask_send_on_closed_probe.sa | STILL_HOST | 15.404 | STILL_HOST | 13.896 | sa_fmt_u64,sa_fmt_buffer_data,sa_fmt_buffer_len,sa_fmt_buffer_free,sa_ |
| 812 | demos/support/mpsc_probe.sa | STILL_HOST | 19.407 | STILL_HOST | 12.740 | chan |
| 813 | demos/support/pthread_vtable_store/main.sa | STILL_HOST | 12.807 | STILL_HOST | 14.918 | pthread_spawn,sa_pthread_join |
| 814 | demos/support/sys_runtime_probe.sa | STILL_HOST | 13.007 | STILL_HOST | 16.850 | sys_argc,sys_print,sys_exit,sys_argv,sys_write_file,sys_read_file |

原始逐项记录：`experiments/asm_exp/out_t5_link/host814_census.json`。

## 8. 纪律、卡点与下一段交接

- **一段一主题**：本段只做 814 项 HOST 复核与联链验证，**未补任何符号**：
  `libsa_std_asm.a`、`sa_std_runtime.o`、`entry_stub.o` 与任何 `.sa` 源码均未改动。
  真缺的 116 项宿主符号留给 `37-asm-host-symbols` 段处理。
- **只测 asm 路**：全程 `emit_x86 → as --64 → ld -static → exe`，未调用 LLVM、
  未做 asm/LLVM 对拍。发射器由 `asm_emit_cli.zig` 在 asm-host 分支重建
  （`-O ReleaseFast`），每个结果均在 §3/§7 报单次 asm 编译耗时（ms，含 emit+as+ld）。
- **撞墙规则**：本段未出现「两轮同签名」卡点，无需停手。普查脚本
  `experiments/asm_exp/census_host814.py` 可重跑（按 `rel` 断点续跑），
  当前结果来自完整重跑（非断点拼凑），耗时 54.5 s。
- **4 项 SOURCE_DUP_DEF**：均为 `207_pkg_multiple_versions_conflict`（c/rosetta
  的 `main.sa` 与 `resolver/index.sa`），语料自身故意让两个版本的包都定义
  `dep_value`，同目录发射后在 `as` 阶段报 `symbol 'dep_value' is already defined`。
  既不是宿主符号，也不是发射器缺陷；单文件口径下它们表现为 HOST。
- **55 项 INCOMPLETE_SOURCE**：demo 自身 `@import` 目标不存在（典型为 `demos/js/`
  只有 `main.mjs` 无 `src/index.sa`），`sa build-exe` 同样报 `PackageNotResolved`；
  与 asm 后端无关。其中 9 项即 family-1 的 js 后端。

