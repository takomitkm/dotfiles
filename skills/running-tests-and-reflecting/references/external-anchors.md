# 跑测与反思的外部锚点（怎么跑）

`SKILL.md` 六阶段引用的做法，多半出自本机案例（SQLite / leveldb / memsearch / magpie plugins / librime），
**很多没有外部出处**。本文件把能引的补上，并标出哪些规则**只有我们自己的口径**。

证据等级：**Confirmed**＝权威文档/百科明确写了；**Likely**＝来源可靠但属经验总结；**Unknown**＝只有本机案例。

---

## 1. Flaky 测试：定义、确认手段、处置（Confirmed；细则 Unknown）

**来源**：Wikipedia "Flaky test"（https://en.wikipedia.org/wiki/Flaky_test）；Google Testing Blog "Flaky Tests at Google and How We Mitigate Them"（https://testing.googleblog.com/2016/05/flaky-tests-at-google-and-how-we.html）

定义：

> "may pass or fail inconsistently without any changes in the underlying code"

处置手段（Wikipedia 列）：更好的测试隔离、限制时间与随机性、桩掉外部服务，以及 "test retries, quarantine mechanisms, or better test design practices"。

Google 侧可取到的部分：flaky 遍布语料（偏 UI）；**rerun 机制只用于已标记 flaky 的测试或用户明确要求重跑**；且他们自承：

> "We do not currently keep accurate count of the number of times that flaky tests are really masking bugs in the code."

**证据边界（Unknown）**：两处来源都**没有**给出——
- "必须先能复现才算 flaky"这样的确认门槛
- 隔离区的时长、退出条件、归属人
- flake rate 的数字

所以本 skill 阶段④第 1 步"换环境或补环境后是否消失"、以及"环境性失败单独记账"是**我们的口径**，不是行业成文规则；引用时不要写成"标准要求"。

**可用的一条硬事实**：flaky 常常**掩盖真实缺陷**（Google 自己说统计不准）。→ 所以重跑通过不等于没问题，隔离区里的测试必须有人负责到底。

---

## 2. 机器辅助最小化：delta debugging 与 git bisect（Confirmed）

**来源**：Wikipedia "Delta debugging"（https://en.wikipedia.org/wiki/Delta_debugging）

> "systematically narrowing down failure-inducing circumstances until a minimal set remains"

核心是"假设—试验—结果"循环：不断剔除不必要的成分，直到剩下的仍能复现，产物是 **1-minimal program**。可缩的对象不止输入，还有用户交互序列与代码改动。该页同时点名 `git bisect` / `svn bisect` / `hg bisect`——在**代码历史**上做同一种收窄。

→ 对应阶段④第 3 步（最小化）：手工二分只是 ddmin 的简化版；**git bisect** 是同一思路在版本历史上的自动化形态，且能回答"从哪个提交开始坏的"——这正是本 skill 阶段⑥复盘三问的第一个（"这个故障何时、由谁注入"）。

**用法提示（我们的补充，非外部出处）**：bisect 需要一个"好"的起点与"坏"的终点；一个 flaky 用例无法二分——它没有确定的坏点。先用复现确认再 bisect。

---

## 3. Fuzzing：语料、覆盖率反馈、崩溃件的留存价值（Confirmed）

**来源**：Wikipedia "Fuzzing"（https://en.wikipedia.org/wiki/Fuzzing）

> "the fuzzer uses coverage information from previous executions to guide the generation of new inputs"

> "Inputs that result in previously unseen behavior can then be retained in the corpus, and mutated further"

机制链：选 fuzz 目标 → 用既有测试输入或手工文件建**种子语料**，可加关键字字典 → 按种子变异（位翻转、字节替换、块移动/删除）或按输入模型从零生成 → 每个输入跑目标，通常编入 ASan/UBSan 以在内存错误、UB、竞态、泄漏处中止 → 覆盖率反馈决定下一批输入方向。

**崩溃输入为什么值得留**（三点，与阶段⑥回灌一一对应）：
1. 它是缺陷的**可复现见证**；
2. 它标记**新到达的行为路径**，把有 bug 的执行路径留在语料里继续变异；
3. 它是自动分诊的起点（按栈分组、按哈希去重、评可利用性），随后还能**输入最小化**（缩到真正触发失败的字节）。

实践上常见：自动上报 bug tracker，并在后续版本上重跑确认修复。

→ 对应阶段①L3/L4 与阶段⑥："interesting 用例回灌"回灌的不只是用例，还包括**语料**与**崩溃件**；崩溃件本身是永久回归资产（L6 台账）。

---

## 4. Test oracle 的路线表（Confirmed）

**来源**：Wikipedia "Test oracle"（https://en.wikipedia.org/wiki/Test_oracle）

> "A test oracle … is a provider of information that describes correct output."

策略：规定式（规格/模型/断言）、推导式（文档/先前执行/回归结果/性能测量）、一致式（跨执行比较）、隐含式（违反隐含性质或非预期行为，如崩溃）、部分/蜕变式（执行之间的关系）、统计式（概率特征）、启发/人工式（人判断与代表性数据）。

难点："Determining the correct output for a given input … is known as the oracle problem"——内部状态不可观测、输入不可控、需求不全都让 oracle 难求。

→ 对应阶段④/⑤：失效定性的"假性损坏报告/使用方式错误"两类之所以要人判，就是因为 oracle 不总存在；阶段⑥"发布 checklist 人工在环"正是启发式 oracle 的落地。

---

## 5. SQLite 的发布纪律（Confirmed）

**来源**：SQLite "Testing"（https://www.sqlite.org/testing.html）

> "All of the tests above must run successfully, on multiple platforms and under multiple compile-time configurations, before each release of SQLite."

**多配置一致性**：覆盖插桩版与生产版的输出必须完全一致，差异即未定义行为或编译器 bug 信号。

→ 对应阶段③的 gcov 两轮 meta-test（插桩轮 vs 交付轮 diff）与阶段①L5 的多平台矩阵——**这一条是外部要求，不是我们的发明**。

---

## 6. 变异测试：幸存者的判读（Confirmed）

**来源**：Wikipedia "Mutation testing"（https://en.wikipedia.org/wiki/Mutation_testing）

> "A test detects, and therefore rejects, a mutant upon test failure."

算子：statement（删/复制/插入/重排）、condition/decision（`&&`↔`||`、`>`↔`>=`）、value（改常量与算术）。**等价变异体**（改了源码但行为不变）任何测试都无法区分，是实用中的主要障碍。

→ 对应阶段③"幸存者逐个处置"：**补测试前先判它是否等价**——等价变异体不是测试的错，处置应是豁免记录而不是硬凑用例。

---

## 7. git 的行尾配置（Confirmed）

**来源**：git-config `core.autocrlf`（https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreautocrlf）

`true` 入库 CRLF→LF、出库 LF→CRLF；`false` 不转换；`input` 入库 CRLF→LF、出库不动。

→ 对应阶段④"环境清单"：**行尾是环境变量之一**。一个只在 Windows 上失败的断言，先怀疑它比的是不是 CRLF 与 LF。

---

## 8. 我们自己的口径（外部无出处，写清来源）

以下几条在本 skill 里成立，但**没有找到公开成文依据**——是本机案例沉淀的，引用时注明"我们的口径"：

| 规则 | 我们的依据 |
|---|---|
| 环境性失败与代码失败分账、不混入通过率 | MSVC 147/138 的 9 个失败全是环境缺数据（librime/leveldb 案例） |
| 只按 PID 终止测试进程（禁按名字全杀） | 战役级执行卫生，跨平台按名杀会误伤同名进程 |
| 母盘只读 + 每轮新 overlay | 持久性测试禁用 `-snapshot`；`cache=unsafe` 只当有标签反例 |
| 八态结果状态机（FAIL_HARNESS 是一等公民等） | leveldb-validation SOP v1.2 |
| 截断申报（达预算上限标注"截断"，不称穷尽） | 同上，与"自然终止"是两种停法、结论不同 |
| L0→L6 的分层频率与"改一次只跑分钟级" | SQLite 的 veryquick/soak 档与反馈回路论点 |
| 发布 checklist 约 200 项人工在环 | SQLite 发布清单做法 |
| 失败行固定可 grep 前缀、退出码协议、两行总汇 | SQLite 测试输出约定 |

---

## 9. 找过但没有出处的（Unknown）

- "flaky 必须先能复现才算 flaky"的确认门槛——两处来源都无此规则
- flaky 隔离区的时长/退出条件/归属
- flake rate 的公开数字（Google 自承统计不准）
- property-based testing 的收缩（shrink）算法细节：Wikipedia "Property-based testing" 页面在本次抓取时 404，改抓 "QuickCheck" 条目可补
- golden master / approval testing 的专门页面本次 404（"Golden master testing"）；不过"回归参考首跑须人工审"这一条在本 skill 数值域分支已写明，出处是 Lumerical/Ansys 官方 QA 方法论
