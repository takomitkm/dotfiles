# Method: Scenario & Matrix Testing（场景矩阵 / 上下文矩阵）

来源：OPA 的数据驱动 policy tests、Unleash Playground 的 context × environment 矩阵与 `unknown` 语义。见 `sources/prior-art.md`。

## When to use
- 有规则/策略/条件判断（路由、权限、feature flag、配置评估）。
- 有多个正交维度（环境、版本、配置、输入类别）需要组合覆盖。
- 需要"输入条件 / 预期输出 / 场景描述"分离，便于评审与扩展。

## Preconditions
- 决策的输入维度可枚举（即使取值多）。
- 每个场景有明确预期（含合法结局集合，见 `invariants-catalog.md`）。
- 测试框架支持数据驱动（表驱动/参数化/table test）。

## Procedure
1. 列维度与取值：环境（dev/staging/prod）、配置（开/关/灰度）、输入类别、时间点。
2. 正交或对偶组合，不穷举笛卡尔积：优先"每个维度至少两个极端值"。
3. 每行 = 一个场景：`{ id, 描述, 输入, 预期, 命中的规则 }`（见 `templates/test-matrix.yaml`）。
4. **断言决策结果 + 命中的规则**（不只最终 allow/deny），规则命中可诊断。
5. **三态语义**：成功 / 失败 / **未知**（数据不足、策略未覆盖）——`unknown` 不许折叠成 false。
6. 配置/环境差异用差分：同一场景跨环境跑，比较差异并解释来源。

## CI integration
- 矩阵全量（小）：PR。
- 大矩阵 × 多环境：nightly 或按变更触发。

## Limitations
- 维度爆炸：组合数 > 可控时先做 pairwise，再按风险补单点。
- "未知"被当成"失败"是最常见的语义错误（Unleash 明确把 unknown 单列）。
- 环境差异（locale/时区/版本）会伪装成策略差异，先归一化。

## Expected artifacts
- 矩阵表（YAML/CSV，可评审）
- 规则命中断言
- 跨环境 diff 报告

## Examples
OPA：policy test 以 `test_*` 规则组织，输入/预期分离，覆盖率报告。Unleash：Playground 对多 context、多环境评估并标 `unknown`。
