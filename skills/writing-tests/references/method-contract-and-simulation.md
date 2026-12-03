# Method: Contract & Simulation Testing（契约测试 / 模拟环境）

来源：Kubernetes 的扩展点契约与 scheduler simulator、AWS IAM Policy Simulator 与 Azure IP Flow Verify 的规则命中解释、Linux `ip route get`。见 `sources/prior-art.md`。

## When to use
- 有**插件系统 / 扩展点 / 回调**：注册、调用、返回值、失败传播、生命周期。
- 决策依赖**外部组件**（API server、kubelet、数据库、真实网络），需要隔离或模拟。
- 需要"给定假设输入 → 决策结果 + 命中规则"的可解释模拟（权限、路由、防火墙）。

## Preconditions
- 扩展点的契约文档化（接口、返回值、错误约定、生命周期）。
- 模拟器与被模拟系统的**差异边界**可声明（哪些能模拟、哪些不能）。
- 有真实系统时，能对照真实行为做差分。

## Procedure
1. **契约测试**（逐项）：
   - 注册：重复注册、缺字段、版本不匹配
   - 调用：正常参数、边界参数、非法参数
   - 返回值处理：合法/畸形/超时/部分结果
   - 失败传播：插件 panic/error 是否被隔离、是否影响其他插件
   - 生命周期：初始化、重载、关闭、并发调用
2. **模拟器测试**：
   - 输入必须**完整描述决策上下文**（缺字段=unknown，不是 false）
   - 断言**最终结果 + 命中的规则/优先级链**
   - 声明模拟器可信边界：哪些条件被覆盖、哪些无法模拟
3. **与真实系统差分**（有条件时）：同一场景模拟 vs 真实执行，比较差异。
4. 依赖 OS/内核行为的（路由、sysctl、netfilter）：在 network namespace / 容器 / VM 里跑真实接口（如 `ip route get` 不发包地查询内核决策），别完全重写内核行为。

## CI integration
- 契约测试（快）：PR。
- 模拟器矩阵 + 真实环境差分：nightly 或专用环境。

## Limitations
- **模拟器 ≠ 真实系统**：AWS 明确提示 Policy Simulator 结果可能与实际不同；断言"模拟结果"时不能声称"生产行为"。
- 模拟器自己也是被测代码，它有 bug 时测试全绿。
- 契约测试只证明"接口按约定工作"，不证明决策正确性（那是 scenario/explanation 的活）。

## Expected artifacts
- 契约测试清单（对应扩展点的每个生命周期点）
- 模拟器输入/预期/命中规则表
- 模拟 vs 真实的差异报告（含未覆盖条件）

## Examples
K8s scheduler simulator：模拟集群里跑调度，把每个插件的决策结果附加到被调度对象上，检查整个决策链。AWS/Azure：给定假设主体/资源/条件，输出 allow/deny 及命中的语句。
