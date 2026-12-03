# Prior Art：这些方法从哪里来、边界在哪

记录每个来源项目**实际做了什么**、我们借了什么、以及**局限**——避免以后把类比误当成项目实际行为。

证据等级：**Confirmed**＝官方文档/博客/源码明确写了；**Likely**＝二手转述；**Unknown**＝未核实。

---

## Cedar（AWS）—— 差分随机测试（DRT）+ 属性测试

- **实际做法**（Confirmed，AWS Security Blog「How we designed Cedar to be intuitive to use, fast, and safe」+ Amazon Science）：为授权语言建独立可执行模型（spec），用随机生成的请求分别跑模型与生产实现，比较决策；对模型未覆盖处用属性测试；**缩减后的不一致用例收进 CI 语料**。
- **借了什么**：`method-differential-testing.md`、`method-property-based-testing.md` 的"缩减→语料入库"闭环。
- **局限**：DRT 证明"与模型一致"，不证明"模型正确"；模型本身要独立维护。

## OPA（Open Policy Agent）—— 声明式 policy 测试 + 覆盖率 + 防空跑

- **实际做法**（Confirmed，OPA 官方文档 Policy Testing）：`test_*` 规则组织测试，数据驱动/参数化，`--coverage` 覆盖率报告，`--fail-on-empty` 在**没有发现测试**时失败。
- **借了什么**：`method-scenario-and-matrix.md` 的场景/预期分离；`running-tests-and-reflecting/references/ci-hygiene.md` 的"防空跑"（测试名写错/过滤成零个时 CI 仍绿）。
- **局限**：覆盖率是缺口指标，不是正确性证明。

## Kubernetes Scheduler —— 分层测试 + 扩展点契约 + 模拟环境

- **实际做法**（Confirmed，Kubernetes 社区文档 `scheduler_testing.md`）：单元（插件自身）、集成（框架扩展点）、E2E（与 API Server/Kubelet 交互）；**集成测试足够时不强行加 E2E**。`kube-scheduler-simulator`：模拟集群里跑调度，把各插件决策附加到被调度对象上便于检查决策链。
- **借了什么**：`method-contract-and-simulation.md`、`strategy-selection.md` 的分层选择；"决策链可观测"。
- **局限**：模拟环境 ≠ 真实集群（调度时序、资源状态、外部组件差异）；E2E 稀有且昂贵。

## Unleash —— 上下文矩阵 + 未知状态 + 确定性

- **实际做法**（Confirmed，Unleash Docs Playground/Strategy）：Playground 对多 context 值、多环境评估策略并展示差异；不能确定的结果标 `unknown` 而非 `false`；允许覆盖 `currentTime`，用 stickiness 保证同一上下文结果一致。
- **借了什么**：`method-scenario-and-matrix.md` 的三态语义（pass/fail/unknown）与"固定隐式上下文"；`ci-hygiene.md` 的 clock 注入。
- **局限**：Playground 是评估工具，不是全量回归框架；unknown 的判定规则要按项目自定义。

## PostgreSQL —— Regression harness + Isolation Tester + EXPLAIN

- **实际做法**（Confirmed，PostgreSQL 文档 Regression Tests / src/test/isolation/README / EXPLAIN 文档）：
  - 回归测试 `.sql` + 预期 `.out`，**对 locale、日期时间、浮点、行顺序、配置参数做归一化**；
  - Isolation Tester 用 session/step/permutation 描述并发交错，显式测试特定执行顺序与阻塞；
  - `EXPLAIN` 只出计划，`EXPLAIN ANALYZE` **会实际执行**。
- **借了什么**：`method-golden-and-regression.md` 的稳定契约字段与归一化；`method-concurrency-and-state.md` 的交错模型；`method-decision-explanation.md` 的计划/执行分离。
- **局限**：Isolation Tester 依赖可控调度；回归 .out 全量快照的噪音教训（只断言稳定字段）正是我们强调的。

## Bazel —— 决策解释

- **实际做法**（Confirmed，Bazel User Manual）：`--explain` 输出为什么执行/为什么已是最新；`--verbose_explanations` 增加解释细节。
- **借了什么**：`method-decision-explanation.md`"失败时保留决策过程信息"与"断言原因码而非文案"。
- **局限**：解释文本是给人看的，易变；测试断言要落在结构化原因上。

## Linux —— 真实系统行为集成测试

- **实际做法**（Confirmed，man ip-route(8) 与内核 selftests）：`ip route get` 让内核计算目的地址对应的路由而**不实际发包**；net selftests 里有 route_get / policy routing 用例；必要时在 network namespace/容器/VM 里测真实内核行为。
- **借了什么**：`method-contract-and-simulation.md`"依赖 OS 行为时跑真实接口"；`method-decision-explanation.md`"只读查询决策"。
- **局限**：需要 root/namespace 权限；跨内核版本行为可能不同，要在目标环境矩阵里跑。

## AWS IAM Policy Simulator / Azure IP Flow Verify —— 模拟器可信边界

- **实际做法**（Confirmed，AWS IAM 文档 / Azure Network Watcher 文档）：输入假设主体/资源/条件，输出 allow/deny 与**命中的语句/规则**；AWS 明确提示**模拟结果可能与实际环境不同**。
- **借了什么**：`method-contract-and-simulation.md`"断言结果 + 命中规则"与"声明模拟器可信边界"。
- **局限**：模拟器覆盖不了动态条件（会话策略、SCP、资源策略交互）；不能代替真实环境验证。

---

## 使用本文件的方式

- 引用某方法时，先看它在这里的**局限**一段——那是最容易被类比重述的部分。
- 新增来源时同样三行：实际做法（含出处）、借了什么、局限。
- 本文件只记"出处与边界"；方法怎么实施在 `references/method-*.md`，不在此重复。
