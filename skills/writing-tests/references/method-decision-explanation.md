# Method: Decision Explanation Testing（决策解释测试）

来源：Bazel `--explain` 的构建决策诊断、PostgreSQL `EXPLAIN` 的计划/执行分离、Kubernetes scheduler 的决策链观测。见 `sources/prior-art.md`。

## When to use
- 有**决策过程**的系统：构建系统、缓存失效、调度器、路由器、规则引擎、编译器、依赖解析器。
- 结果正确但"为什么"不可见，失败时无法定位。
- 有计划生成与执行两个阶段（`EXPLAIN` vs `EXPLAIN ANALYZE`）。

## Preconditions
- 决策过程有可导出的结构化信息（trace、命中规则、计划树、决策原因）。
- 能区分"计划"与"执行"（只读检查不真实执行）。

## Procedure
1. **断言决策原因，不只是结果**：同一结果可能来自不同规则，断言命中的是**预期的那条**。
2. 保存结构化 trace：决策路径、匹配规则、输入快照、缓存命中/未命中原因。
3. **计划与执行分离**：
   - 计划类测试（如 `EXPLAIN`、`--explain`、dry-run）只生成计划，不产生副作用。
   - 执行类（如 `EXPLAIN ANALYZE`）会真实执行——只读测试里绝不能混用。
4. 断言稳定的**结构化字段**（规则 ID、原因码），不要把面向人的整段文案做 snapshot。
5. 决策链上的每个插件/阶段都要能在输出里定位（"是谁做的这个决定"）。

## CI integration
- 决策解释的基础断言（规则命中/计划结构）：PR。
- 完整 trace 对比 + 多配置矩阵：nightly。

## Limitations
- 解释文案易变：断言原因码/规则 ID，不断言英文措辞。
- 计划 ≠ 实际执行：计划断言不能替代执行断言，反之亦然。
- 过度 snapshot 决策输出会把"合法变化"变成噪音（见 golden-and-regression 的稳定契约字段）。

## Expected artifacts
- 决策 trace（结构化，可 diff）
- 规则命中断言
- 计划回归基线（只对稳定字段）

## Examples
Bazel `--explain`：解释某步为什么执行/为什么已是最新。PostgreSQL：`EXPLAIN` 只出计划；`EXPLAIN ANALYZE` 真执行——只读测试用前者。
