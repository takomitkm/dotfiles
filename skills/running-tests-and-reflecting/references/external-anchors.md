# 跑测与反思的外部锚点（怎么跑）

`SKILL.md` 六阶段引用的做法，多半出自本机案例（SQLite / leveldb / memsearch / magpie plugins / librime），
**很多没有外部出处**。本文件把能引的补上，并标出哪些规则**只有我们自己的口径**。

证据等级：**Confirmed**＝权威文档/百科明确写了；**Likely**＝来源可靠但属经验总结；**Unknown**＝只有本机案例。

---

## 1. Flaky 测试：定义、确认手段、处置（Confirmed；细节边界 Unknown）

**来源**：Wikipedia "Flaky test"（https://en.wikipedia.org/wiki/Flaky_test）；Google Testing Blog "Flaky Tests at Google and How We Mitigate Them"（https://testing.googleblog.com/2016/05/flaky-tests-at-google-and-how-we.html，2026-12-03 经本机 7897 代理抓到全文原话）。

定义：

> "may pass or fail inconsistently without any changes in the underlying code"

Google 的处置是一套**成文机制**，不只是"重试"：

- presubmit 三种办法：只重跑失败用例 / 失败自动重跑 / **标记 flaky 后连挂 3 次才报失败**：
  > "We even have a way to denote a test as flaky - causing it to report a failure only if it fails 3 times in a row."
  > "This reduces false positives, but encourages developers to ignore flakiness in their own tests… which is hardly a perfect solution."
  这条明确的**代价**：15 分钟的集成测试被标记 flaky 后，破坏要等到 3 次执行（45 分钟）才暴露。
- **自动隔离 + 提 bug**：
  > "A tool that monitors the flakiness of tests and if the flakiness is too high, it automatically quarantines the test. Quarantining removes the test from the critical path and files a bug for developers to reduce the flakiness."
  > "This prevents it from becoming a problem for developers, but could easily mask a real race condition or some other bug in the code being tested."
- **一致性率门槛 + 不参与主干门禁**：多次执行算 consistency rate，低于门槛的测试被推到 reliability suite，**保留覆盖与问题发现，但不 gate 提交**：
  > "We keep them in the reliability suite for sake of coverage and issue discovery, but do not use them to gate submission into the main code branch."
- **rerun 只用于已标记 flaky 的测试或用户明确要求**（该文评论中作者原话）：
  > "Our rerun mechanism is only used for tests that are marked as flaky or when users specifically request it."
- 统计口径的诚实：
  > "We do not currently keep accurate count of the number of times that flaky tests are really masking bugs in the code."

**证据边界（仍有 Unknown）**：Google 给了**连挂 3 次**这个门槛和隔离/降级的机制，但**没有**公布 consistency rate 的具体阈值、隔离区的时长与归属人、flake rate 的数字。所以本 skill"换环境或补环境后是否消失"的判法仍是我们自己的口径，不是 Google 的做法。

**可用硬事实**：flaky 常常**掩盖真实缺陷**，且隔离本身也会掩盖 race condition（Google 自己写明）→ 重跑通过不等于没问题；隔离区里的测试必须有人负责到底，且"不 gate 主干"不等于"不管"。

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

## 9. 找过但没有出处的（Unknown，2026-12-03 经 7897 代理复核）

### 仍拿不到的（证据边界，不要编数字）

- **Google 的 consistency rate 具体阈值**：2016 博客只说"低于门槛移出主干门禁"，没给数字。John Micco 的 GTAC 2016 演讲（https://youtu.be/CrzpkF1-VsA，2026-12-03 经 TeleAI 语音转写出全文，本机音频 61.7 分钟）通篇是"用 ML 预测 flaky"的研究（edges / 历史共享度 / minrank），**没有**再讲 quarantine 阈值或 consistency rate 数字。
- **隔离区的时长 / 退出条件 / 归属人**：Google 只说会自动隔离 + 提 bug，没有公布时长与责任规则。演讲 Q&A 只提到"不可能把所有 flaky 测试删干净"。
- **"必须先能复现才算 flaky"的门槛**：Google 给的是"标记 flaky 后连挂 3 次才**报失败**"（报失败门槛），不是"怎样才算 flaky"（认定门槛），两者不要混为一谈。
- **golden master / approval testing** 的 Wikipedia 条目确实不存在（API 搜索零相关结果）；"回归参考首跑须人工审"这条仍以 Lumerical/Ansys 官方 QA 方法论为出处，写在本 skill 数值域分支。

### GTAC 2016 演讲里新拿到的数字（Confirmed，演讲原文）

- **flake rate 1.5%**："we're seeing about a one point five percent of the tests that we start running end up resulting in a flaky failure"；全量口径"one point five to two percent are tests are flakes"，但摊到时间轴上 flaky 贡献的 edges 占 **85%**——"a much better indicator of the impact of flakes than just saying that there are only one point five percent of our tests are flaky"。
- **重跑成本 2–16%**："we spend somewhere between about two and sixteen percent of our [CI] compute resources on rerunning flaky tests"。
- **去抖的重跑频率**：Google 的 Tab "reruns test targets ten times a night to deflake"——每晚 10 次，重复跑本身就是去抖手段（与 pytest-flakefinder 的默认 50 次同族，但量级是"每晚"）。
- **预测信号**（与 flaky 相关的工程启发，非 Google 政策）：测试历史上 pass↔fail 切换次数（edges）越多越 flaky；与其它测试**共享历史**的测试不太可能是 flaky；被改动的代码距测试的 minrank > 10 时基本不会坏；一周内被 15+ 个开发者改过的文件 97% 会引发失败。

### 这轮查到的（从 Unknown 挪到 Confirmed）

- **认定 flaky 的检测手段有现成工具和学术定义**：Wikipedia "Flaky test" 给出 rerunning 用于确认失败，并列出 DeFlaker（ICSE 2018, "DeFlaker: Automatically detecting flaky tests"）、Habchi & Papadakis 2022 "On the use of retries for flaky tests"、Eck/Palomba/De Lucia 2020 systematic literature review 等——**学术界把 flaky 检测当作独立课题**，不是只有工程口径。
- **重复次数有公开默认值**：Dropbox `pytest-flakefinder`（https://github.com/dropbox/pytest-flakefinder）README：
  > "This will run every test the default, 50, times. Every test is run independently and you can even use xdist to send tests to multiple processes."
  可用 `--flake-runs=runs` 改次数、`--flake-max-minutes=minutes` 设超时。这是**具体工具的具体默认值**，不是行业统一门槛——引用时说清是谁的默认值。
- **Google 的真实机制比"重试"完整**（见 §1）：标记 + 连挂 3 次报失败、自动隔离 + 提 bug、一致性率移出门禁但留在 reliability suite、rerun 受限使用。要把"Google 没给数字"与"Google 没给机制"分开——前者成立，后者已被推翻。
