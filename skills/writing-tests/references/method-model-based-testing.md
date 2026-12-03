# Method: Model-Based Testing（模型/状态机测试）

来源：Unleash 的 context/unknown 语义、Kubernetes scheduler 的决策链，见 `sources/prior-art.md`。

## When to use
- 被测对象是**状态机**：缓存、连接池、会话、事务、生命周期、调度轮转。
- 行为依赖操作序列（顺序不同结果不同）。
- 有"模型"可以独立于实现描述期望状态转换。

## Preconditions
- 能画出状态图（状态 + 事件 + 迁移 + 守卫条件）。
- 能定义模型（简化的参考状态机，或性质清单）。
- 能生成操作序列并重放。

## Procedure
1. 列状态与事件（含非法事件：对 wrong-state 的操作必须被拒绝）。
2. 写转换表：`(state, event) → next_state / error`。
3. 生成操作序列：随机 + 手工关键路径（初始化→正常→边界→销毁）。
4. 每步后断言：状态一致、不变量成立、非法迁移被拒。
5. 序列失败时收缩到最短失败序列，存回归语料。
6. 时间相关状态（TTL、租约、心跳）注入 clock，不依赖真实时间。

## CI integration
- 关键路径序列 + 固定种子：PR。
- 长序列 / 多 seed / 交错组合：nightly。

## Limitations
- 模型与实现一起漂移时，模型会"证明"错误行为——模型要独立于实现维护。
- 全状态空间不可穷举：靠序列生成 + 覆盖关键迁移，不追求穷尽。
- 并发状态机还要叠加 `concurrency-and-state.md`。

## Expected artifacts
- 状态图/转换表
- 操作序列生成器（种子）
- 最小失败序列 → 回归用例

## Examples
缓存：get/set/evict/expire 序列，断言容量、TTL、淘汰顺序。调度器：pod 状态机 + 插件决策链（见 decision-explanation）。
