# CONTRACT-ATTR-20261217 属性面最小形态

依据：CB135 §1.1 属性宏 `@requires` / `@ensures`；基线
d65e3130（contract-assign-20261217）。strict 子集边界与暂定码
PSA-E21xx 不变，no expansion。

## 形态

源码中函数声明前的属性行（SA 文本层）：

```
@requires(x >= 0 && x <= 8)
@ensures(x >= 0)
@main() -> i32:
    return 0
```

- `@requires(P)`：P 为合取（`&&`）原子差分比较，登记为入口事实。
- `@ensures(Q)`：Q 同形，登记为 discharge 义务（既有 checker
  contract_requires 通道）。
- 多条属性行按合取合并；与程序化 VerifyOptions
  contract_facts/contract_requires 合并（等价入口）。
- 原子：`term op term`，term 为主体名或整数常量，op 为
  `< <= > >= == !=`；`!=` 属子集外，响亮拒绝 E2103。
- 宽度取 VerifyOptions.contract_width（默认 i64）；超宽常量
  E2111 不截断。
- `ret` 可作 ensures 主体名；出现在 requires 中为
  PreconditionUnproven E2100（CB135 SB-04）。ret 与返回值绑定
  语义未接，登记残差。
- 析取 `||`、单 `&`/`|`、畸形原子、尾随垃圾：OutsideSubset
  E2103 响亮拒绝，绝不静默忽略。
- body 赋值/变异 contract 主体仍按 subject-gen 钩子失效入口
  事实（E2108）；无属性行零行为变化。

## 实现落点

- flattener emitparsedline：`.unknown` 的 `@requires/@ensures`
  行以 raw label-kind 指令透传（此前含 `&&`/`<` 等行被语法门
  InvalidSyntax 拒绝，单比较行进 body 致 panic）。
- verifier free_annotated_slice：verifyWithOptions 入口抽取
  属性行、解析合并入 contract 选项、过滤后递归验证；解析失败
  contract_unproven trap 带暂定码。
