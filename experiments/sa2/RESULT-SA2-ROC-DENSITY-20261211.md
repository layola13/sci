# SA2 书写密度：冻结语料、同源 ASM 对拍（2026-12-11）

**裁定：三项表面写法已实现；在这批真实代码上只省了 2 行、227 个 token。** 主要收益是少写 225 次 `return`，不是把程序缩短数成。没有为交付“推导功能”而引入新的绑定语法：这批代码的 2,178 个普通赋值左侧本来就没有类型标注。原需求中更宽的 A 路线未实现，不能按整包全绿报结。Roc 通用密度宣称不是本次测量。

## 度量：先冻结，再改写

以 [既有 SA2 交付 e0b50865](https://github.com/layola13/sci/commit/e0b50865d338f9746bf89fe7f1fc403741eddf03) 为基线。[不可变清单](../../tests/sa2_density/manifest.json) 钉住每份手写 SA 和已有 SA2 的内容散列：harden1 全 8 份、harden2 全 9 份标准库整文件，以及编译器 p1 到 p5 全 5 份原始程序作初始表面。没有根据收益挑文件。其余原有 SA2 单独作 191 份兼容性门，不混入主要密度分母。

物理行含注释和空行，末尾换行不另算一行；[固定词法计数器](../../tests/sa2_density/metrics.py) 忽略空白和注释，名字、数值、带引号字面量及多字符操作符按词计。所有行按原缩进机械改写，不改名、压空行、移注释或做美化。

| 22 份，相同清单 | 源物理行 | 源 token | 展开 SA 行 | 本步命中 |
| --- | ---: | ---: | ---: | --- |
| 手写 SA 参照 | 20,071 | 98,539 | 不适用 | 不当作候选生成文本 |
| SA2 原表面 | 20,356 | 99,641 | 21,020 | 改前 |
| 注明接口的函数尾部可写单个返回操作数 | 20,356 | 99,416 | 21,020 | 225 处，22/22 文件 |
| 完整单行语句的末分号可选 | 20,356 | 99,416 | 21,020 | 0；原语料本就换行终止 |
| 单表达式分支 / 单操作数函数体 | 20,354 | 99,414 | 21,020 | 1 处，binary_heap；省 2 行、2 token |
| 新增局部类型/let 推导 | 不再下降 | 不再下降 | 不变 | 无可省标注，未实现 |

相对**原 SA2**，新行数为 99.9902%（少 0.0098%），token 为 99.7722%（少 0.2278%）；相对原手写 SA，候选仍**多 283 行、875 token**。本次没有重算历史构造覆盖率，不能把历史 31.92% 当成此处的压缩率。另有 123 处 return 不在体末，141 处在无值函数；318 处函数和 73 处 if 不满足当前可机械重写形状。完整[逐文件三数与不改写原因](../../tests/sa2_density/results/score.json)。

## 等价、拒绝和后端

每步分别对 `e0b50865` 基准做两种比较：① 191 份旧表面逐名检查：168 份展开的原始字节散列一致，23 份失败的文件、退出码、完整错误文本完全不变；② 22 份新写法逐文件逐阶段与**旧展开器生成的 SA 文本**比 SHA-256，66 次全等。没有规范化空白。这不等于背书“展开就是手写文本”：22 对旧展开与原手写的严格文件散列本来就全部不同（如 p1 末尾多一个空行、barrier 自动生成不同分支标签）；本轮没有扩大这种差异。行为用独立程序输出判断，不靠两边同时错来判绿。

四份新正例（尾部、分号、短分支、identity）的显式版本经旧展开器与糖版本经新展开器逐字节相同；校验后两种写法的 ASM/Linux ELF 都依次返回 **42 / 5 / 17 / 42**，stdout/stderr 均为空。官方 CLI 直接 `sa check x.sa2`、`sa build x.sa2 --no-incremental --release-fast` 四份也全部满足独立预期；十份负例通过真实入口核对错误名和原始源行。原始 `sa build-asm` 在这个基线并不负责展开 .sa2，必须先展开、校验再发射；这里没有改路由或后端。[成对运行](../../tests/sa2_density/results/pairs.json) · [集成入口](../../tests/sa2_density/results/integrated.json)。

| 稳定编号 / 错误 | 阻止的写法 | 作者可以怎么改 |
| --- | --- | --- |
| DENS-001 DensityTailUnknown | 未绑定的裸末尾名字 | 先定义名字，或写明确的合法返回值。 |
| DENS-002 DensityTailNotFinal | 非最后一条却写隐式返回 | 保留显式 return。 |
| DENS-003 DensityTailUnit | 无值函数给出末值 | 删除值或显式修正接口。 |
| DENS-004 DensitySemicolonBoundary | 一行多个语句或给块定界符加分号 | 每行一个完整语句，块界不加分号。 |
| DENS-005 DensityCompactBranch | 短分支不止单个 return 操作数 | 恢复花括号、多行块。 |
| DENS-006 DensityCompactFunction | 行内体混合复杂表达式或后续体 | 恢复显式多行函数。 |
| DENS-007 DensityInterfaceRequired | 短写涉及没标注类型的参数 | 在函数接口恢复明确类型。 |

`zig test src/sa2/expand.zig`：293/293。既有 9 对真程序也重跑：LLVM **9/9**；ASM **6/9**，`move`、`scope`、`stdlib-heap` 的手写与展开两臂仍错。六个失败名保留，[原始返回值](../../tests/sa2_density/results/core.json) 可核查；没有修改 LLVM/ASM/JS/C/wasm 代码，没有把错误归为已修。

## 同一 ASM 构建前后测量

固定 Linux x86-64 逻辑核，独占本项目计时窗口，OS/工具链先预热，各臂新建输入/输出目录；每样本 2 对预热 + 32 对 AB/BA。**同一份输入、同一 backend**：基线/候选各自的 expander 和正式 CLI，展开→校验→build-asm→as→ld 计总耗时；每对另核展开和 ELF 原始字节、返回值、stdout/stderr。区间是配对“候选/基线”中位比的双侧非参数 95% 区间；预声明明显回退界为 1.10。不是 LLVM 比 ASM，不是机器冷启动，也不是 SA 服务吞吐。

| 负载 | 基线/候选中位 ms | 配对倍率（95% 区间） | 判定 |
| --- | ---: | --- | --- |
| 分支：源→ELF | 38.320 / 38.172 | 0.996（0.947–1.060） | 排除中位慢 10%，不宣称加速 |
| 循环：源→ELF | 34.734 / 34.134 | 0.994（0.964–1.036） | 同上 |
| 2,460 行真实 hashmap，仅展开 | 6.646 / 6.588 | 0.975（0.926–1.110） | 超过 1.10，不能排除 10% 退化，也不能据此说确有退化 |

[所有配对原数、产物 SHA 与环境](../../tests/sa2_density/results/timing.json)；[复跑命令](../../tests/sa2_density/README.md)。

## A、B 与一个真正可比的 Roc 例子

固定词法普查找见 **0** 个局部类型声明标注、**0** 个可省 let、**2,178** 个已经是裸左侧的赋值；**1,973** 个 load/store 的 `as T` 控制实际读写宽度，不是局部变量冗余标注。[逐文件计数](../../tests/sa2_density/results/local-surface.json)。已有 `let x = add 2, 3` 与 `x = add 2, 3` 展开相同；原/新也都在第 3 行拒绝 `let x: i32 = …`，错误是已有的 LetTypedAnnotation。这批语料不支持新增 `:=`、接口推导、通用推导、操作宽度猜测或重新解释同名赋值。以后如有真实必须写且类型唯一的局部标注，应先提供语料与明确的等价旧写法。B 非逃逸闭包仅有[设计边界](SA2-DESIGN.md)，未实现；字符串保持原状，不新增插值或隐藏分配。

[Roc 仓库的 identity 原例](https://github.com/roc-lang/roc/blob/main/Glossary.md#generalized) 是 `id = |x| x`（1 行 / 6 token）。SA2 的[实际运行版本](../../tests/sa2_density/fixtures/identity.sa2) 定义行为 `id(x: i32) -> i32: x`（1 行 / 10 token）；在 i32 输入域同为恒等函数。Roc 原函数可泛化，SA2 刻意保留参数和结果类型，连同对应标点的总净差是 4 token。没有编译 Roc，也不拿这个例子推断其他项目的平均压缩率。

## 发布边界

功能树为 [4999944e](https://github.com/layola13/sci/commit/4999944ede026063c262403a47150267b452ded5)；首项 [52c0e707](https://github.com/layola13/sci/commit/52c0e707483e8f018a366a117e554c5aa6a73f35)，分号阶段 [45b04658](https://github.com/layola13/sci/commit/45b0465838783a556f0b72aa2bc8be9eaae14c44)。只在现有 SA2 交付分支上增量落地，独立提交可追溯。发布前回读上游：`dot-sa2-structured-acceptance=e0b50865`，`main=20e6e650`，SLA 插件 `master=c6e85c54`（未动）。隔离索引对 e0b50865 的 `git apply --cached --check` 通过；main 没有 `src/sa2/expand.zig`，当前密度 patch **不能直贴 main**，不夹带 SA2 整体移植，不合并 main。
