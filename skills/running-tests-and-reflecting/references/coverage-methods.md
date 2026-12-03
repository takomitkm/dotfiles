# coverage-methods.md — 覆盖率度量与补测方法

> SKILL.md 阶段③的展开。通用方法在前，SQLite 实例（100% 声明、testcase()/ALWAYS() 机制、变异测试脚本）作对照例。
> 来源：提取自 `test-skills/sources/` 10 源（主力：01-sqlite-testing §7、03-sqlite-th3 §4-§5，辅以 02/06/07/08/10、notes/00）；合并底稿见 `test-skills/steps/r2-coverage.md`。

## 一、三档覆盖指标

| 档位 | 定义 | 度量对象 | 强度 |
|---|---|---|---|
| 语句覆盖 statement | 被测试套件至少执行过一次的代码行占比 | 源码行 | 最弱、最流行；"XX% test coverage" 不加说明时默认指它 |
| 分支覆盖 branch | 每条机器码分支指令两个方向都至少求值一次 | 编译产物机器码分支 | 蕴含语句覆盖，反之不成立 |
| MC/DC（Modified Condition/Decision Coverage） | 四条定义全要：① 每个判定取遍每种可能结果；② 判定中每个条件取遍每种可能结果；③ 每个入口和出口点都被调用；④ 判定中每个条件被证明能独立影响判定结果 | 判定/条件 | 最强（DO-178B 等安全标准要求） |

- **强弱关系**：100% 分支覆盖蕴含 100% 语句覆盖，反之不成立。示例（原文）：`if( a>b && c!=25 ){ d++; }` 一行可能生成约一打机器码指令；只要任一指令被求值就算"该语句已测试"——哪怕条件恒为假、d 从未自增，语句覆盖也算 100%。分支覆盖下要 100% 至少需 **3 个测试用例**：① `a<=b`；② `a>b && c==25`；③ `a>b && c!=25`。
- **口径选择**：SQLite 的口径是编译产物里的机器码分支，不是源码语句/行——"Every machine-code branch in the SQLite library is tested with multiple platforms and compilers, which makes the code robust for future migrations."。通用建议：默认 branch coverage；关键核心逻辑加 MC-DC；外围组件允许较低目标（分级设标）。
- **短路语言里 branch ≈ MC/DC**：C 的 `&&`、`||` 是短路操作符，二者几乎等价；主要差别在**布尔向量测试**（bit-vector）——只测掩码中"任一位置位"也能拿 100% 分支覆盖，但 MC/DC 第 ② 条可能不满足。补齐办法：对位向量判定逐条件标注测试（见第三节 testcase() 机制）。

## 二、gcov 两轮 meta-test 流程（通用做法）

1. **轮一（meta-test 轮）**：用 `-g -fprofile-arcs -ftest-coverage` 编译测试程序并运行 → `gcov -b` 生成覆盖报告 → gcov 报告冗长难读，用脚本转成人类可读格式 → 确认测试套件确实提供目标覆盖。
2. **轮二（交付轮）**：去掉插桩选项、按交付（as-delivered）编译选项重新编译 → 重跑同一套测试——这一轮才是对产品的真正测试。
3. **校验**：两轮输出必须完全一致；任何差异说明代码里有未定义/不确定行为（bug），或编译器有 bug。关键认知（原文）："The gcov run does not test SQLite because the -fprofile-args and -ftest-coverage options cause the compiler to generate different code. The gcov run merely verifies that the test suite provides 100% branch test coverage. The gcov run is a test of the test - a meta-test."
4. **编译器经验**：过去十年 SQLite 在 GCC、Clang、MSVC 三家都遇到过编译器 bug——插桩代码 ≠ 交付代码，交付配置复跑是对冲手段。
5. **同型对拍（可选加固）**：开/关优化各跑一遍输出必须一致（`SQLITE_TESTCTRL_OPTIMIZATIONS`），计数类用例单独豁免。
6. **发布流程中的位置**：每次发布前，veryquick 测试和 TH3 的覆盖测试都会过一遍 Valgrind（全套跑动态分析不现实，模拟器太慢）。

SQLite 对照例：覆盖构建的编译期开关独立命名（TH3 输出样例带 `-DSQLITE_COVERAGE_TEST`）；th3make 附带 cov.rc（测量覆盖率选项）、min.rc（跑达到 100% 覆盖所需最小测试集）、quick.rc（-Os + SQLITE_DEBUG 跑全部覆盖所需测试，约 3 分钟）——通用化：给"覆盖度量"单独设一个构建开关 + 一个最小测试集 preset，让"验证覆盖达标"分钟级可跑。

## 三、防御代码与逐条件覆盖机制（达到 MC/DC 的实现路径）

**防御代码不删**：写得好的程序总有实践中恒真/恒假的防御性条件，天然挡住 100% 分支覆盖。SQLite 的回答是不删代码，用 **ALWAYS()/NEVER()** 宏包裹并兼作注释。宏有三种定义形态，测试套件每种形态各跑一遍、共三遍，结果必须完全一致：

- 发布形态（直通）：`#define ALWAYS(X)  (X)` / `#define NEVER(X)   (X)`
- 测试形态（断言，违反设计假设时立刻炸出来）：`#define ALWAYS(X)  ((X)?1:assert(0),0)` / `#define NEVER(X)   ((X)?assert(0),1:0)`
- 覆盖度量形态（常量真值，不生成汇编分支指令，从而不参与分支覆盖计算）：`#define ALWAYS(X)  (1)` / `#define NEVER(X)   (0)`

运行时校验：`sqlite3_test_control(SQLITE_TESTCTRL_ALWAYS,...)` 可验证部署时宏确实处于直通形态。

**testcase() 宏**（参数是"希望有测试用例让它既取真又取假"的条件；发布构建里 no-op，覆盖度量构建里生成求值代码、分析时检查真假两侧都有测试）。三种典型用法：

- 边界值两侧强制覆盖：`testcase( a==b ); testcase( a==b+1 ); if( a>b && c!=25 ){ d++; }`
- switch 多 case 落到同一代码块时逐 case 标注：`case OP_Add: case OP_Subtract: { testcase( op==OP_Add ); testcase( op==OP_Subtract ); ... }`
- 位掩码逐位验证：`testcase( mask & SQLITE_OPEN_MAIN_DB ); testcase( mask & SQLITE_OPEN_TEMP_DB ); if( (mask & (SQLITE_OPEN_MAIN_DB|SQLITE_OPEN_TEMP_DB))!=0 ){ ... }`

SQLite 规模：testcase() 宏共 **1184 处**。实现路径总结：短路语言里 branch ≈ MC/DC，用 testcase() 把位向量判定的每个条件补成"独立取遍所有结果"（MC/DC 第 ② 条），即达 100% MC/DC。边界值测试同机制：TCL 和 TH3 都包含大量"恰好压到边界"+"越过边界"的成对用例，testcase() 验证每个边界两侧都被测到。

## 四、SQLite 100% 声明（对照例：范围、例外、历史）

- 总声明：SQLite 核心（含 unix VFS）在 TH3 默认配置下、用 **gcov** 度量，达到 **100% branch test coverage**；FTS3、RTree 等扩展不在此分析范围内（扩展明确承认低于 100%——核心与扩展分级设标）。
- 实测标准：用 TH3 的 **cov1 测试子集**在 **Linux x86 和 x86_64 硬件**上以 gcov 度量。cov1 只是子集："New test modules are added on a regular basis"（新测试模块定期加入）。
- 长期承诺："The SQLite developers are committed to maintaining 100% branch coverage and MC/DC for all future releases"；自 **3.6.17（2009-08-10）** 起的所有发布版本都按此标准测试。
- 历史时间线：TH3 第一行代码 **2008-09-25**；10 个月后 **2009-07-25** 达到 100% MC/DC；设计驱动之一是航空电子制造商与 **DO-178B** 严格测试标准。
- 规模对照：测试代码与脚本 **590 倍**于本体 = **92,053.1 KSLOC**（论文口径 600:1，两源统计时点/口径略有差异）；TH3 约 76.9 MB / 1055.4 KSLOC、50,362 个独立用例、参数化后一次全覆盖约 240 万实例、发布前 soak 约 2.485 亿条。
- 投入产出："Maintaining 100% MC/DC is laborious and time-consuming. The level of effort needed to maintain full-coverage testing is probably not cost effective for a typical application."——全覆盖不是普适目标，按部署广度分级设定；对 SQLite 这种部署极广的基础设施库值得（近年大量特性与性能改进，没有全覆盖测试就不可能实现）。

## 五、变异测试（mutation testing）SOP

**动机**：gcov 证明每条分支两个方向都走过还不够；更进一步要证明每条分支都对输出产生了影响。分支若对输出无影响 → 要么相关代码可删（库更小更快），要么测试套件对该功能测试不足。幸存者衡量的是测试的**断言强度**——检验对象是测试本身。

**SOP（源自 mutation-test.tcl + testing.html，可直接脚本化）**：
1. 必要时把测试 harness 编译成机器码（th3.o）。
2. 必要时把被测源码编译成汇编（gcc `-S` → sqlite3.s）。
3. 遍历汇编定位分支操作；对每条分支：复制原始 .s 文件 → 把该分支改成 **no-op 或无条件跳转**之一（2 个变体）→ 汇编链接 → 运行并检查输出有无错误。
4. 脚本为每轮显示进度，最后显示 **survivors 汇总**。定义："A 'survivor' is a mutation that was not detected by TH3."
5. 幸存者逐个处置：补测试（该分支应该影响输出）；确认无影响则删代码（库更小更快）；纯加速分支加注释豁免。
6. **豁免机制**：源码插入 `/*OPTIMIZATION-IF-TRUE*/` / `/*OPTIMIZATION-IF-FALSE*/` 注释，脚本跳过这些分支。
7. **成本与加速**：每测试最长 5 分钟、每分支 2 变体、20,000+ 分支；fail-fast（harness 编译成一发现错误即退出，多数变异秒级死）+ 增量范围（命令行限定只对最近改动的代码块变异）。

**误报实例（strHash，artifact 55b5fb474）**：把第 58 行 `c!=0` 分支改成 no-op → while 死循环、测试超时失败；改成无条件跳转 → 哈希永远返回 0——但 0 是合法哈希，哈希表退化成链表，查找略慢而最终结果仍正确。这类"只加速不改输出"的分支用注释豁免，不硬凑用例。

**矩阵位置**：multitest.tcl 的 44 个 th3make 里有一行 `t36: test.rc ~MUTATION_TEST ... Ok (00:35:45)`（`~` 是 `-DSQLITE_` 简写，即 `-DSQLITE_MUTATION_TEST`，35 分 45 秒跑完）。

## 六、覆盖率驱动的补测流程（发现未覆盖分支后怎么走）

### 第 1 步：缺口归类——先问"为什么缺"，再决定动作

| 缺口类型 | 识别特征 | 为什么缺 | 动作方向 |
|---|---|---|---|
| 防御性恒真/恒假代码 | 分支某方向实践中不可达 | 好的 C 程序天然有防御代码 | 不删代码；用 ALWAYS()/NEVER() 标注三形态，覆盖度量形态下不计入覆盖 |
| 位向量"任一位置位" | 掩码类判定有分支覆盖但 MC/DC 第 ② 条不满足 | 只测了"任一位=1"，没测"每一位独立影响" | 逐位补 testcase()：每位一个"该位为 1"用例 |
| 边界只测了一侧 | 边界值分支只有 < 或只有 >= 一侧被跑 | 漏写"恰好压线"或"越过边界"用例 | 成对补：`testcase(a==b)`（压线）+ `testcase(a==b+1)`（越线） |
| switch 多 case 共块 | 共享代码块的 case 只到过部分 | 覆盖工具按块报告，共块 case 不易发现漏 | 每个 case 补一个用例并加 `testcase(op==OP_X)` 标注 |
| 变异幸存者 | 分支两方向都跑过，但翻转后测试仍全绿 | 分支对输出无影响：代码冗余或断言不足 | 二选一：删代码或补测试；纯加速分支加 OPTIMIZATION 注释豁免 |
| 故障类别缺失 | 测试清单里没有断电/IO 错误/OOM 之一 | 需求维度没对齐三件套 | 缺哪个补哪个：电源故障、I/O 错误、OOM |

### 第 2 步：写什么用例（SQLite 示例模板，通用可仿）

- 分支双向三件套（分支覆盖最小集）：对 `if(a>b && c!=25){d++;}` 写 ① `a<=b`；② `a>b && c==25`；③ `a>b && c!=25`。
- 边界两侧成对：恰好在边界上 + 越过边界，两类用例成对出现。
- 位掩码逐位：每位一个"该位为 1"用例，保证每个条件独立影响结果（MC/DC 第 ② 条）。
- 幸存者驱动：对每个 survivor，先判断"该分支是否应该影响输出"——应该影响则补能检测的用例；不该影响（纯加速）则标 OPTIMIZATION 注释豁免，不硬凑用例。
- 为覆盖而写的辅助用例也可成立：malloc.test 开头跑两遍 `sqlite3_memdebug_dump`，"纯为覆盖转储逻辑"——明确知道自己在补覆盖而非测行为。
- 相关旁证：故障注入的"第 N 次失败遍历"= 穷举覆盖、可复现、顺带测出这段代码有多少个故障点；随机性只用来扩覆盖面、不决定测试结果。

### 第 3 步：怎么验证"补上了"（验证三连+）

1. 重跑 gcov 轮：未覆盖分支清零，恢复覆盖达标（用最小测试集 preset 快速验证）。
2. 两轮对拍：插桩轮与交付轮输出必须完全一致。
3. red-green 闭环：新补的用例必须先红一次再绿（衔接 verification-before-completion 的新鲜证据纪律）。
4. 变异测试复跑：针对改动代码块范围复跑（增量选项），确认原幸存者被杀或已豁免。
5. 沉淀：新用例进覆盖子集，同时全套装继续增长；bug 复现用例按回归纪律必须进套件（"bug 不算修复，直到暴露它的用例进入测试套件"）。

## 七、覆盖率的边界（覆盖 ≠ 没 bug）

1. **gcov 轮测的是测试套件不是产品**（原文见第二节）——覆盖数字好只说明套件覆盖到位，还要按交付配置真跑并比对输出。
2. **覆盖 ≠ 断言强度**：gcov 证明每条分支两个方向都走过还不够，还要证明每条分支都对输出产生了影响；幸存者暴露断言薄弱处。
3. **MC/DC 与 fuzz 的张力**（策略边界，原文归纳）："达到 100% MC/DC 的代码往往更易被 fuzzing 发现问题；fuzz 表现好的代码往往（远）达不到 100% MC/DC。原因：MC/DC 测试不鼓励带不可达分支的防御性代码；而没有防御性代码，fuzzer 更容易找到出问题的路径。"分工：MC/DC 保"正常使用鲁棒"，fuzz 保"恶意输入鲁棒"，双轨并行。
4. **100% 覆盖 ≠ 100% 完美**："软件没有 100% 完美。"官方 2009-04-01 至 2013-04-15 四年间的 9 个致损坏 bug 全部极其 obscure——即便 100% branch + MC/DC + 590 倍测试代码，隐蔽 bug 仍可能漏过测试进入发布版（账目见 reflect-templates.md）。
5. **成本边界**：全覆盖对典型应用很可能不划算，按部署广度分级设定。
6. **自动化通过 ≠ 真的对**：发布 checklist 刻意不自动化、人工逐项核实（约 200 项）、人审输出追问 "Is this really right?"。
7. **编译器也可能是错的**：插桩代码 ≠ 交付代码，GCC/Clang/MSVC 十年内都出过 bug——交付配置复跑是对冲手段。

## 八、另外三类"覆盖"（口径辨析）

1. **fuzzer 的覆盖率引导**：与分支覆盖度量不同，这是 fuzzing 的反馈信号，在外部 fuzzer 侧（SQLite 例：dbfuzz2.c 用 libFuzzer `-fsanitize=fuzzer`、ossfuzz.c 走 OSS-Fuzz/libFuzzer、fuzzershell.c 走 AFL、dbsqlfuzz 覆盖引导源码私有；fuzzcheck.c 只是重放器，全文无 coverage/mutation/libFuzzer 字样；sqllogictest 本身无覆盖率反馈、靠 golden-file 对拍）。语料按四层覆盖组织：特性定点 / 结构不变性 / 随机覆盖 / 大规模组合。
2. **需求/故障类别的覆盖**：检查测试覆盖是否包含电源故障、I/O 错误、OOM 三件套；缺哪个补哪个。
3. **性能度量（profiling）**：VDBE_PROFILE 编译期选项测量每条 VDBE 指令消耗的 CPU 周期数——"剖析工具内建于产品，给被测系统留剖析出口，是可测性设计的一部分"。
4. **bus factor 覆盖**："除了代码覆盖率，团队应定期过一遍'哪块代码只有一个人懂'"——知识与维护维度的覆盖。

## 九、可执行清单

**度量（每次发版/大改后）**
1. 选覆盖口径：核心逻辑用机器码分支 + MC-DC，外围组件允许较低目标（分级设标）。
2. 插桩构建：`-g -fprofile-arcs -ftest-coverage`（覆盖构建开关独立命名）。
3. 跑覆盖专用最小测试集（min/quick preset 思路，分钟级）。
4. `gcov -b` 出报告，脚本转人类可读格式。
5. 未达标分支进入补测流程。
6. 交付配置重编译重跑同套测试，比对两轮输出，必须完全一致。
7. 发布前固定动作：快速层 + 覆盖测试过动态分析（Valgrind 类）。
8. 结果（覆盖声明 + 两行总汇）记入发布 checklist。

**补测（发现缺口后）**
1. 缺口归类：防御代码 / 位向量 / 边界单侧 / 共块 case / 幸存者 / 故障类别缺失。
2. 按类写用例：双向三件套、边界成对、掩码逐位、每 case 一个、故障三件套缺哪个补哪个。
3. 防御代码用 ALWAYS()/NEVER() 标注而非删除；纯加速分支标 OPTIMIZATION 注释豁免。
4. 验证三连：gcov 恢复达标 → 两轮输出一致 → 新用例 red-green（先红后绿）。
5. 变异测试（关键代码或大改后）：按 SOP 跑；只对最近改动代码块做增量变异；汇总幸存者。
6. 幸存者逐个处置：补测试或确认无影响后豁免；无影响的死代码直接删。
7. 回归纪律：新用例（含 bug 复现用例）进测试套件才算修复完成。
8. 部署前校验：`SQLITE_TESTCTRL_ALWAYS` 类运行时校验，确认防御宏直通。

**节奏建议（照抄 SQLite 分层）**
- 日常：quick.rc 式 3 分钟全覆盖档，改一次跑一次。
- 提交/夜间：fast/test 档（更多测试 + 各种编译开关）。
- 发布前：multitest 式矩阵（数十种编译开关/对齐/sanitizer 组合并行，含 `~MUTATION_TEST` 档）+ 产物按子目录留档 + 两行总汇记入 checklist。

## 十、来源与边界

**来源**：01-sqlite-testing.md（§7 Test Coverage 全章、§8.2 Valgrind、§9 优化对拍、§10 checklist）；03-sqlite-th3.md（§4 Test Coverage、§5 Mutation Testing、*.rc 预设、历史时间线）；06-vldb2022-paper.md（100% 机器码分支口径、600:1、VDBE_PROFILE、因果链）；02-sqlite-howtocorrupt.md（故障三件套补测、四年 9 bug 账目引言）；08-fault-injection-source.md（memdebug_dump 覆盖用例、穷举覆盖旁证）；10-sqllogictest-fuzzers.md（fuzzer 覆盖引导对照表、语料四层组织）；07-changelog201.md（bus factor 一条）；05-sqlite-quirks.md（配置维度覆盖旁证）。

**边界与未决**：
1. TH3 与 mutation-test.tcl 专有（源码需 license）；只有页面级流程描述，脚本内部实现（如何解析汇编、识别分支操作、处理优化器生成的分支变形）不可得。
2. strHash 例子的 artifact 55b5fb474 只被提及，具体代码未展开。
3. gcov 报告转换脚本内容未给出（只说"用简单脚本转换成人类友好格式"）。
4. `-DSQLITE_COVERAGE_TEST` 与 testcase()/gcov 构建的精确对应关系是合理推断，原文未在同一处明说。
5. 一般项目"多少覆盖率才够"没有通用数字：源里只给 SQLite 双门槛（核心 100% branch+MC/DC、扩展允许 <100%）与"典型应用可能不划算"的成本判断。
6. 外部 fuzzer 的覆盖率反馈细节私有（dbsqlfuzz 未证实细节；dbfuzz2/ossfuzz 只有 libFuzzer 一层描述）。
7. 两轮输出对拍未给出自动化 diff 的具体工具/命令（TH3 侧靠版本指纹 + grep "^ " 前缀辅助人工审）。
8. 600:1 与 590 倍口径差：两源统计时点/口径略异，引用时注明出处。
9. 非短路语言的 MC/DC 处理素材仅限 C 短路语境；TCL 测试文件的具体写法惯例源01 明确声明没有。
