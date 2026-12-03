# 测试策略选择器：先识别对象，再挑方法

`SKILL.md` 的「测试策略选择器」节展开。**方法模块不是清单，是按项目特征组合的策略库**；命中的每个模块都要给出"用/不用"的明确决定，不用就写一句理由。

---

## 一、识别测试对象（可多选）

| 类别 | 典型对象 | 默认先看的模块 |
|---|---|---|
| 数据与纯逻辑 | 函数、算法、解析器、序列化、转换、编码 | scenario-matrix（边界成对）、property-based |
| 决策与策略 | 路由、调度、权限、规则引擎、优化器、配置评估 | decision-explanation、scenario-matrix、differential |
| 状态与时间 | 状态机、缓存、事务、并发、生命周期 | model-based、concurrency-and-state |
| 组件与边界 | 插件、API、IPC、数据库、外部服务 | contract-and-simulation |
| 平台与环境 | OS、内核、硬件、网络、驱动、部署 | simulation-and-oracles、system integration |
| 用户可见行为 | CLI、GUI、浏览器交互、输出与错误提示 | interface contract、E2E（最后手段） |

**分类结果只决定模块选择，不直接决定测试数量。**

## 二、按特征加载模块

| 项目特征 / 任务信号 | 加载 |
|---|---|
| 有明确输入输出的普通逻辑 | scenario-matrix、boundary testing |
| 有规则、策略、条件判断 | scenario-matrix、decision coverage、explanation assertions |
| 有多个策略或配置组合 | context matrix、configuration diff（同属 scenario-and-matrix） |
| 有状态机、计数器、调度轮转 | model-based testing、state transition tests |
| 有独立参考实现或旧版本 | differential testing |
| 有复杂解析、验证、转换 | property-based testing、fuzzing、regression corpus |
| 有插件系统、回调、扩展点 | contract testing、integration testing |
| 有数据库、锁、并发共享状态 | concurrency testing、schedule permutation、race detection |
| 依赖 OS、网络、硬件、真实服务 | system integration testing、simulation harness |
| 有计划生成与执行两个阶段 | planning/execution separation、plan regression |
| 有缓存、构建图、自动决策 | decision tracing、explanation testing |
| 有 CLI/API/UI 交互 | interface contract tests、E2E tests |
| 同机偶发失败或跨机结果不一致 | determinism、environment control、output normalization |

## 三、组合示例

**任务**：给 Rust 缓存系统加过期策略与并发淘汰，并完善 CI。

| 命中 | 模块 | 具体做法 |
|---|---|---|
| 缓存策略（命中/未命中/过期/淘汰/边界时间） | scenario-matrix | 时间点参数化：-1/0/+1 秒成对；每行=一个场景 |
| 状态转换 | model-based | 操作序列（get/set/evict/expire）随机生成，检查不变量（容量、TTL、淘汰顺序） |
| 时间依赖 | determinism | 注入 clock，禁止直接读系统时间 |
| 并发淘汰 | concurrency-and-state | 交错执行 get/set/evict，固定交错顺序而非随机加压 |
| 算法不变量 | property-based | 任意操作序列后：size ≤ cap、无过期项被返回、get 后必有 set 或 miss |
| 旧 bug | golden-and-regression | 缩减后的失败序列存成回归语料 |
| CI | 三档分层 | 快测 PR；并发交错与大规模随机 nightly |

**不加载**：差分测试（没有第二个实现）、模拟器（无外部决策系统）——写一句理由进测试计划。

**反例**：只给 CLI 加一个参数。只加载 scenario-matrix（参数边界 + 错误提示），不加载 DRT、并发、模拟环境。

## 四、三个前置检查（在选模块之前）

1. **项目已有测试基础设施是什么**：先看现有框架、CI、测试风格，不默认为此引入新框架。
2. **现有测试能不能覆盖**：已有测试加一条用例能解决的，不新建模块。
3. **失效模式清单先行**（`failure-modes.md`）：模块是"怎么测"，清单是"测什么"；没有清单的模块选择等于凭想象。

## 五、验收：选择器的产物

一份测试计划（`templates/test-plan.md`），必须包含：
- 对象识别（可多类）
- 命中模块 + 每个模块的"用/不用 + 理由"
- 无效或不适用的模块显式列出（如"差分测试——无第二实现"）
- 分层安排（PR / 扩展 / nightly）
