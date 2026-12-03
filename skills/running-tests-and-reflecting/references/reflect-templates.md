# reflect-templates.md — 回归政策、gotcha 模板与沉淀清单

> SKILL.md 阶段⑥的展开。通用方法论在前，SQLite 实例（政策原文、gotcha 账目、治理机制）作对照例。
> 来源：提取自 `test-skills/sources/` 10 源（主力：01-sqlite-testing §5/§10/§11、05-sqlite-quirks 全篇、02-sqlite-howtocorrupt §8、09-fossil-governance，辅以 03/06/07/08/10、notes/00）；合并底稿见 `test-skills/steps/r4-reflection.md`。

## 一、回归政策：一条 bug 的生命周期终点

**政策原文（SQLite，唯一权威表述）**：
> "Whenever a bug is reported against SQLite, that bug is not considered fixed until new test cases that would exhibit the bug have been added to either the TCL or TH3 test suites."

即：**bug 报告不算修好，直到会把 bug 展现出来的新测试用例被加进测试套件**。多年积累 → 成千上万条回归测试，确保已修复的 bug 不在未来版本中被重新引入。

**完整规则表（什么样的 bug 必须留什么、留哪里）**：

| # | bug 类型 | 必须留什么 | 留哪里 |
|---|---|---|---|
| 1 | 任何被报告的 bug（用户/外部 fuzzer/研究者） | 会展现该 bug 的新测试用例；不进套件不算修复 | 开源侧或专有侧测试套件，二者任一 |
| 2 | fuzzer 发现的 crash / interesting 行为 | interesting 用例（"展现前所未见行为"；从数十亿历史用例中只挑几千个） | 主源码树内用例库文件，随 make test 重放；产物统一 `--load-dbsql/--load-sql/--load-db` 入库 |
| 3 | 崩溃/掉电恢复类 bug | 完整复现脚本（含故障机制解说注释）+ 确定性重放配方 (SQL, delay, seed) | 测试文件注释区（crash-5.x 范式）+ 测试名编码参数 |
| 4 | 上层会合法吞掉某注入点的知识 | -exclude 表项 + 原因注释（"第 8 次 IO 是读不存在的第 2 页，pager 检测到后主动吞掉 OS 层错误"） | 故障注入驱动的 exclude 参数 + 注释 |
| 5 | 致损坏的历史 bug | 记账：机制 + 发现方式 + 修复版本时间线 | howtocorrupt 式失效模式文档账目 |
| 6 | 错误但暂不能改的行为 | gotcha 记录（字段全、含"为什么不改"）+ 修复走三阶段弃用路径 | gotchas 清单页 |
| 7 | 任何发布中暴露的新问题/潜在问题 | checklist 新条目（防同类问题再发） | 发布 checklist |
| 8 | 性能优化合入 | 剖析前后对照 + "no appreciable performance degradation" 声明 + 基准报告如实写失败/缺席 | 决策记录（论文/文档）+ 测试套件回归 |
| 9 | 变异测试幸存者 | 补测试；或删代码；或 /*OPTIMIZATION-IF-TRUE*/ 注释豁免 | 测试套件 / 源码注释 |
| 10 | 第三方依赖的含糊行为 | 探针测试程序锁死真实行为（测试当审计工具） | 适配层测试 / 决策记录 |
| 11 | 修复本身的有效性 | red-green 对拍（注入关→过，注入开→红；revert-fix 必红一次） | 测试执行记录 |

**沉淀去向九宫格**（SQLite 对照例）：

| 去向 | 形态 |
|---|---|
| TCL 测试套件（test/*.test） | 可执行回归用例 |
| TH3 测试模块 | 专有 C/SQL 模块，头部声明适用配置 |
| fuzzcheck 用例库（源码树内数据库文件） | db 表（库镜像 BLOB）× xsql 表（SQL 文本）笛卡尔积；readme 表记录来源说明 |
| 测试文件注释区 | 完整 bug 复现脚本 + 故障机制解释 |
| 测试名 | 复现参数编码进名字（`malloc-1.transient.57`） |
| 发布 checklist | multitest 两行总汇（错误总数/测试总数/总时长/SQLITE_SOURCE_ID） |
| gotchas 文档页 | 文档化怪癖 / 自认 bug / misfeature 的正式账目 |
| howtocorrupt 失效模式页 | 官方自曝历史 bug 账目（含修复版本时间线） |
| 版本库历史本身 | check-in 注释承载每次变更的理由；不 rebase，历史如实 |

**配套运行机制**：
- 回归测试必须快到每天跑得起：TH3 全覆盖 < 5 分钟、veryquick 约 30 万用例几分钟；慢测试归 soak 档（test-ex.rc，发布前 2.485 亿条）。
- 回归测试必须跨配置跑：测试模块 × 47+ 种配置（UTF8/UTF16、页面大小、journal 模式），模块头声明适用条件。
- 修复确认闭环：OSS-Fuzz 模式——发现问题自动邮件开发者，修复 check-in 后自动检测并邮件确认。
- 内部测试发现的 bug 同样记账（howtocorrupt §8.4 模式切换缓存失步 bug："discovered during internal testing, 从未在野外出现"，修复 3.7.5）。

## 二、bug 账目与归因纪律（官方自曝方法论）

**账目实例（howtocorrupt §8）**：官方完整给出 **2009-04-01 至 2013-04-15** 四年间发现的所有数据库损坏 bug（8.1–8.9 共 9 条 + WAL-reset bug），"让读者体会什么样的 bug 能漏过测试进入发布版"。修复时间线全录：§8.3→3.7.6（2011-04-12）、§8.4→3.7.5（2011-01-27）、§8.5→3.7.3（2010-09-20）、§8.6→3.7.2（2010-08-23）、§8.7→3.7.1（2010-08-04）、§8.8→3.7.16.2、§8.9→3.37.2（2022-01-06，修复提交 https://sqlite.org/src/info/73c2b50211d3ae26 ）。发现方式三种都有：内部测试发现（§8.4）、模拟 I/O 错误的测试 harness 压测发现（§8.5）、独立研究者的 fuzzer 命中 assert()（§8.9）。

**归因纪律**：
- "致损坏的 bug 往往非常 obscure"——测试 extensive + 使用广泛，漏网的只剩极隐蔽的；官方立场是"概率很小"，不声称零 bug。
- 如果测试轻易"发现底层严重 bug"，大概率是踩中使用错误，先对照失效模式清单排查，别急着归因于被测库。
- 失败先定性四分法：真损坏 / 假性损坏报告 / 丢持久性（允许）/ 资源泄漏无数据丢失。
- fuzzer + assert() 的组合价值（§8.9）：bug 本该是 "<" 写成 "<="，corner-case 足够 obscure，"若非密集使用 assert()、研究人员的坚持执着以及定制最先进 fuzzer，可能许多年都不会被注意到"——长期投入的低频高价值发现路径。

**态度哲学**：不承诺无 bug，承诺低概率。"Although SQLite cannot claim to be bug-free, its aggressive testing drastically reduces the chance of a bug appearing, which generally enables the developers to rapidly implement new features with high confidence."——测试买的是"改动速度与信心"，不是"无 bug"承诺。配套证据链：每行库代码 600+ 行测试代码、100% 机器码分支覆盖、每条分支多平台多编译器测试（2050 支持承诺的工程基础）。

## 三、gotcha 记录模板（一条合格 quirk 记录）

**清单级做法**（quirks.html 页面整体方法论）：
1. 页首 Overview 定位文档目的与受众；承认"没有两个实现完全一样"（"no two SQL database engines work exactly alike. Every SQL implementation has its own peculiarities and oddities, and SQLite is no exception"）。
2. 开放征集通道（Forum）——清单是活的、有社区输入通道的、不是一次性写完的。
3. 诚实分级而不粉饰：该承认 bug 就写 "This is a bug"，该写 misfeature 就写 misfeature；这份自评是给下游最重要的信息——决定要不要为它写防御代码。
4. 指路不重复：已有专文的怪癖只做"指路 + 点名受众"，保持清单轻、扫描快。
5. 规模：14 个编号章节、16 条具体怪癖，单一扁平清单、无大类分组。

**单条记录的 10 个字段**：
1. **标题 = 一句可断言的陈述**：直接写成行为事实本身（如 "PRIMARY KEYs Can Sometimes Contain NULLs"、"SQLite Gets The Precedence Of Comma-Joins Wrong"），能独立当作 checklist 的一项。
2. **现象 + 可复现示例**：具体 SQL/代码（`SELECT 1='1';`、VARCHAR(50) 塞 2000 字符），不是抽象描述；含期望 vs 实际。
3. **与其他实现/标准的对比**：明确说出"谁不一样、怎么不一样"。
4. **原因与历史**：为什么会这样（历史疏忽、兼容旧版、Postel's Law、标准当年未冻结）。
5. **为什么不改的设计权衡**：每条都正面回答"为什么不修"——legacy 兼容 / 体积（"The tables necessary to do full and proper unicode case folding are larger than the whole SQLite library"）/ 哲学定位 / 影响面太小。**没有权衡说明的 gotcha 记录不算合格。**
6. **官方态度自评（分级用语 5 档）**："is a feature, not a bug"（设计意图，可带 In hindsight 自我反思）；"This is a bug, but ... support the buggy behavior moving forward"（承认错误，为兼容保留）；"misfeature" + "In hindsight"（承认误特性 + 给出弃用路径）；标题直接 "Gets ... Wrong"（承认错误 + 给绕过）；"for reasons that the creator of SQLite does not understand"（立场对立）。
7. **影响面与触发条件**：什么时候才会真的踩到（如"仅 RIGHT/FULL OUTER JOIN 与逗号连接混用时"；"单个 min()/max()"）。
8. **绕过/缓解方案**：可操作规避（PRAGMA foreign_keys=ON、主键列 NOT NULL、括号包 join、STRICT 表、-DSQLITE_DQS=0）。
9. **版本时间线**：行为随版本如何变化（引入 → 警告 → 可关 → 默认关）。
10. **深入阅读链接**。

**模板（直接套用）**：
```markdown
### <编号>. <一句可断言的标题（行为事实本身）>
- 分类：文档化行为但违反直觉 / 已知设计妥协 / 自认 bug 为兼容保留 / 自认 misfeature 有弃用路径
- 现象：可复现示例（SQL/代码 + 期望 vs 实际）
- 原因与历史：何时引入、为何如此
- 为什么不改：legacy 兼容 / 体积 / 哲学 / 影响面小
- 影响面与触发条件：何时真的会踩
- 绕过/缓解：配置 / 代码 / 写法
- 版本时间线：行为随版本的变化（引入 → 警告 → 可关 → 默认关）
- 深入阅读：<链接>
```

**SQLite 实例摘录一（自认 bug 为兼容保留——quirks 第 5 条）**：
- 标题："PRIMARY KEYs Can Sometimes Contain NULLs"；现象：主键列可插入 NULL（多行 NULL 在 UNIQUE 下不冲突）；原因："a historical oversight"。
- 为什么不改（原文）："This is a bug, but by the time the problem was discovered there where so many databases in circulation that depended on the bug that the decision was made to support the buggy behavior moving forward."
- 绕过：给 PRIMARY KEY 每一列显式加 NOT NULL。例外（行为正确的场合）：INTEGER PRIMARY KEY（ROWID 别名，NULL 自动转唯一整数）；WITHOUT ROWID 与 STRICT 表（主键禁 NULL）。
- 配套测试断言：普通 PRIMARY KEY 列插 NULL 断言成功；INTEGER PRIMARY KEY 插 NULL 断言自动转唯一整数；WITHOUT ROWID / STRICT 表插 NULL 断言报错。

**SQLite 实例摘录二（misfeature + 三阶段弃用——quirks 第 8 条）**：
- 标题："Double-quoted String Literals Are Accepted"；危害：拼写错误的带双引号标识符被静默解释为字符串字面量；诱使新手养成坏习惯。原因：兼容 MySQL 3.x。
- 为什么不改（原文）："In hindsight, we should not have tried to make SQLite accept MySQL 3.x syntax, and should have never allowed double-quoted string literals. However, there are countless applications that make use of double-quoted string literals and so we continue to support that capability to avoid breaking legacy."
- 三阶段弃用时间线：3.27.0（2019-02-07）error log 警告 → 3.29.0（2019-07-10）`SQLITE_DBCONFIG_DQS_DDL/DML` 可关 + `-DSQLITE_DQS=0` 编译期默认 → 3.41.0（2023-02-21）CLI 默认禁用（恢复旧行为用 `.dbconfig`）。
- 测试矩阵含义：同一套断言在 DQS 开/关两种配置下预期不同（双引号字符串用例在 DQS=0 下应报错）——行为随版本/配置变化的 gotcha 必须跨版本跑。

**SQLite 实例摘录三（哲学定位类——quirks 第 10 条）**：
- 标题："Dubious SQL Is Allowed Without Any Error Or Warning"；原因："The original implementation of SQLite sought to follow Postel's Law which states in part 'Be liberal in what you accept'."——曾被认为是大好设计；近年偏好已转向严格。
- 为什么不改："There are now millions of applications that take advantage of SQLite's flexible and forgiving design choices..."——legacy 锁定。影响：错误更晚暴露（运行期静默吞错），应用层需自加严格检查；与第 8 条互为表里（DQS 就是"宽容接受"哲学的具体产物）。

**何时"升级为修复"（判定路径，合并 quirks 各条）**：
1. 该行为是否仍被新代码依赖？是 + 可隔离 → 加防御配置（如 -DSQLITE_DQS=0）。
2. 影响面是否足够小？小（如 comma-join "rarely happens in practice"）→ 只提供绕过（括号），不修。
3. 是否有 legacy 依赖？有 → 走三阶段弃用路径（警告→可关→默认关），写明版本承诺。
4. 是否为纯语义立场分歧（如 `1='1'` 为 false）？→ 认定自己正确即不修，清单记为"文档化行为"，对照测试把它当预期差异。
5. 修复涉及文件格式/兼容性？→ 过三条硬约束（性能回归 / 体积 / 兼容）。

## 四、发布 checklist（人工在环的最终闸门）

- SQLite 用在线 checklist 协调发布验证（历史存档 https://sqlite.org/checklists/index.html）；思想来源：《The Checklist Manifesto》（Atul Gawande）。
- 规模：约 **200 项**，每次发布逐项核实。有的条目几秒核完；有的涉及跑好几个小时的测试套件。
- **刻意不自动化**（keep a human in the loop）："有时跑 checklist 条目时发现问题，即使测试本身通过了。需要有人站在最高层审视测试输出，不断追问 'Is this really right?'"
- **持续演化**：发现新问题或潜在问题，就加新条目防止同类问题再发。
- checklist 收录什么：multitest 两行总汇（"0 failures on 44 th3makes and 198583082 tests in (07:16:01)" + SQLITE_SOURCE_ID）；发布平台矩阵（每版本在 Linux、Windows、WinRT、Mac、OpenBSD 上跑 TH3 验证）。

## 五、方法论教训（第一人称反思素材）

1. **先测量，再优化**："without first understanding the bottlenecks of the system, it is difficult to estimate the magnitude of each method's benefit..."（不先弄清瓶颈，就无法估计每种手段收益、不知该优先做哪个。）
2. **直觉会被剖析推翻**：直觉上 SQLite 会从向量化执行受益，但 VDBE_PROFILE 剖析显示花在查询解释上的时间相对 B-tree 探测和取值很少；实测只有 SeekRowid 与 Column 两条指令吃掉绝大多数 CPU 周期。
3. **架构可剖析性本身是资产**："Its architecture enabled us to pinpoint which virtual instructions were responsible for slowing down performance."
4. **测试套件是快速改动的底气**："SQLite's extensive test suite allowed us to quickly integrate our optimizations into a release build with little worry of breaking other components."——外部团队能向主线合入优化的前提是测试兜底。
5. **未来改造三条硬约束（改动的"验收清单"）**：不得对广泛负载谱系造成显著性能回归；收益必须对照源代码与编译库体积权衡；不得破坏向后兼容与跨机器架构兼容。
6. **诚实报告文化**：DuckDB 在 BLOB 基准上遇错无法完成，论文直接写明——**基准报告里失败与缺席要写出来，不许静默丢点**。
7. **工具选择的迭代史**：TH1（TCL 子集重实现）没作为标准测试工具存活，但"did find continued service as a scripting language used to customize the Fossil version control system"——失败的尝试也能在别的角色发挥价值（TH1→TH2→TH3 三次尝试；TH3 首行代码 2008-09-25，2009-07-25 达 100% MC/DC）。
8. **静态分析预期管理**：GCC/Clang -Wall -Wextra 零警告、MSVC 零警告、scan-build 无有效警告（近期 clang 误报多）。冷峻结论："More bugs have been introduced into SQLite while trying to get it to compile without warnings than have been found by static analysis."——消警告的改动也要走测试；目标定为"编译零警告"但不要指望静态分析找 bug。
9. **变异测试对"测试本身"的反思**：gcov 证明每条分支两个方向都走过还不够，还要证明每条分支都对输出产生了影响；无影响分支 = 要么删代码要么测试不足。成本控制两手段：fail-fast + 增量范围（"mutation testing only needs to be performed on blocks of code that have recently changed"）。

## 六、流程与治理沉淀

1. **Test-first 提交闸门**："fossil commit is a *commitment*. When every commit is pushed to the parent repo by default, it encourages a working style in which every commit is tested first."；merge/cherry-pick/revert 只应用到本地工作目录、要求单独 check-in 才落库——"This gives you a chance to test the change first, either manually or by running your software's automatic tests. (Ideally, both!)"；反面教材：Git 的变更可能"还没机会被测试"就落库。autosync 防黑箱："we don't want developers going dark, then showing up weeks later with a massive bolus of changes"；"Beware of a guy in a room."（Jim McCarthy）。
2. **反馈回路控制论**："The larger the feedback loop, the slower the whole system must run in order to avoid loss of control."——把提交攒在私分支、延迟公开 push，会拉大协作者的控制回路。
3. **历史即实验记录（不洗脸）**："Git records history according to the victors, whereas Fossil records history as it actually happened."；无 rebase/squash（"on purpose"）；amend 是"adding a correction record to the repository"，旧信息仍在。取证能力四问："Locate when and by whom faults were injected"；"Exactly reconstruct historical builds"（落地工具：tarball 下载模板 `https://sqlite.org/src/tarball/VERSION/sqlite.tar.gz`，/zip/、/sqlar/ 同理；VERSION 可为 hash 前缀/分支/tag/release/trunk，URL 简单可编入自动化）；"Locate when and why content was added or removed"。变更溯源三问模板（复盘用）："这个故障是何时、由谁注入的？""这个内容何时、为何被加/删？""从这次修复到下一次 release 的路径是什么？"——timeline?from=<bug修复check-in>&ft=major-release 给出修复到下一 major release 的直连路径。check-in 注释帮助所有人理解/记住每次变更的原因。
4. **变更入口纪律**：GitHub 镜像单向只读（"This is a one-way, read-only code mirror. No pull requests or changes are accepted via GitHub."）；"the SQLite project doesn't accept outside contributions from previously-unknown developers"；引用 check-in 一律用 Fossil hash（SHA3-256）。治理事实："95% of the code in SQLite comes from just six programmers, and 62% of it is from the lead developer alone."；质量保证靠"小团队 + 高频可见 + 先测后交"而非流程重装置。对单人/小团队的启示：把"提交"设计成流程里最重、最需要证据（测试通过）的一步。
5. **知识沉淀基础设施：同库互链**：wiki、ticketing、embedded documentation、forum、chat 与代码同仓库——"forum 帖→wiki 页→ticket→commit 的互链 'falls out of the model nearly for free'"，全部内部链接、只用 artifact hash、引用完整性背书；克隆自托管仓库 = 拿到整个网站（含文档自身的全部历史版本）。对照教训：拼装外部服务"你在攒技术债，将来某个部件要换时以成堆死链的形式到期偿还"。
6. **两问框架：结果正确性 vs 健壮性**：sqllogictest 答 "Does the database engine compute the correct answer"（正确性，期望值来自参考引擎对拍）；fuzzcheck 答"fuzzed 输入会不会崩/漏/自相矛盾"（健壮性，头注释明说 "No attempt is made to verify the output"——把 fuzzcheck 当正确性工具是误用）。反思沉淀期望值时两条替代路径：参考实现回填（golden file）或 metamorphic 不变量，后者要求先封死非确定性。
7. **组织冗余与承诺结构**：bus factor（2007 Symbian 原话）："The bus factor being the number of people who have to be hit by a bus to cause all development to stop."——客户可要求、可验收的指标；"除了代码覆盖率，团队应定期过一遍'哪块代码只有一个人懂'"。可靠性承诺 = 商业结构问题：2050 承诺来源是 Airbus 的 40 年机身寿命（"We need you to support this for the life of our airframe, which is 40 years..."）；兑现靠 consortium 资金 + 全职团队 + 诚实预期新技术出现后角色退化为 legacy 维护。测试证据可以是交付物：付费产品里 "there's even a test harness which seems to be an annual thing"。
8. **测试当探针（对第三方依赖的知识沉淀）**：Berkeley DB 事件——"the documentation was sufficiently vague that I was gonna have to write test programs to find out enough detail to make this work."——测试是对供应商文档的审计工具；探明结果要么沉淀为适配层测试，要么升级为"重写"决策（验证成本 ≈ 重写成本时选重写）。客户现场即故障注入库：power cycle、拔网线、磁盘满这类"用户误用"应该进测试用例集，而不是当事故处理；"错误弹在谁的界面上，谁就得能解释/恢复"。
9. **五套账目的共同结构**：发布 checklist（200 项/人工/演化式增条）、gotchas 页（10 字段/诚实分级/Forum 征集）、bug 账目（四年 9 条/发现方式 + 修复时间线）、fuzzcheck 用例库（readme 表/永久重放）、版本库历史（如实记录/注释承载理由/取证查询）——共同点：**只追加、可追溯、开放输入通道、定期被测试本身消费**。

## 七、沉淀执行清单（每次测试/修复后）

**一、定性（先分类，再动手）**
1. 测试失败先查 gotchas 清单：是 bug 还是文档化怪癖？分类决定动作（改代码 / 加防御配置 / 记录为已知差异）。
2. 失败先定性四选一：真损坏 / 假性损坏报告 / 丢持久性（允许）/ 资源泄漏无数据丢失。
3. 内存类失败先排除分配器遮蔽：禁 lookaside（`--lookaside 0 0`）后 valgrind/MSAN 复跑。
4. "轻易发现底层严重 bug"时先怀疑自己的使用方式：对照失效模式清单排查，别急着归因于被测库。

**二、修复与回归（bug 不修测试不收）**
5. bug 修复必须伴随能复现它的测试用例进入测试套件，否则不算修复。
6. 用例写成 red-green 可对拍形式：注入关→过、注入开→红；revert-fix 必须红一次。
7. 固定复现配方：随机性全收进 seed（三元组 (SQL, delay, seed)），测试名编码复现参数，挂了从名字就能人工复现。
8. 复现脚本 + 故障机制解说以注释形式留在测试文件里，永久保留（crash-5.x 范式）。
9. 环境性失败（缺数据/缺环境）与代码失败分开统计，不得混入通过率。

**三、资产回灌（失败即资产）**
10. fuzzer 产物（interesting 用例、crash 输入）统一回灌用例库，CI 全量重放；语料库 readme 记录来源说明。
11. 新发现的"上层合法吞错点"写入 -exclude 表 + 原因注释；系统性失败（某 N 起全挂）先查吞错点是否移位。
12. 变异测试幸存者逐个处置：补测试 / 删代码 / OPTIMIZATION 注释豁免；日常只对最近改动的代码块做变异。
13. 事故与新特性沉淀为新测试模块；测试集保持持续增长。

**四、账目与清单（知识沉淀）**
14. 新 gotcha 套 10 字段模板记录；必须含"为什么不改"权衡，否则不算合格；用态度分级用语诚实分级。
15. 对"错误但暂时不能改"的行为启用三阶段弃用路径并写明版本承诺（警告 → 可关闭 → 默认关闭，保留旧环境 opt-in）。
16. 发现新问题/潜在问题 → 发布 checklist 增补新条目。
17. 致损坏/致数据丢失 bug 记账：机制 + 发现方式 + 修复版本时间线。
18. check-in 注释写清变更理由；不改史、历史如实记录（复盘时的实验日志）。

**五、验证与收尾（声称完成之前）**
19. 性能改动：剖析前后对照 + 无退化声明；基准报告如实写失败与缺席，不许静默丢点。
20. 修复涉及优化/警告清理的，同样走全套测试（"为消警告引入的 bug 比静态分析找到的还多"）。
21. 测试输出/笔记里引用非官方设施（调试宏、内部例程）时记录当时版本号。
22. 引用测试产物时带版本指纹（SQLITE_SOURCE_ID 式），防止"测错了版本"的低级事故。
23. 用变更溯源三问复盘："这个故障何时、由谁注入？""这个内容何时、为何加/删？""从这次修复到下一次发布的路径是什么？"
24. 定期自查测试投入与有效性：测试代码/产品代码比例（SQLite 590:1 / 论文口径 600:1）；bus factor 自查（哪块代码只有一个人懂）。
25. 复盘"通过 ≠ 正确"：自动化全绿后仍要人工站最高层审一遍输出，追问 "Is this really right?"（checklist 人工在环原则的日常化）。

## 八、来源与边界

**来源**：01-sqlite-testing.md（§5 回归政策、§10 checklist、§11 静态分析、§4.1.5 fuzzcheck 沉淀、§4.1.2 OSS-Fuzz 闭环、§7.6 幸存者）；05-sqlite-quirks.md（gotcha 方法论全篇：10 字段、5 档态度、三阶段弃用、4 类权衡、3 实例）；02-sqlite-howtocorrupt.md（§8 四年 9 条账目、归因纪律、四分法）；03-sqlite-th3.md（两行总汇、cov1 子集与模块增长、变异加速、TH1→TH3 迭代史）；06-vldb2022-paper.md（§5 教训段、三条硬约束、诚实报告、2050/矩阵承诺）；07-changelog201.md（bus factor、测试当探针、测试证据交付物、客户现场误用）；08-fault-injection-source.md（crash-5.x 留档、-exclude 表、复现配方）；09-fossil-governance.md（提交闸门、历史如实、取证四问、同库互链、不收外部贡献、团队形态）；10-sqllogictest-fuzzers.md（失败即资产、回灌、两问框架）；04-sqlite-debugging.md（lookaside 排除、非官方设施记版本）；notes/00（red-green 对拍、环境失败分账、修复必带测试、adjacent skill 约定）。

**边界与未决**：
1. TCL 测试写法惯例 / "adapt existing test" 传统：源01 明确声明本页没有这些内容；回归政策里"怎么写用例"的细则缺一手材料。
2. dbsqlfuzz 每日量原文自相矛盾（10 亿/天 vs 5 亿/天），并存未调和。
3. checklist 的 200 项具体条目未抓取：只知规模、机制与演化规则，不知逐项内容。
4. "open source, not open contribution" 的一手表述不在源07（出自 Hipp 其他场合）；素材只有间接证据（付费客户驱动、团队极小全职）。
5. dbsqlfuzz 源码私有：变异策略与覆盖率反馈细节无一手材料。
6. fuzzcheck 不验证输出正确性（头注释 "No attempt is made to verify the output"）——正确性另走 sqllogictest/不变量。
7. TH3 闭源：用例写法无法开源项目复刻，只能借鉴组织方式（模块 × 配置、头部声明适用条件）。
8. 源04 无"如何调试测试失败"专章；调试设施非官方支持随时可变，引用需记录版本。
9. 源06 论文无独立测试体系章节：600:1、100% branch 的出处仍需回 testing.html；论文独有价值是 §5 教训段与剖析实证。
10. crash VFS 注释 vs 代码不一致（atomic512 注释说"每块独立决定"，代码是保守近似统一禁用 trash）——读源码以代码为准；沉淀"文档化行为"时同款风险自查。
11. quirks 清单的 Forum 征集实际运作（谁整理、多久收录、拒收标准）素材中无细节。
12. Fossil 特有机制（shunning/purge/amend 细节）与测试质量关联较弱，只收哲学结论（历史如实、更正以追加记录实现）。
13. SQLite 官方 contributor 政策页（copyright.html / whouse.html）原文未抓取：不收外部补丁政策是二手转述。
14. 相邻 skill 衔接（systematic-debugging / verification-before-completion / code-review-and-quality）按 notes/00 约定只链接不重抄，见 SKILL.md"相邻 skill"节。
