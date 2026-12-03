# 测试方法学的外部锚点（怎么写）

`SKILL.md` 各阶段引用的方法学，多半来自本机案例（SQLite / leveldb / memsearch / magpie plugins），
**没有外部出处**。本文件把每个方法的公开出处补上，让"这是行业做法"与"这是我们的做法"能分开看。

证据等级：**Confirmed**＝权威文档/论文/百科明确写了；**Likely**＝来源可靠但属经验总结；**Unknown**＝只有本机案例。

---

## 1. Test oracle：正确答案从哪来（五条路线 + oracle problem）（Confirmed）

**来源**：Wikipedia "Test oracle"（https://en.wikipedia.org/wiki/Test_oracle）

> "Determining the correct output for a given input … is known as the oracle problem or test oracle problem."

> "A test oracle … is a provider of information that describes correct output."

策略谱系：

| 路线 | oracle 来源 | 本 skill 对应 |
|---|---|---|
| 规定式 | 形式规格、模型、断言 | 阶段 4「跨实现对拍 / golden-file」 |
| 推导式 | 文档、先前执行结果、回归结果、性能测量 | 阶段 4「golden-file + 哈希」 |
| 一致式 | 跨执行比较相似性 | 阶段 4「双跑对拍（开/关优化）」 |
| 隐含式 | 检测违反隐含性质或非预期行为（崩溃、越界） | 阶段 4「健壮性属性（不写期望值）」 |
| 部分/蜕变式 | 检查执行之间的关系（如缩小搜索应返回更少结果） | 阶段 4「蜕变关系」 |
| 统计式 | 概率特征与置信区间 | 阶段 4 |
| 启发/人工式 | 人判断、经验、代表性数据 | 阶段 4 / 阶段 6「发布 checklist 人工在环」 |

**oracle 难在哪**：软件可能内部状态不可观测、输入不可控，需求本身不完整——所以"没有 oracle"是常态而非例外。

→ 对应本 skill：阶段 4 的 oracle 四路线其实就是这张表的前四行加蜕变式；补齐"启发/人工式"（发布 checklist 人工审）这一格。

---

## 2. Metamorphic testing：没有精确答案时的关系断言（Confirmed）

**来源**：Wikipedia "Metamorphic testing"（https://en.wikipedia.org/wiki/Metamorphic_testing）

> "Metamorphic testing (MT) is a property-based software testing technique."

> "Metamorphic relations (MRs) are necessary properties of the intended functionality of the software."

要点：蜕变关系规定原输入与变换后输入之间的必要性质，并预测两者输出应满足的关系（例：sin(π−x)=sin x；缩小范围的搜索应返回原结果的子集）。违反关系（扣除舍入误差后）即实现有故障。**它的价值正是在 oracle problem 下不去追求绝对答案，而检查多次执行之间是否满足关系。**

→ 对应本 skill：阶段 4「蜕变关系」路线的外部锚点；也解释了阶段 4「对应关系断言」（重排后 `documents[i]` 与实体不再对位）为什么算 bug。

---

## 3. Property-based testing：生成输入 + 收缩反例（Confirmed）

**来源**：Wikipedia "QuickCheck"（https://en.wikipedia.org/wiki/QuickCheck；"Property-based testing" 条目不存在，2026-12-03 经本机 7897 代理复核）。摘要原话：

> "QuickCheck ... designed to assist in software testing by generating test cases for test suites – an approach known as property testing."

正文原话（property + shrink 一段）：

> "In QuickCheck, assertions are written about logical properties that a function should fulfill. Then QuickCheck attempts to generate a test case that falsifies such assertions. Once such a test case is found, QuickCheck tries to reduce it to a minimal failing subset by removing or simplifying input data that are unneeded to make the test fail."

要点：与 example-based（给定输入、给定期望）相对——**生成器（generator / arbitrary）产出大量输入，性质（property）而非具体期望被断言**；发现反例后**收缩（shrink）**到最小失败子集。这是"参数化"的下一级：从"枚举配置矩阵"变成"按性质随机生成"。

→ 对应本 skill：阶段 5「参数化与补全」的"生成式用例"已补一句性质与收缩的外部出处。

---

## 4. Delta debugging：把失败用例缩到最小（Confirmed）

**来源**：Wikipedia "Delta debugging"（https://en.wikipedia.org/wiki/Delta_debugging）

> "systematically narrowing down failure-inducing circumstances until a minimal set remains"

核心是"假设—试验—结果"循环：给定触发失败的用例，不断剔除不必要的成分，直到剩下的仍能复现；产物是 **1-minimal program**。可缩的对象不止输入，还有用户交互序列与代码改动。**该页同时点名 `git bisect` / `svn bisect` / `hg bisect`**——它们是在代码历史上做同一种收窄。

→ 对应本 skill：阶段 4 最小化（用例分片二分、golden 哈希归零、导出独立复现文件）是手工版 ddmin；`running-tests-and-reflecting` 阶段④的"机器辅助最小化"可引此条与 git bisect。

---

## 5. 变异测试：幸存者才是断言强度的证据（Confirmed）

**来源**：Wikipedia "Mutation testing"（https://en.wikipedia.org/wiki/Mutation_testing）

> "Mutation testing involves making small changes to the program being tested."

> "A test detects, and therefore rejects, a mutant upon test failure."

要点：改一处代码产生 mutant，测试失败即"杀死"该 mutant；活下来的 mutant 说明**测试数据弱或覆盖不足**。标准算子：statement（删/复制/插入/重排语句）、condition/decision（`&&`↔`||`、`>`↔`>=`）、value（改常量与算术）。**等价变异体**（改了源码但行为不变）任何测试都区分不了，是实际使用中的主要障碍。

→ 对应本 skill：阶段 4「变异测试抓 survivor」与阶段 3 的变异 SOP；**等价变异体**这一项解释了为什么幸存者不总是测试的错——补测试前先判它是否等价。

---

## 6. 克隆漂移：修一处漏一处（Confirmed）

**来源**：Wikipedia "Code clone"（https://en.wikipedia.org/wiki/Code_clone）

> "if it needs updating, there is a risk that only some of the duplicates will be updated, leaving the others as-is."

> "the vulnerability exists in the duplicate even after it is fixed in one copy."

克隆的判定有主观性：空白、注释、变量名不同也算重复，甚至功能等价即可算。代价：维护成本上升、副本随时间互相漂移。

→ 对应本 skill：评审者视角第六形状「同一事实的副本漂移」（谓词副本 / 注释副本 / 照搬模式的前提）。

---

## 7. SQLite 的跨平台复用：四套 harness + 参数化 + 全配置必须全过（Confirmed）

**来源**：SQLite "Testing"（https://www.sqlite.org/testing.html）、"TH3"（https://www.sqlite.org/th3.html）

> "All of the tests above must run successfully, on multiple platforms and under multiple compile-time configurations, before each release of SQLite."

> "TH3 tests SQLite in an as-deployed configuration using only published and documented interfaces."

> "TH3 is able to run on embedded platforms that lack the support infrastructure of workstations."

四套 harness：TCL（主开发套，51,445 例，大量参数化）、TH3（可移植 C 套，50,362 例，只用公开接口，面向嵌入式）、SQL Logic Test（同一批 SQL 回放给 SQLite 之外的引擎比对答案）、dbsqlfuzz（同时变异 SQL 与数据库文件）。纪律：测试要在不同编译器、优化开关、字符有无符号、32/64 位、大小端下各跑一遍；**覆盖插桩版与生产版输出必须完全一致**（不一致即 UB 或编译器 bug）。

TH3 的做法值得直接抄：**测试主体只用公开接口**，平台差异隔离在 harness 层与配置头里（配置头决定哪些用例在当前配置下有效）。

→ 对应本 skill：阶段 2「模块 × 配置正交」与阶段 5「配置矩阵」；也为"移植进来的测试要在新场景重做红绿校准"提供正面范例（SQLite 每个配置都真跑，不是假设等价）。

---

## 8. Windows 平台语义与代码页（Confirmed）

**来源**：MS Learn "Naming Files, Paths, and Namespaces"（https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file）、"Code Pages"（https://learn.microsoft.com/en-us/windows/win32/intl/code-pages）

- "Do not assume case sensitivity."（NTFS 支持 POSIX 大小写语义但默认不是）
- 保留设备名 `CON PRN AUX NUL COM1…COM9 LPT1…LPT9`（带扩展名同样保留，如 `NUL.txt`）；保留字符 `< > : " / \ | ? *` 与 0x00–0x1F；名字不以空格或句点结尾
- "All [ANSI versions of API functions] use the currently active code page."
- "Data converted from one SBCS or DBCS code page to another is subject to corruption, because the same data value on different code pages can encode a different character."
- "Data converted from Unicode to SBCS or DBCS is subject to data loss…"

→ 对应本 skill：移植清单的平台语义条；编码不只是"加 encoding 参数"，代码页互转会改字或丢字。

---

## 9. 行尾是配置，不是仓库坏了（Confirmed）

**来源**：git-config `core.autocrlf`（https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreautocrlf）

`true` 入库 CRLF→LF、出库 LF→CRLF；`false` 不转换；`input` 入库 CRLF→LF、出库不动。仓库存归一化后的 LF，检出时按配置还原。

→ 对应本 skill：移植清单的行尾条；顺带解释"提交时整文件 diff 变大"是行尾归一，不是内容改写。

---

## 10. Fuzzing 的机制与崩溃件的留存价值（Confirmed）

**来源**：Wikipedia "Fuzzing"（https://en.wikipedia.org/wiki/Fuzzing）

> "the fuzzer uses coverage information from previous executions to guide the generation of new inputs"

> "Inputs that result in previously unseen behavior can then be retained in the corpus, and mutated further"

流程：选 fuzz 目标 → 用既有测试输入或手工文件建**种子语料**，可加字典 → 按种子变异（位翻转、字节替换、块移动/删除）或按输入模型从零生成 → 每个输入跑目标，通常编入 ASan/UBSan 以在内存错误、UB、竞态、泄漏处中止 → 覆盖率反馈决定下一批输入方向。

崩溃输入之所以值得留：**它是缺陷的可复现见证**，标记新到达的行为路径、把有 bug 的执行路径留在语料里继续变异、并作为自动分诊（按栈分组、按哈希去重）的起点，随后还能做**输入最小化**（缩到真正触发失败的字节）。常见做法是自动上报到 bug tracker，并在后续版本上重跑确认修复。

→ 对应本 skill：阶段 3 故障注入的"语料分层"；阶段 5「fuzz 产物回灌」——回灌的不只是"用例"，还包括**语料与崩溃件**。

---

## 11. Flaky 的定义与处置（Confirmed，但处置细节有限）

**来源**：Wikipedia "Flaky test"（https://en.wikipedia.org/wiki/Flaky_test）；Google Testing Blog "Flaky Tests at Google and How We Mitigate Them"（https://testing.googleblog.com/2016/05/flaky-tests-at-google-and-how-we.html）

定义："may pass or fail inconsistently without any changes in the underlying code"。

建议处置：更好的测试隔离、限制时间与随机性、桩掉外部服务，以及 **test retries、quarantine mechanisms、better test design**。

Google 侧（2026-12-03 经本机 7897 代理抓到全文，细节比最初判断多）：

- 标记 flaky 后**连挂 3 次才报失败**——"causing it to report a failure only if it fails 3 times in a row"；代价是 15 分钟的测试要 45 分钟才暴露破坏，作者自称 "hardly a perfect solution"
- **自动隔离 + 提 bug**："it automatically quarantines the test. Quarantining removes the test from the critical path and files a bug for developers"——但 "could easily mask a real race condition or some other bug"
- **一致性率门槛**：低于门槛的测试移到 reliability suite，"for sake of coverage and issue discovery, but do not use them to gate submission into the main code branch"
- **rerun 只用于已标记 flaky 或用户明确要求**；*"We do not currently keep accurate count of the number of times that flaky tests are really masking bugs in the code."*

**证据边界（仍有 Unknown，2026-12-03 经 7897 代理复核）**：Google 给了"连挂 3 次"这个**报失败门槛**，但没有给出"必须先能复现才算 flaky"的**认定门槛**、隔离区时长与归属、consistency rate 的具体数字、flake rate 数字。两者不要混为一谈。

### GTAC 2016 演讲拿到的数字（Confirmed，演讲原文，2026-12-03 经 TTS 转写）

- **flake rate 1.5%**："we're seeing about a one point five percent of the tests that we start running end up resulting in a flaky failure"；全量口径 1.5–2%，但摊到时间轴上 flaky 贡献的 edges 占 85%——"a much better indicator of the impact of flakes"。
- **重跑成本 2–16%**："we spend somewhere between about two and sixteen percent of our CI compute resources on rerunning flaky tests"。
- **去抖重跑频率**：Google 的 Tab "reruns test targets ten times a night to deflake"（每晚 10 次）。
- 演讲本身是 ML 预测研究（edges / 历史共享度 / minrank），没有再讲 quarantine 阈值；consistency rate 具体数字仍 Unknown。Google 自承没有准确统计。

**认定 flaky 不是没有外部依据**：Wikipedia 该条目列出 DeFlaker（ICSE 2018）、Habchi & Papadakis 2022（retries 的实证研究）、Eck/Palomba/De Lucia 2020（systematic literature review）；工程侧具体工具如 Dropbox `pytest-flakefinder`（https://github.com/dropbox/pytest-flakefinder）默认把每个测试跑 50 次："This will run every test the default, 50, times. Every test is run independently…"，可用 `--flake-runs` 改次数、`--flake-max-minutes` 设超时。这是工具默认值，不是行业标准门槛。

→ 对应 `running-tests-and-reflecting` 阶段①/④：flaky 判定与隔离的**外部出处只有方向没有细则**——所以那条规则在我们 skill 里是自定的，写清"这是我们的口径"而非"行业标准"。

---

## 12. 移植 vs 重写：搬代码要连隐含前提一起搬（Confirmed，观点）

**来源**：Joel Spolsky "Things You Should Never Do (Part I)"（https://www.joelonsoftware.com/2000/04/06/things-you-should-never-do-part-i/）

> "The idea that new code is better than old is patently absurd."

> "When you throw away code and start from scratch, you are throwing away all that knowledge."

原文针对的是整产品重写，不直接谈"从别的项目搬代码"。**移植的类比**：搬过来的是原作者踩坑换来的知识与隐含前提；只搬形状不搬前提，等于扔掉那部分知识。

→ 对应本 skill：移植清单的第一条（前提清单先行）。

---

## 13. 工具链侧的覆盖率与插桩纪律（Confirmed）

**来源**：LLVM SanitizerCoverage（https://clang.llvm.org/docs/SanitizerCoverage.html）

该页确证的是数据流引导的 fuzzing 支持与 `trace-pc-guard`（每条边一个 `uint32_t` guard）、PC 表记录插桩程序计数器：

> "Support for data-flow-guided fuzzing."

该页**不**描述"用覆盖率反馈去变异语料"（那是 libFuzzer 的机制）——引用时不要越过它自己的话。

→ 对应本 skill：阶段 3「变异测试」与阶段 4「有效性自证」的机制佐证；**SQLite 的两轮覆盖比对**（插桩轮 vs 交付轮输出一致）则是自定的更严纪律，出处在 SKILL.md 内文。
