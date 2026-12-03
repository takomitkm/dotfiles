# Method: Golden & Regression Testing（黄金输出 / 回归语料）

来源：PostgreSQL 回归测试对 locale/日期/浮点/行序差异的处理、Cedar 的缩减语料入库、SQLite 的 fuzz 语料回灌。见 `sources/prior-art.md`。

## When to use
- 有稳定输出契约：协议、序列化格式、数据库行为、CLI 输出。
- 需要防"以前修过的 bug 复发"。
- 大规模输出无法逐字段手写预期。

## Preconditions
- 输出中有**稳定契约字段**可识别（其余字段需要归一化或排除）。
- 有机制更新基线（人工审后更新，不自动覆盖）。

## Procedure
1. **先找稳定契约字段**：协议字段、错误码、结构化结果。不是"把所有输出做字符串快照"。
2. 归一化：时间戳、地址、随机 ID、行序（排序）、浮点精度、locale/时区。
   - PostgreSQL 明确列出 locale、日期时间、浮点、行顺序、配置参数会造成差异——先归一化再比。
3. 基线首跑**人工审过**才入库（数值域分支的回归参考同理：错值固化=永远假绿）。
4. 失败时输出**结构化 diff**（哪一字段、预期 vs 实际），不只"diff 非空"。
5. 缩减后的随机失败用例 → 回归语料（`templates/regression-case.yaml`），进 CI 常跑集。
6. fuzz 产物（崩溃输入）回灌语料库，随构建重放。

## CI integration
- 回归语料全量：PR（快速增长时按标签分子集）。
- 大语料 + 全矩阵：nightly。

## Limitations
- 基线本身可能是错的（首跑固化的经典坑）——必须人工审。
- 过度快照把合法变化变成噪音：只快照稳定契约，其余用归一化/断言。
- 环境差异（locale、版本、浮点）会伪装成回归——先归因再改基线。

## Expected artifacts
- 基线文件（人工审记录）
- 归一化规则
- 回归语料（最小化、带来源注释）
- 失败 diff 报告

## Examples
PostgreSQL regression：`.sql` + 预期 `.out`，对 locale/日期/浮点/行序做归一化比较。Cedar：缩减后的随机用例入库常跑。
