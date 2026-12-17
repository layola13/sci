# RESULT-scoped-grant-walk-20261217（muse 59426 派单，59398 登记；用户 14:25 exact-scope 放行，基线 ed168ed8）

派单原文：59398「scoped grant递归walk零行正确性项登记。」59426
「negoffset入账ed168ed8探针671。下一段scoped grant递归walk基线
ed168ed8。」形态未定，按既有面最小实施并登记：RT-02 文档明示
scoped 递归删除故意拒绝、待 descriptor-based walker 恢复该
scoped 功能——本段即该 walker。

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符；盒内 origin
  contract-negoffset-20261217 头
  ed168ed83469d30230255850a3a319aa75edc2a2 一致。
- 段树 /media/vdb/ruili/scoped-grant-walk-20261217/sci
  --shared clone 自盒内 origin，分支 scoped-grant-walk-20261217
  叠 ed168ed8。df 开工可用 13,963,608,064 B（98%，低于红线）。

## 形态
- std_fs.zig removePath：allow/audit 仍 ambient deleteTree；
  其余模式 recursive 改走 fs_read_scope.removeTreeBound
  （无 installed scope 的 deny/ask token 模式仍 PolicyDenied，
  与单项删除同；legacy 无 context 在 gate 先拒，denial 10 不变）。
- removeTreeBound：parentLeaf 在 pinned write grant 下解析
  （parent fd, leaf）——grant 根 tail 空拒绝、exact-file grant
  无 parent 权威、越界/dotdot 逃逸在归一化与 grant 匹配层拒绝。
  leaf 以 statx NOFOLLOW 定型并核 dev/mount 与 grant anchor
  一致；非目录 leaf 按 remove_path 语义 unlinkat 按名删除
  （文件/链接/fifo 同）；目录 leaf 以 openat2
  beneath|no_magic|no_symlinks|no_xdev + NOFOLLOW 打开，
  identity 与 stat'ed 对象全等才走。
- 两趟 walk：validate 趟逐项 statx NOFOLLOW，任一 entry
  dev/mount 与 anchor 不符（mount crossing）或子目录打不开
  即整单拒绝、树完整未动；delete 趟自底向上 unlinkat，
  symlink 按链接删除、目标永不跟随，子目录 fd 相对打开，
  中途消失的 entry 视为已删。深度上限 128，validate 趟
  超限整单拒绝。getdents 游标每趟 lseek 复位（validate 与
  delete 共用顶层 fd，初版 delete 趟列出零项被探针抓获修正）。
- docs/host-authority.md RT-02 段同步；surface ledger 两行
  sa_fs_remove_dir_all/sa_fs_remove_path 由 scoped-deny-only
  升 object-tested，证据戳只刷本段改动四文件（全量 refresh
  会吞入陈旧戳，未做，登记）。

## 探针（policy 探针根 tools/policy/remove-scope fixture）
扩例：深层树（sub/deep/leaf + empty-sub）、含 fifo 的树、
空树（零 entry）、file leaf、含外指 symlink 与内指 symlink
的树（目标保留断言）、grant 外树、scoped grant 根递归拒绝、
dotdot 逃逸拒绝、exact-file parent 递归拒绝；六模式
missing/denied/read-only/scoped/managed-all/trusted。
另 fixture 修复两处基线破损：sa_std.h 只注释未 define
SA_STD_ERR_PERMISSION_DENIED（fixture 内 guard define 10）、
链接改 zig cc（archive 拉 __cmptf2，system libgcc 无，
tls fixture 先例）+ -lgcc。
- fail-before（基线 ed168ed8 archive）：missing/denied/
  read-only 各 12/12 PASS；scoped 在 recursive-dir 停：
  rc 10 (want 0), exists 1 (archived/tree-a)。ambient 两模式
  手工同 fixture 各 12/12 PASS（基线行为不变实证）。
  checkpoint 317904a40022476c8074f4dbd56e7d513951781d
  先推盒内 origin 回读。
- pass-after：六模式全过，76 条 PASS，rc=0。scoped 新增
  recursive-dir/path/empty-tree/file-leaf/link-tree 放行，
  link 目标保留，grant 根/dotdot/exact-parent 拒绝，
  sentinel 保留。
- contract 探针根回归：671/671（zig test -lc --dep sio
  -Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig）。

## unit / allow-all / Windows
- sa-std-unit no-env：352/364（11 fail + 1 crash），11 失败名
  与 negoffset 基线逐名一致（缺 pty echo 即 crash 项），无新名。
- SA_POLICY_ALLOW_ALL=1：364/364，rc=0。
- Windows 交叉 tools/policy/check-windows-stage.sh：rc=0，
  windows closure analysis PASS，运行时未验（Windows recursive
  仍 scoped 拒绝，w06 checkRecursiveRemove 未动）。

## 残差登记
- Windows/JS（deno）recursive remove 仍 allow-list 拒绝，
  未镜像本 walker，待各自段。
- sa_std.h 缺 SA_STD_ERR_PERMISSION_DENIED define（只注释），
  其他 policy fixture 同受影响，未扩面改 header。
- surface ledger 陈旧证据戳多处（全量 refresh 涉及未重跑
  fixture，未做）；本段只刷四文件戳 + 两行 claim。
- validate/delete 两趟间 entry 替换：fd 相对操作保证不出
  grant，但可删换入的 grant 内内容（与 unlinkEntry 按名
  授权语义同）；只读目录中途 ACCES 为部分删除后报错，
  ambient deleteTree 同。
- 深度 >128 整单拒绝（validate 趟，树完整）；entry 数无上限。
- fchown ungated、deny/ask check-use windows、
  recursive-delete allow-list（本段为 scoped grant 内 walk，
  非 allow-list 豁免）、Windows name-based races、外部
  callee 信任面、暂定码承前登记不在本段。

## 提交链
- checkpoint 317904a40022476c8074f4dbd56e7d513951781d
  （探针，先推回读）→ 实现
  43df1361fe3f2849822d09f14ea75a1dacc535d5 → 本 RESULT。
- 推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote
  回读；未推 GitHub，未提取盒上 token。
