---
name: writing-tests
description: Use when writing unit tests or regression tests, designing a test suite or test plan, building fault-injection tests (crash, power loss, I/O error, OOM), writing assertions or invariants, parameterizing test cases, or writing a reproduction test case for a bug before fixing it. Triggers include: 写单元测试, 写回归测试, 做故障注入测试, 给 bug 写复现用例, 设计测试分层, 决定测什么和怎么断言.
---

# Writing Tests（写测试）

## Overview

**核心原则：测试的价值 = 失效模式清单的覆盖率 × 断言抓住失效的概率。** 先把"会怎么坏"列全，再让每一条坏法有归属（一个用例，或一个记录了理由的"明确不测"决策）；断言不预测具体结局，只断言结果落在合法结局集合内。SQLite 以约 600:1 的测试代码比、多套独立 harness 与源码级故障注入买到高可靠——这套方法对任何持久化/IO 系统可迁移，本文与 `references/` 下的四个文件是它的通用化版本。

主流程五阶段：**失效模式清单 → 分层设计 → 故障注入 → 断言与不变量 → 参数化与补全**。每阶段末尾有可检查清单；深挖内容在 references，按需读取。

## Iron Law

```
任何测试用例必须绑定失效模式清单中的一条，且你必须见过它红一次。
绑定不了清单 = 随手写的测试；从没红过 = 你不知道它失败时长什么样。
故障注入测试另有硬门槛：注入关→绿、注入开→红，红绿闭环后才算注入生效。
红必须是断言红，不是编译红——制造红的方式见下。
```

**revert 方式决定红的真假**（source: magpie WM_ACTIVATE mend 复盘，2026-12-04）：制造 red 时删符号、清空文件、注释掉整个函数，得到的是 `build failed`/`undefined`——**那不是断言红**，只证明"代码没了测试编译不过"，不证明测试抓住了行为缺陷。正确的 revert 是**禁用行为、保留符号**：条件改恒假（`if false && ...`）、返回值改成不变式外的值、调度关掉——代码照常编译，测试因断言失败而红。判据：红那次输出里出现 `--- FAIL: TestX` 而非 `build failed`/`undefined`；revert 出编译红 = 没做 revert-fix。

## When to Use

- 给新功能/新模块写单元测试或回归测试。
- 设计测试分层、选 harness、决定"测什么、不测什么"。
- 做故障注入测试（崩溃/掉电、I/O 错误、OOM、复合失败）。
- 给一个 bug 写复现用例（修复前先红、修复后绿）。
- 评估现有测试套件是否够用（覆盖口径、断言强度）。
- 改动作用在"包怎么被消费"（构建选项、导出头文件、ABI/符号可见性）时，从消费者视角验证。

不适用：跑测试与失败后的根因调查（→ `systematic-debugging`）；声称完成前的验证（→ `verification-before-completion`）。

## 测试策略选择器（入口：先识别对象，再挑方法）

**不从"我会哪些测试方法"出发，从"被测对象是什么、会怎么坏"出发。** 同一任务可命中多类；模块按命中**叠加**，不是互斥单选。

### 第一步：识别被测对象（可多选）

| 类别 | 典型对象 | 先看 |
|---|---|---|
| 数据与纯逻辑 | 函数、算法、解析器、序列化、转换、编码 | scenario-matrix、property-based |
| 决策与策略 | 路由、调度、权限、规则、优化器、配置评估 | decision-explanation、scenario-matrix |
| 状态与时间 | 状态机、缓存、事务、并发、生命周期 | model-based、concurrency-and-state |
| 组件与边界 | 插件、API、IPC、数据库、外部服务 | contract-and-simulation |
| 平台与环境 | OS、内核、硬件、网络、驱动、部署 | simulation、system integration |
| 用户可见行为 | CLI、GUI、浏览器交互、输出与错误提示 | interface contract、E2E（最后手段） |

### 第二步：按特征加载模块

| 项目特征 / 任务信号 | 自动加载 |
|---|---|
| 有明确输入输出的普通逻辑 | scenario-matrix、boundary testing |
| 有规则、策略、条件判断 | scenario-matrix、decision coverage、explanation assertions |
| 有多个策略或配置组合 | context matrix、configuration diff |
| 有状态机、计数器、调度轮转 | model-based testing、state transition tests |
| 有独立参考实现或旧版本 | differential testing |
| 有复杂解析、验证、转换 | property-based testing、fuzzing、regression corpus |
| 有插件系统、回调、扩展点 | contract testing、integration testing |
| 有数据库、锁、并发共享状态 | concurrency testing、schedule permutation、race detection |
| 依赖 OS、网络、硬件、真实服务 | system integration testing、simulation harness |
| 有计划生成与执行两个阶段 | planning/execution separation、plan regression |
| 有缓存、构建图、自动决策 | decision tracing、explanation testing |
| 有 CLI/API/UI 交互 | interface contract tests、E2E tests |
| 偶发失败或跨机结果不一致 | determinism、environment control、output normalization |

### 第三步：组合，不是单选

示例（Rust 缓存 + 过期 + 并发淘汰 + CI）：scenario-matrix（命中/未命中/过期/淘汰/边界时间）+ model-based（操作序列状态转换）+ property-based（容量/TTL 不变量）+ concurrency-and-state（交错淘汰）+ golden-and-regression（旧 bug 语料）+ 三档 CI。**不加载**差分（无第二实现）、模拟器（无外部决策系统）——不用的写一句理由。

**三个前置检查**（选模块之前）：① 项目**已有**测试基础设施是什么（不默认引入新框架）；② 现有测试加一条用例能否覆盖；③ 失效模式清单先行（`references/failure-modes.md` 管"测什么"，模块管"怎么测"）。

完整决策表、组合示例与产物要求：`references/strategy-selection.md`；方法模块统一格式（When/Preconditions/Procedure/CI/Limitations/Artifacts/Examples）见 `references/method-*.md`；可直接复制的产物模板在 `templates/`；各方法的出处与局限在 `sources/prior-art.md`。

## 主流程

### 阶段 1：失效模式清单（威胁建模）

**产出物：一张风险登记表**——每行 = 失效类别 / 机制 / 触发事件 × 受影响状态文件 / 结果类别 / 风险轴 / 注入手段 / 观察什么。设计测试前先做，这是全流程的地基。

1. 列出持久化状态家族（主文件 + 日志/影子副本/元数据等每个辅助文件）与各自恢复角色；抄录文档"声称安全"的承诺作对照基线，并单列"明示不安全/未定义"。
2. 按 8 大类枚举失效：失控写入 → 并发与锁 → sync/flush 失败 → 硬件与底层设施 → 同地址空间破坏 → 环境非标 → 配置自伤 → 自身 bug 历史账目。
3. 每条标注结果类别：损坏 / 丢持久性 / 假性损坏误报 / 泄漏无丢数据 / 错误码质量（"允许丢持久性但不允许损坏"这类语义细分要写进条目）。
4. 每条标注环境/配置风险轴（flush 级别、块/页/扇区、缓存、并发形态、文件系统、版本/平台/编译器、设备特性声明）；要组合展开的轴写成矩阵。
5. 采集使用端误用：现场断电、拔设备、备份时机、绕过系统直读文件、第三方关闭共享资源。
6. 每条配注入手段与观测器（结构完整性检查、内容指纹、泄漏计数、错误码/文本断言）。
7. 排序：先基线（声称安全区），后复合失败，最后窄竞态与单字符边界值。
8. 每条写"合法结局集合"而非具体预期（掉电后 ∈ {全做完成, 全回滚}；OOM 后 ∈ {正确结果, 资源错误}）。
9. 决定"不测什么"并记录理由；排除项标"排除"，不删除。**"不测"的证据是已有测试的覆盖面，不是"我觉得够了"**：指出覆盖它的测试名与它实际断言了什么（source: magpie WM_ACTIVATE mend 复盘，2026-12-04——异步 `InvokeAsync` 一跳本可写 fake 测试，但上游 `TestRestartedWindowIsDrawn` 已用真进程 + PrintWindow 验渲染，重复 fake 测试只会多一份测不到真问题的绿）。
10. 清单头部放"注入有效性对拍"前置检查——没有它不得开始写用例。

✅ 检查：每个状态文件有名字和角色；覆盖全部 8 类；无一条缺结果类别；每行都有"注入手段 + 观察什么"两个字段；每项排除有一句理由；头部有红绿对拍前置项。

> 20 条通用失效模式总表、"声称安全"基线 10 条、SQLite 8 大类 22 条实例对照（含 9 个历史损坏 bug 全账目与版本号）、风险轴矩阵、静默失败面与失败分类学：见 `references/failure-modes.md`。

### 阶段 2：分层设计

**产出物：测试需求表 + 组织结构决策**（从失效推用例，不从功能想象推用例）。

1. 写出部署形态清单（编译产物、配置开关、目标平台）——至少一层测试打在最终交付物上（Test what you fly）。
2. 估算测试投入配比并与 600:1 基准对照；明显偏低要写明理由。
3. 列测试入口约束：只暴露哪些公开接口/导出符号（决定用例走 API、声明式接口还是组件）。
4. 把失效清单逐条转测试需求：每条 ≥1 个用例或 1 个"明确不测"决策；检查故障三件套（OOM / I/O 错误 / 掉电-崩溃）齐备。
5. 按层级决策表选类别：常规功能=参数化用例×配置矩阵；结果正确性=golden 对拍/metamorphic；异常路径=注入循环；健壮性=fuzz；畸形文件=三类字节改动；边界值=两侧成对；并发=专项压力；性能=基准；稳定性=soak 档。
6. 模块 × 配置正交：一个测试文件 = 一个模块，头部声明适用条件；同一用例集跑配置矩阵，不为每种环境复制用例。
7. 命名与输出约定：测试名编码"组.序号.循环轮次.子步骤"（+ 失败模式 + 失败点 N）；错误行加可 grep 前缀；退出码协议；日志头尾打印被测版本指纹并交叉核对。

✅ 检查：每条失效需求有测试类别归属；模块适用条件已声明；测试名挂了能从名字复现；输出机器可解析。

> 23 行测试层级决策表、四大 harness 分工与规模数字、veryquick/发布矩阵/rc 分档、golden-file 全格式、生成式用例配方、fuzz 用例组织：见 `references/test-design-playbook.md`。

### 阶段 3：故障注入

**产出物：可运行的注入基建 + 注入用例**。故障三件套（OOM / I/O 错误 / 掉电-崩溃）是"可靠"定义的一部分，不是可选项；恢复路径自身（日志回放、修复工具）也要挨打。

1. 四类注入的一句话模型：崩溃 = 子进程承载 exit + sync 时刻对内存写日志随机裁决（落盘/丢失/扇区垃圾）；I/O 错误 = 计数器在资源边界注错（pending 倒数 + persist 持续）；OOM = 替换分配器倒计时；复合 = 恢复路径上再注入。
2. 在资源边界/抽象层注入，不改业务代码；注入代码用编译开关圈死，生产构建零开销。
3. **"第 N 次失败"遍历代替随机轰炸**：N 从 1 递增，某轮没触发任何故障自然停止（不预知故障点总数）；顺带测出"这段代码有多少个故障点"。
4. 瞬态/持续双档都跑（显式传参，别依赖默认——不同驱动默认值可以相反）。
5. 强制踩进危险区：数据量 > cache、跨扇区写、多文件事务、日志模式切换——主动制造，不等它偶尔发生。
6. 快照原语：把"状态全家"（主文件 + 日志，通配必须含日志）存/恢复，让每个故障点从同一状态出发。
7. 确定性：seed 三件套（显式 seed=消耗固定数量随机数、每轮 PRNG 存档/恢复、测试名带轮次）；(操作序列, 故障点参数, seed) 三元组固定 ⇒ 终态确定。随机性只扩覆盖面，不决定结果。
8. **红绿校准（Iron Law 的注入版）**：先在"确定失败的注入点"上对拍——注入关→绿，注入开→红；两步都成立才算校准完成。崩没崩/失败计数本身就是断言。
9. 每组收尾：结构完整性检查 + 资源归零断言。
10. 已知"上层合法吞错点"进 exclude 表 + 注释；系统性失败（某 N 起全挂）先查吞错点移位。

✅ 检查：三件套各至少一条用例；瞬态/持续都跑过；注入生效有断言（崩溃消息/失败计数>0）；每轮收尾有 integrity_check + 资源归零；测试名能复现；至少一条复合失败用例。

> 崩溃 VFS 完整机制（write-list 裁决、IOCAP、crashsql）、I/O 错误计数器与 do_ioerr_test、OOM 分配器与判定四条、faultsim 注册表、快照原语、21 条可迁移设计模式、自建最小配方 14 步：见 `references/fault-injection-mechanisms.md`。

### 阶段 4：断言与不变量

**产出物：每类故障的合法结局集合 + 固定收尾断言**。

1. 先选 oracle 路线：跨实现对拍 / golden-file+哈希 / 蜕变关系 / 健壮性属性（不写期望值）——可叠加。
2. **断言不变量集合，不断言具体结局**：白名单首项 = 无故障正确结果；无故障 ⇒ 精确等于首项；有硬故障 ⇒ 落在白名单内但不得是首项。
3. benign 分账："允许失败的探测性调用"单独计数，断言口径用 硬失败 = 总失败 − benign。
4. 指纹断言：状态指纹（count+md5 类摘要，非全量快照）测试前后各取一次；大输出用渲染规范化 + 排序归一 + 哈希，保留"阈值调 0 看明文"的调试退路。
5. 每轮注入后例行跑结构自检（integrity_check 类，期望值字面量 "ok"）；每组收尾跑资源零值断言（fd/内存/引用计数）——**异常之后也不许泄漏**。
6. 期望值跟契约走：不确定的输出只断言存在性/集合；配置变体下预期不同要显式写；引擎/版本差异用条件记录 + 等价群组固化。
7. 有效性自证：变异测试抓 survivor（幸存者 = 补测试或删代码，**但先判等价变异体**——改了源码而行为不变的变异体任何测试都杀不掉，处置应是记录豁免而不是硬凑用例）；双跑对拍（开/关优化、插桩轮 vs 交付配置轮、宏三形态）输出必须一致——差异即 UB 或编译器 bug 信号。
8. 封死非确定性再写蜕变/对拍检查：非确定函数黑名单、粘性开关、超时与资源上限。
9. **被测代码自带防抖/节流窗口时，测试必须等窗口**（source: magpie WM_ACTIVATE mend 复盘，2026-12-04）：生产端 150ms 的 holdoff 会把测试里连发的第二次激活静默吃掉，测试自己变成 flaky 源。两种处置：轮询等标志释放（`waitHoldoff` 模式，上限要写死），或注入可控时钟。**别用 `sleep` 拍脑袋等一个"应该够了"的时长**——上限轮询失败要 `t.Fatal`，把"没等到"变成断言失败而不是偶发红。

✅ 检查：每类故障有白名单且首项=无故障正确结果；0 故障基线轮是绿的；收尾断言（integrity_check + 资源归零）每轮都跑；关键断言经受过变异或红绿验证；失败输出自带实测值。

> 六类不变量家族总表、oracle 四路线、指纹/蜕变/泄漏/错误行为不变量全解、红绿验证与变异测试、失败定性四分法：见 `references/invariants-catalog.md`。方法学的外部出处（oracle 七策略、metamorphic、property-based 与收缩、delta debugging、等价变异体、SQLite 四套 harness、fuzzing 语料）：见 `references/testing-methods-external.md`。

### 阶段 5：参数化与补全

**产出物：可长期维护的套件与沉淀闭环**。

1. 用例 × 参数矩阵放大：运行时配置（编码、页/块大小、日志模式、线程模式）× 故障维度（transient/persistent × 故障类型 × 失败点 N）——用例数 ≠ 执行数。
2. 生成式用例：恒定种子 PRNG + 模板（随机重排/随机列子集/随机 WHERE/随机字符串/随机标识符 5 个子程序）；小值域；每条写操作后跟验证读；种子固定则语料可重新生成、可 diff。**再上一级是 property-based**：断言"性质"（不变量/关系）而不是具体期望，由生成器产输入、发现反例后**收缩（shrink）到最小反例**——它和本阶段的"生成式用例"是一体两面：前者给覆盖面，收缩给可调试性（出处见 references/testing-methods-external.md §3）。
3. 语料分层：特性定点 / 结构不变性（×CREATE/DROP INDEX 循环）/ 随机覆盖 / 大规模组合。
4. 回归纪律：**bug 不算修好，直到会展现它的新用例进套件**；bug 复现脚本永久留在测试文件里并注释当年故障机理。
5. fuzz 产物回灌：interesting 用例（展现前所未见行为的）收进用例库随常规测试重跑；用例库带 id/描述/可检索/可分片。
6. 档位节奏：quick（分钟级全覆盖，提交前）日常跑；fast/test/soak 分档 preset；发布前全集 × 多平台 × 多编译配置，两行总汇（失败数/总数/时长/版本 ID）记入 checklist（人工在环）。你的 GitHub Actions 全量矩阵怎么映射到这些档位，见姊妹 skill 的「落地对照：GitHub Actions 全量 CI」节。
7. 环境性失败与代码失败分开统计；失败与缺席写明，不静默丢点。

✅ 检查：配置矩阵至少正交两维；每个已修 bug 有对应回归用例；fuzz/探索产物有回灌通道；提交前档位 < 分钟级；验证矩阵的失败分账有注明。

> 投入配比基准、用例编写惯例、基准纪律、fuzz 容器与复合输入、34 步设计清单：见 `references/test-design-playbook.md`。

### 消费者工程实测（改动作用在"包怎么被用"时；来源：leveldb #1387 复盘）

适用：改的不是库内部行为，而是**别人怎么用这个包**——构建选项/宏、导出的头文件、ABI/soname、安装布局、符号可见性、CMake 作用域。这类主张的裁判不在库自己的测试套件里：库内 200 个用例全绿，既证明不了"消费者不会受影响"，也证明不了"消费者会受影响"。

1. 造一个**最小消费者工程**，按上游真实被用的方式接入（`add_subdirectory` / `FetchContent` / `find_package`），里面放两个 target：一个**兄弟 target**（只证明自己的编译环境没被动过）和一个**争议面 target**（真正碰到争议点的代码：`typeid`/`dynamic_cast`、异常抛出、符号引用、头文件包含）。
2. 四相矩阵，每相留 rc 与关键原文：
   - **A 基线**：上游原样 → 期望的症状必须出现（链接失败/编译失败/运行错值），这是红。
   - **B 污染/泄漏检查**：读消费者自己的 `compile_commands.json`，逐条看兄弟 target 与消费者 target 的编译命令行有没有被塞进库的 flags。**"作用域泄漏/全局污染"这类主张必须由这条命令行原文裁决，不许靠读 CMakeLists 猜。**
   - **C 修好 + 显式 opt-in**：构建、链接、运行都要有可核对输出（打印一行能对拍的字）。
   - **D 修好但默认**：必须与 A 同症状 ⇒ 证明默认 ABI/行为没变。只给 C 不给 D，等于没证明"默认不受影响"。
3. 判据：只有**消费者自己的那条编译/链接命令行**变了，才算效应；库的 target 内部变了不算。
4. 别让消费者工程自带假象：父工程里不要设会向下传播的 `CMAKE_CXX_STANDARD` / `CMAKE_CXX_FLAGS`（实测反面：给消费者工程设 C++11，传播进 leveldb，C++17 代码直接编不过，四相全挂——错的是夹具不是补丁）。消费者工程越"空"越可信。
5. 记录形态：PR 正文/README 里贴 A/B/C/D 的 rc 和命令行原文，不写"已验证"三个字结案。

反例（2026-11-14，leveldb）：fork README 断言"上游全局改写 `CMAKE_CXX_FLAGS` 会把 RTTI/异常从**消费者自己的** target 剥掉"。库内测试一直全绿，没人质疑；消费者工程 B 相 5 分钟证伪——兄弟 target 的命令行里根本没有 `-fno-rtti`/`-fno-exceptions`，`CMAKE_CXX_FLAGS` 在 `add_subdirectory` 子作用域里不会回传父目录。真实症状只是"没法给库开 RTTI"，与"污染消费者"是两回事。教训：**库内全绿测不到消费者视角**；作用域/传播类主张必须由消费者工程裁决，README/PR 里的因果描述要跟着改。

✅ 检查：A 红、D 红（与 A 同症状）、C 绿且输出可对拍、B 有命令行原文；消费者工程里没有向下传播的 `CMAKE_*` 设置；文档里的因果描述与 B 相结论一致。

### 移植/照搬既有实现时的失效清单（来源：magpie plugins #1863、leveldb #1387/#1385、memsearch #856–#859 复盘；外部依据见 references/porting-pitfalls.md）

适用：把一个已经跑通的实现（函数、读取器、测试套件、适配层）从 A 场景搬到 B 场景——同仓不同模块、不同插件包、不同平台、不同 harness。这类改动的危险不在"写得对不对"，在**"照搬的东西前提还成立吗"**；自查和绿测试对假设层面的错完全无感。

1. **前提清单先行**。抄之前写下原实现依赖的每条前提（输入是文件还是目录、是否存在竞态、平台/编码/路径语义、调用方是否保证顺序），逐条核对新场景。形状相同 ≠ 语义相同。
   - 实弹（#1863）：IDE 读取器的判据是 `existsSync(stateFile)`——单文件，成立；照搬到 Desktop 的 store（一个**目录**，里面有 `Local State` 与 `secretStorage`）就宽了：文件夹在 ≠ store 在。维护者一句 "offer the method only when `Local State` and `secretStorage` exist" 点破。
2. **同一谓词只留一处**。移植后常见两处各写一遍（新模块的 offer 判据 + 实际读取判据），随后漂移。→ 抽成一个函数（如 `desktopStoreThere`），两处都引用；提交前 grep 该条件的副本。
3. **注释跟着结构走**。照搬时把原实现的注释一起抄来，改了顺序/结构只改一处，另一处成谎言。→ 注释不重复列举事实，指向单一来源（"见 `methodsNow`"）。
4. **测试也移植，但要重做红绿校准**。移植来的测试在原场景是红的（有故障注入/变异证据），在新场景可能只是"恰好绿"。→ 每条移植的测试都要在新场景亲手弄坏一次，确认会红。
   - 实弹（#1863）："只在变化时重读"的测试只验了"变了能读到新的"，没验"没变不重读"——删掉缓存照样绿。维护者要求"数 unprotect/decrypt 次数"，改成计数断言（1/1/2）后才守得住。
5. **平台语义差异逐项对照**：路径分隔符（Windows \\ vs POSIX /）与大小写（Windows 默认不敏感，POSIX 敏感）、行尾（CRLF/LF，git 的 `core.autocrlf` 决定检出时给哪种）、编码（Windows 有“活动代码页”这回事，本机 ACP=936 时 `open()` 默认按 GBK 读，必须显式 `encoding='utf-8'`；代码页之间互转会丢字或改字）、**文件系统的目录列举顺序没有跨平台保证**（NTFS 上恰好按名，ext4 不保证——**依赖目录顺序的测试会在一个平台上假绿**，实弹 #1863 的 tie-break 测试：维护者实测“去掉 tie-break，Windows 上不红（NTFS 本来就按名列），WSL 上红（ext4 先列 s.enc）”）、保留设备名（Windows 的 CON/NUL/COM1 在 POSIX 上是普通名）、锁与共享语义、时间精度。移植代码前把这些列成对照表，而不是靠“应该差不多”。
6. **依赖/harness 差异**：原实现用的运行时能力在新环境可能没有（`bun:ffi` 只在 Bun；`node:sqlite` 要 Node 22+；PowerShell 5.1 vs 7 的默认编码）。→ 把这类能力做成**可注入的缝**（如 `unprotect` 参数），测试用假实现，生产用真实现；不要为了移植引入只在一边能跑的分支。
7. **归属与出处**。搬别人的代码/提交时保留原作者（cherry-pick 或 author=原/committer=你），正文写清"哪些是原提交、哪些是我新增"，否则既丢贡献记录又误导 reviewer。
8. **别整文件替换**。把目标文件换成"上游修好的版本"会静默抹掉目标版本独有的功能（本机 memsearch 案例：`taskkill /T`、Windows 路径切分、stdin 走 prompt 等全没了，且无任何报错）。→ 锚点定位 + 就地改，改完逐字节比对原有功能是否还在；判定"未修复"时要认多种写法。
9. **移植后跑原场景的回归**。新场景绿不算数：原实现的服务对象（其他插件/其他调用方）必须仍然绿——共享文件常有"多份拷贝必须逐字一致"的不变量测试（grep `tests/` 里 assert 同一内容的）。

✅ 检查：每条前提有核对结论；核心谓词只有一处定义；移植来的测试都亲手弄坏过一次；平台差异有对照表而非假设；依赖差异走注入缝；原作者归属保留；原场景回归绿。

> 外部依据与可引用原话（克隆检测的风险、SQLite 跨平台测试复用的做法、Windows 平台语义与代码页、git 行尾规则、移植 vs 重写的取舍）：见 `references/porting-pitfalls.md`。

### 数值/仿真域分支（与五阶段并行）

适用：仿真/数值计算工具（FDTD/EME/FEEM 类求解器，任何"结果=连续量"的系统）。判定语义从"布尔通过"变成"容差内一致"，五阶段骨架不变，替换件如下（来源：Lumerical/Ansys 官方 QA 与收敛测试方法论）：

1. 失效模式清单的数值版 = **误差源清单**：每个让结果偏离真值的来源单独一条，注明机制、缓解、代价（FDTD 官方 9 项：PML 距离/PML 反射/网格色散/阶梯效应/材料拟合/时间步长/非均匀网格/源反射/监视器插值；EME 加纵向 cell 数与本征模数）。
2. oracle 加一类：**物理/数学不变量**——任何合法输出都必须满足的硬约束（无源性、互易性、守恒律）。违反=必是 bug 不是精度问题，可做成布尔断言，与容差断言并存。
3. 收敛测试设计 = 参数扫描版红绿：每参数走 N 步，Δσ(i) 量化"与上一步的差"，趋平即该参数收敛；**贵参数留最后，粗网格先筛便宜参数**；有解析解（Mie 类）先对拍解析解标定整体误差。
4. regression 参考文件首跑自动固化（Lumerical `<element>_stat_refdata.mat` 机制）——**首跑结果必须人工审过才能当参考**，否则错值被永久固化。
5. 收敛测试的产出是**资源决策**（哪个参数值得加精度：EME 算例里模数误差 <0.015% 不用加、网格误差 2% 才该加），不是全绿徽章。

✅ 检查：误差源清单逐条有扫描安排与代价标注；至少一条物理不变量布尔断言；解析解对拍先于参数扫描；参考文件生成前有人工审。

> 误差源清单 9 项全解（机制/缓解/代价表）、oracle 参考值四来源与信任等级、Δσ 公式与步数选法、容差断言写法、SQLite↔Lumerical 同构映射表：见 `references/numerical-domain.md`。

### 评审者视角预审（对外提交前；来源：memsearch #833/#834 被维护者抓出 11 条的复盘）

五阶段保住"设计时想得到的失效"，抓不住**审阅者拿着 diff 问"如果端点回答 X 会怎样"**的那类。提交前按六个形状自审一遍——前五个是 #833/#834 上真实中弹的，第六个来自 magpie plugins #1863（2026-12-02）：

1. **生命周期/真实运行时**：fake client 单测看不见事件循环轮换、连接池绑死死循环这类伤（实弹：缓存 embedder 跨 asyncio.run() 复用，High）。→ 至少一条真 runtime 集成用例，fake 只测逻辑。
2. **组合缝隙**：两层各自绿 ≠ 叠加绿（实弹：BM25 在整表匹配而行按 base 过滤，跨 base 污染）。→ 每个"过滤×缓存×排序"组合点造一条跨层场景。
3. **对抗输入进错误路径**：垃圾输入（null/数组/字符串行、非 JSON 的 200）要喂进**错误处理器自身**——炸点常在 except 块里二次引爆。
4. **对应关系断言**：重排/过滤后 `documents[i]` 与候选不再对位（实弹：rerank 重排后打印的分数是别人的）。→ 造"重排必然发生"的用例（分数各异），显式断言下标-实体对应。
5. **缺席类（测试原理上测不到，只能审出来）**：宣传的功能必须有断言它的测试（claimed = tested，实弹：Bearer 鉴权是头号功能却无测试）；降级/丢弃不许静默（部分打分候选被丢）；协议字段按规范回显；死代码删。
6. **同一事实的副本漂移**（实弹 #1863 两处）：一个概念被两处独立实现/表述，改一处另一处腐烂，而且测试永远测不到"两处不一致"。
   - **谓词副本**：同一个判断（"这个 store 在不在"）在 offer 判据与 reader 里各写一遍。实弹：reader 判 `Local State`+`secretStorage` 都在，offer 判据只判文件夹在——维护者一句"offer the method only when `Local State` and `secretStorage` exist"点破。→ 一个概念只允许**一个函数**回答，两处都引用它；提交前 grep 该条件的所有副本。
   - **注释副本**：同一顺序/位置在 `methodsNow` 旁和 getter 旁各写一遍注释，改顺序只改了一处。→ 注释不重复列举事实，改为"见 `X`"指向单一来源；改结构时 grep 这句话的所有出现。
   - **从别处抄来的模式**：照搬既有实现（如从 IDE 读取器抄到 Desktop 读取器）时，模式的前提可能变了（单文件 → 目录、`existsSync(file)` → 要判目录内容）。→ 抄之前先写下"它依赖哪些前提"，逐条核对在新场景是否成立；形状相同不等于语义相同。

**操作层教训**：平台缝隙做成模块常量再打桩（patch `os.name` 会炸 pathlib 这类按调用时分派的机制）；lint 双关 check+format，`noqa` 只许对已启用规则用（RUF100 反咬）；环境噪声与代码失败分账——干净树对拍证明环境性、双平台跑、Linux/CI 为裁判；WSL/容器是本地 Linux CI 的廉价复现。

✅ 检查：六个形状逐条有归属（用例或记录理由的排除）；每个对外宣传的功能点能指出断言它的测试名；所有降级路径可观察；每个核心谓词只有一处定义（grep 确认）。

### 战役级分支（多平台/多配置验证战役）

适用：跨 OS/文件系统/运行库/配置矩阵的大规模验证。单测纪律照旧，叠加战役层规则（来源：leveldb-validation SOP v1.2 的方法论沉淀）：

1. **结论边界预注册**：开跑前书面声明整场战役"能声称什么、不能声称什么"；结论分四层（API 兼容性 / 功能+崩溃恢复 / 模型内掉电一致性 / 实际硬件掉电），**下层 PASS 不混加进上层**——模型测试替代不了真实事件（掉电模拟≠真机掉电，列为外部补验）。
2. **准入门禁先行 + 红例**：正式层级前先过准入卡（运行库/Env 探针 + 最小 DB smoke），准入未闭合后续全 BLOCKED 但仍归档；**给门禁本身造红例**（故意链接缺失符号、sync 实现为空操作）验证它能拦——没被验证过"能红"的判定器，它的 PASS 无效。
3. **故障保真度声明**：每个故障模型标注"近似哪个真实事件、不覆盖什么、由什么补验"（强杀 VM ≠ 掉电；普通块盘证明不了 NAND；单机不证明 HA）。
4. **掉电 oracle 三细则**：恢复前不许调修复工具（先观察裸恢复，修复会掩盖语义）；每条操作的完成 ACK 先持久落 oracle 记录再发下一条；单顺序 writer 当持久性基线，并发另设 case 不强行解释。
5. **PRNG 可移植性**：宣称逐字节复现时不得依赖跨标准库不稳定的 `uniform_int_distribution`——固定算法+显式实现，算法名写进记录（seed 三件套只管种子，分布函数本身也要显式）。
6. **验收 = 支持等级**：每个配置收尾输出分级结论（compat-only / functional / process-crash / power-model / unsupported / blocked），不是通过数；结果落八态状态机（FAIL_HARNESS 一等公民、NEEDS_PORT 不算已测、"完成"允许保留 BLOCKED 但须公开计数）。

✅ 检查：开跑前有书面结论边界；准入卡有红例；每个故障模型有保真度标签；掉电用例先测裸恢复；PRNG 算法显式；验收产出是支持等级不是通过率。

> 四层结论表、八态状态机全表、准入卡完整卡面、母盘不可变纪律、红例思想总结：见 `references/campaign-discipline.md`。

## Red Flags

- **"测试全绿 = 质量好"**：没红过的测试证明不了任何事（假绿）；先红绿校准。
- **revert 出编译红**（`build failed`/`undefined`）当成"见过红"——那只证明代码没了；revert 必须禁用行为、保留符号（见 Iron Law 下节）。
- **被测代码有防抖/节流，测试却连发不等窗口**——第二次触发被静默吃掉，测试自己成了 flaky 源；轮询等标志释放，别 sleep 拍时长。
- 断言写具体值而不是合法结局集合——掉电后到底"应该"恢复到哪一步没人知道，断言只能落在 {全做完成, 全回滚}。
- 把丢持久性当损坏、把文档化怪癖当 bug——失败先定性（四分法）再动手。
- 随机轰炸代替 N 次遍历；只跑单次失败不跑持续失败。
- 快照只拷主文件不带日志（热日志状态丢失，恢复测试全失真）。
- 查泄漏前没关 lookaside 类对象池（池遮蔽账目，工具看不见）。
- 依赖驱动默认值（如 persist 默认值在不同驱动层相反）。
- 环境性失败混进代码失败统计（"9 个失败"不注明是缺数据）。
- harness 不加固就开始 fuzz——收获的全是 harness 层假阳性。
- 基准偷偷降 durability（构建时设削弱保证的选项）；报告静默丢点。
- 测试入口与被测面不匹配：导出面只够组件级却想直接测内部类。
- "fake 全绿就提交"——异步生命周期、真实 HTTP 栈只有真 runtime 集成能测（memsearch #834 High 实弹）。
- 宣传的功能没有断言它的测试（claimed ≠ tested）；降级/丢弃静默发生。
- **"库自己的测试全绿"当成包消费面证据**——作用域/ABI/构建开关类主张要消费者工程裁决；消费者命令行原文才算数。
- **照搬一个已跑通的实现，却核对不了它的前提**（单文件 vs 目录、平台路径/编码语义、目录列序）——形状相同不等于语义相同；移植来的测试没在新场景亲手弄坏过，等于没测。

## Rationalization 表

| 借口 | 现实 |
|---|---|
| "测试永远绿，说明代码没问题" | 注入没生效也是永远绿。先做红绿校准，再谈覆盖。 |
| "这个 bug 太 obscure，不可能复现" | 官方 9 个损坏 bug 全部极 obscure，其中一个是单字符边界值（< vs <=）被定制 fuzzer 命中 assert 发现。窄竞态要打窄窗口，不靠运气。 |
| "写测试太花时间" | 基准 600:1；测试是改动速度的杠杆，不是税。 |
| "环境缺数据，这 9 个失败先跳过" | 分账统计（147/147 vs 147/138），别把环境问题算到代码头上，也别静默丢点。 |
| "随机多跑几轮总能撞上" | 撞上了也不可复现。N 递增遍历 + seed 三元组，覆盖穷举且结果确定。 |
| "错误点 N 挂了是误报，上层本来会吞" | 跑出来的知识进 exclude 表 + 注释，不是删用例。 |
| "故障注入基建太重，搭不起来" | 最小内核 = 计数器 + 遍历循环 + 一次红绿校准（`fault-injection-mechanisms.md` 第 11 节）。 |
| "失效模式清单太麻烦，直接写用例吧" | 不列清单 = 覆盖靠想象。SQLite 是从 8 大类 22 条失效反推测试需求的。 |
| "以后再补回归用例" | bug 不算修好直到用例进套件；复现脚本永久留档。 |

## Quick Reference

| 要做的事 | 原语/模式 | 详见 |
|---|---|---|
| 列"会怎么坏" | 20 条失效模式总表 + "声称安全"基线 | `references/failure-modes.md` |
| 选测试类别 | 23 行层级决策表 | `references/test-design-playbook.md` §2 |
| 组织与命名 | 模块=文件 + 适用条件声明 + 名字编码参数 | `references/test-design-playbook.md` §4 |
| 正确性对拍 | prototype→completion→validation + hash-threshold 10~20 | `references/test-design-playbook.md` §5 |
| 崩溃/掉电注入 | 子进程 + write-list + sync 裁决（IOCAP 换路径） | `references/fault-injection-mechanisms.md` §2 |
| I/O 错误注入 | pending/persist 计数器 + N 次遍历 | `references/fault-injection-mechanisms.md` §3 |
| OOM 注入 | 替换分配器倒计时 + 判定四条 | `references/fault-injection-mechanisms.md` §4 |
| 统一注入驱动 | FAULTSIM 注册表 + glob + prep/body/test | `references/fault-injection-mechanisms.md` §5 |
| 确定性重放 | seed 三件套 + PRNG save/restore | `references/fault-injection-mechanisms.md` §8 |
| 自建注入基建 | 14 步最小配方（内核 4 步） | `references/fault-injection-mechanisms.md` §11 |
| 断言通过 | oracle 四路线 + 白名单（首项=无故障正确结果） | `references/invariants-catalog.md` §1/§3.6 |
| 六类不变量 | 白盒/自检/指纹/蜕变/资源/错误行为 | `references/invariants-catalog.md` §2 |
| 红绿与变异 | 注入关绿开红 + survivor + 双跑对拍 | `references/invariants-catalog.md` §4 |
| 失败定性 | 四分法 + benign/环境分账 + exclude 表 | `references/invariants-catalog.md` §5 |
| 数值/仿真域 | 误差源清单 + 物理不变量 oracle + Δσ 收敛扫描 | `references/numerical-domain.md` |
| 战役级 | 结论边界预注册 + 准入红例 + 保真度声明 + 支持等级验收 | `references/campaign-discipline.md` |
| 对外提交前预审 | 评审者六形状（生命周期/组合/对抗/对应/缺席/副本漂移） | 本文件「评审者视角预审」节 |
| 不知道该用什么测试方法 | 对象识别 → 特征表 → 组合（加"不用"的显式理由） | 本文件「测试策略选择器」节；`references/strategy-selection.md` |
| 某方法怎么实施（差分/PBT/矩阵/契约/并发…） | method-*.md（统一七段格式，含出处与局限） | `references/method-*.md`、`sources/prior-art.md` |
| 要可直接复制的测试产物 | 计划 / 矩阵 / 回归用例 / 失败报告 四份模板 | `templates/` |
| 方法学的公开出处 | oracle 七策略 / metamorphic / property-based 与收缩 / delta debugging / 等价变异体 / 克隆漂移 / SQLite 四套 harness / fuzzing 语料 | `references/testing-methods-external.md` |
| 验证构建开关/包消费面 | A/B/C/D 四相消费者工程 + `compile_commands` 泄漏检查 | 本文件「消费者工程实测」节 |

## 实战对照

magpie-community/plugins#1473 (2026-12-03, reviewer yetone caught seven items across three rounds; this records the two most expensive):
- **A case the reviewer fired at raw bytes was covered by none of mine**: `{"file_path": "D:\Work\project"}` from #14676 (space after the colon, value quoted but backslashes illegal) came out parseable yet wrong — the value became a quoted string with a leading space, and `50`/`true` became strings. Silent error, worse than passing it on broken. My 38 cases were green because I normalized the fixture bytes when I built them (dropped the space after the colon, turned the value bare), so I never tested that shape. **Discipline: copy the reviewer's/diff/counterpart's input into the case verbatim — never tidy spaces, quotes or backslashes; assert value semantics, not just JSON.parse.**
- **Porting a rule is not porting a mechanism**: pi-ai's `repairJson` is immune to those raw bytes (its `!inString` branch copies colons, spaces and structural chars verbatim and only doubles invalid escapes inside strings). I "ported pi-ai's repair" by moving that one rule into my own scanner that also manages objects, arrays, bare keys, bare values and fragments; "space after colon" has no path in pi-ai at all — it was new to my architecture, with no ready answer to copy. Re-derive the failure modes and verify with the raw input.
- Result: four fixes (hold keeps text/reasoning/role, every bare key quoted, no-index fragment continues the last call, space after colon stays out of the value) all got a revert-fix red-green pair; the raw bytes verify 7/7; upstream CI green.



小狼毫 `moran_pin.userdb` Corruption：一次写入中断后 leveldb rename CURRENT 瞬时失败，`DeleteObsoleteFiles` 用内存里已前进的 manifest 号删掉仍被 CURRENT 引用的旧 MANIFEST → CURRENT 悬空。按本流程：失效清单命中"状态文件家族错配 + GC 用内存态裁决"（总表第 10 条）；分层设计受导出面约束走组件模式 `UserDb::Require("userdb")`；修复后在确定失败注入点做红绿对拍（注入关→过、注入开→红）；验证矩阵分构建器统计（MinGW 147/147；MSVC 147/138，9 个失败=环境缺数据非代码）。fixture 教训：RepairDB 归档旧文件进 `lost/` 子目录、`DestroyDB` 不递归删 → fixture 用 `std::filesystem::remove_all`——测试基建要覆盖工具的归档副作用。

memsearch #833/#834 被维护者抓 11 条（2026-11-04）复盘：五形状全部中弹——asyncio.run 复用缓存 embedder（生命周期，High）、BM25 无 base 过滤（组合）、错误处理器二次炸（对抗）、rerank 重排后分数错位（对应）、Bearer 无断言+死代码+协议回显错（缺席）。修复轮每条带回归测试。2026-11-14 的 #856–#859 按五形状预置 25 个对抗测试（坏 JSON 参数/非 dict/tool-despite-none/空答案诊断/符号链接穿越/ADS 冒号/输出上限/fallback 链跨层集成）+ WSL 双平台 + ruff 双关，CI 8/8 一次全绿——五形状清单的第一次实战。

leveldb #1387（2026-11-14）消费者工程四相：A 上游默认链接失败（`typeinfo for leveldb::Comparator`）／B 兄弟 target 命令行无 `-fno-rtti`（5 分钟证伪 fork README 写了几天的一条因果）／C 补丁 + `-DLEVELDB_DISABLE_RTTI=OFF` 构建、链接、运行成功／D 补丁默认与 A 同症状（默认 ABI 未变）。夹具事故也进账：父工程 `CMAKE_CXX_STANDARD 11` 传播进 leveldb，四相全挂，错的是夹具。

magpie plugins #1863（2026-12-02）被维护者 yetone 两轮评审抓出：①“只在变化时重读”的测试删掉缓存照样绿（要数解密次数）；②store 的 offer 判据只判文件夹在，而读取判据判 `Local State`+`secretStorage`（两处谓词漂移）；③methods 顺序的注释写了两份、改一份留一份；④无过期时间的记录按过期时间排序会出 NaN。前三条属“同一事实的副本漂移”形状（本次新增的第六形状），前两条都是**绿测试放行的**——维护者的抓法是亲手弄坏代码看测试红不红。第四条牵出选择规则从“过期时间最晚”改成“最后写入”，连带 README 与 commit 正文都要跟着改口径。

## 相邻 skill

- 写完测试、合并前 → 走 `code-review-and-quality`。
- 测试失败要定位根因 → `systematic-debugging`（失败后的根因调查四阶段，本 skill 不重复）。
- 声称"测试都过了/修好了"之前 → `verification-before-completion`（新鲜证据 + revert-fix 必须红一次，详见该 skill）。
