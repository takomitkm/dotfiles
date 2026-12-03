# run-strategy.md — 执行分层总表与循环测试完整跑法

> SKILL.md 阶段①②的展开。通用做法在前，SQLite 实例（数字全表、具体 harness）作对照例。
> 来源：提取自 `test-skills/sources/` 10 源（主力：01-sqlite-testing、03-sqlite-th3、08-fault-injection-source、10-sqllogictest-fuzzers，辅以 02/04/05/06/09、notes/00-integration-notes.md）；合并底稿见 `test-skills/steps/r1-run-strategy.md`。

## 一、执行分层总表

通用分层口径是**触发时机**：改一次 / 每天多次 / 提交或夜间 / 持续后台 / 构建时 / 发布前 / 修复后兜底 / 周期性。原则：反馈回路越小，系统越能安全快跑；"改一次"必须跑得起（分钟级），否则没人会跑。

| 层 | 触发时机 | 跑什么 | 规模/时长（SQLite 对照例） |
|---|---|---|---|
| L0 改一次 | 写完代码、check-in 前 | 快速子集（除 anomaly/fuzz/soak 外的大部分测试） | veryquick 约 30.47 万用例，几分钟；TH3 `quick.rc` 全覆盖约 3 分钟、全量覆盖 < 5 分钟 |
| L1 每天多次 | day-to-day maintenance | 全覆盖快速回归；快速内存检查（更频繁/更长）；崩溃测试（repeats 可调小） | TH3 全覆盖 < 5 分钟（单次运行样例 1,442,264 tests / 213.741 秒）；crash.test repeats=100，分钟级 |
| L2 提交/夜间〔推断档〕 | 提交前后台过夜 | 更多测试 + 各种编译开关组合（fast/test/memdebug 档） | 单档 11 分钟~1 小时 50 分（multitest 样例各行）；multitest.tcl 全程 7:16:01 @ 3 核（官方口径 12–24 CPU 小时） |
| L3 持续后台 | 常驻 | fuzzer 常驻多核跑 trunk | dbsqlfuzz 约 16 核、每实例每秒约 400 用例、每天 5 亿~10 亿（原文两说并存） |
| L4 构建时 | 每次 make test | 重放历史 interesting 用例（+ 不变量检查 + recovery）；泄漏检测自动执行 | fuzzcheck 重放几千个（从数十亿历史用例中挑出） |
| L5 发布前 | 每个 release | 九件套（见下） | 数小时~数天 |
| L6 回归兜底 | 每次修复后 | 回归用例永久进入 L0/L1 的每次运行 | 累计成千上万条回归用例 |
| L7 周期性〔推断档〕 | 定期 | bus factor 回归检查（哪块代码只有一个人懂）；新测试模块定期加入（cov1 只是子集） | — |

**配套的分支纪律**（Fossil 并行开发收益）：分支分 Development / Testing / Release 三类并行——实验跑在分支里不污染主线，新人在分支干活不危及主线稳定；长跑中途切分支用多工作目录（见第四节"多 checkout 保长跑"）。

**L5 发布前九件套**（SQLite 对照例，通用项目按需裁剪）：
① 全套 4 套 harness 多平台多编译配置全绿（Linux/Windows/WinRT/Mac/OpenBSD）；② TH3 soak 约 2.485 亿条（test-ex.rc）；③ veryquick + TH3 覆盖测试过 Valgrind；④ 开/关优化两遍对拍；⑤ UB 矩阵（-ftrapv / -fsanitize=undefined / MSVC /RTC1 × char 符号性 × 32/64 位 × 大小端 × 多架构）；⑥ 覆盖两轮制（gcov 轮 + 交付配置轮）；⑦ multitest 矩阵（44 个 th3make、198,583,082 个测试、12–24 CPU 小时）；⑧ 变异测试（20,000+ 分支 × 2 变体，可只测最近改动块）；⑨ 发布 checklist 约 200 项人工逐项。

## 二、各 harness 规模/时长/频率（SQLite 数字全表）

| harness | 用例基数 | 参数化后一次全量 | 一次耗时 | 频率档 |
|---|---|---|---|---|
| TCL | 51,445 个独立用例（1390 个文件、23.2MB 脚本） | 数百万条独立测试 | 全套"数小时" | veryquick 子集（30.47 万，几分钟）= 每次 check-in；全套 = 发布前 |
| TH3 | 50,362 个独立用例（1055.4 KSLOC / 76.9MB；1444 模块、47+ 配置） | 全覆盖跑约 240 万实例 | 全覆盖 < 5 分钟；单次运行样例 1,442,264 tests / 213.741 秒 | 快速回归 = 日常维护每天多次；soak = 发布前 |
| TH3 soak（test-ex.rc） | — | 发布前 soak test 约 2.485 亿（248.5 million）条测试 | 长时间运行档 | 发布前 |
| SLT（sqllogictest） | 720 万条查询、1.12GB 测试数据 | 对拍 PostgreSQL/MySQL/MSSQL/Oracle | — | 跨引擎对拍（运行频率源内未写明） |
| dbsqlfuzz | 336 个种子文件 | — | 每实例每秒约 400 用例 | 常驻约 16 核跑 trunk；每天约 10 亿次变异（§2）/ 5 亿用例（§4.1.3，原文两处不一致，两说并存） |
| fuzzcheck（重放器） | 从数十亿 fuzz 用例中挑出几千个 interesting | 随 `make test` 重放 | — | 每次 make test |
| multitest.tcl（TH3 矩阵） | 44 个 th3make、198,583,082 个测试 | — | 总耗时 7:16:01（3 核，--jobs 3）；官方口径 12–24 CPU 小时/次 | 发布前最终验证 |
| mutation-test.tcl | 分支指令 20,000+ 条 × 每条 2 个变体 | — | 每个测试最长 5 分钟；多数变异几秒内死（fail-fast） | 发布前；可限定只测最近改动的代码块 |
| crash.test（TCL 崩溃测试） | repeats=100（注释留 `#set repeats 10`） | — | 全套跑一遍分钟级 | 日常开发可调小 |

## 三、跑多少遍（同一套测试的重复维度）

1. **开/关优化两遍**：整套测试跑两遍，一遍开优化、一遍关优化（`SQLITE_TESTCTRL_OPTIMIZATIONS`），两遍输出必须完全相同；只有"计数验证优化确实省了计算"的用例单独豁免。
2. **ALWAYS()/NEVER() 宏三形态各一遍（共三遍）**：发布形态（直通）/ 测试形态（assert）/ 覆盖度量形态（常量），三遍结果必须完全一致；部署前再用 `sqlite3_test_control(SQLITE_TESTCTRL_ALWAYS,...)` 验证处于直通形态（机制详见 coverage-methods.md）。
3. **覆盖度量两轮制**：插桩轮（meta-test，测的是测试不是产品）+ 交付轮（真测试），两轮输出必须一致——完整流程见 coverage-methods.md。
4. **故障注入瞬态/持续两遍**：每个故障点按"只失败一次"（repeat=1/0）与"首次失败后持续失败"（repeat=10^6/10^7，等效持续）两种模式各跑一遍（`foreach ::iRepeat {0 10000000}`）。
5. **UB 检查矩阵**：`-ftrapv`（GCC）/`-fsanitize=undefined`（Clang）/`/RTC1`（MSVC）各跑全套；`-funsigned-char`/`-fsigned-char` 各跑一遍；32 位与 64 位、大端与小端、多种 CPU 架构上重复。
6. **平台矩阵**：发布前在 Linux、Windows、WinRT、Mac、OpenBSD 上各跑一轮 TH3 验证；"每一条机器码分支在多个平台与多个编译器上测试"。
7. **编译器矩阵**：th3make 可指定 GCC、Clang、MSVC 分别编译运行。第二类价值（抓的不是编译器自身 bug，是代码可移植性 bug）：一家编译器容忍的错误代码另一家拒绝——MSVC 容忍 LPBOOL 参数位传 `false`（GCC 拒绝）、clang/GCC 专属旗标 `-Wno-...` 打 MSVC 报 D8021；收跨工具链/第三方代码必须换编译器各编一遍。
8. **配置矩阵**：同一批测试模块 × 47+ 种配置（UTF8/UTF16、页面大小、journal 模式等），模块头声明适用条件、按配置自动筛选可运行模块；multitest 样例里 44 个 th3make 覆盖 cov/vfs-cov/test/quick/fast/memdebug/test-ex × alignment1-7 × valgrind × -fsanitize=undefined × -m32。
9. **版本矩阵**（行为随版本变化的条目必须跨版本跑）：TRUE/FALSE（3.23.0+）、DQS 警告（3.27.0）、DQS 可关（3.29.0）、STRICT（3.37.0）、CLI 默认关 DQS（3.41.0）；配置变体至少两组：默认编译 vs `-DSQLITE_DQS=0` / `-DSQLITE_ENABLE_ICU` / `-DSQLITE_DEFAULT_FOREIGN_KEYS=1`。

## 四、慢工具的取舍（什么跑什么不跑）

- **Valgrind**：模拟器，慢到"工作站跑 Valgrind ≈ 智能手机原生性能"，全套不现实 → 每次发布前，veryquick 测试和 TH3 的覆盖测试过一遍（multitest 样例中两个 valgrind 档各 56/63 分钟）。通用原则：慢动态分析只进发布档、只跑子集。
- **memsys2（SQLITE_MEMDEBUG）**：检查项与 Valgrind 相同但快得多 → 更频繁地检查、跑更长的测试。快速版与慢速版互补、各占一个频率档。
- **assert**：开启慢约 3 倍 → 生产构建关（NDEBUG），测试构建开（SQLITE_DEBUG）；`-DSQLITE_ENABLE_EXPENSIVE_ASSERT`（昂贵断言）只进 test.rc 档，不进 fast.rc 档。
- **变异测试**：全量太慢（20,000+ 分支 × 2 变体 × 最长 5 分钟/测试）→ 两个加速：① fail-fast（harness 编译成一发现错误即退出，多数变异几秒内死）；② 命令行限定只对最近改动的代码块做变异。
- **fuzzcheck 语料**：不重放全部历史（数十亿），只重放几千个 interesting 用例；全量重放属于 fuzzer 常驻跑。
- **多 checkout 保长跑**：长跑测试进行中要切稳定分支答疑时，用多工作目录切分支，不打断正在跑的测试。

## 五、每次运行的固定动作（跑前/跑中/跑后）

- **跑前（版本指纹自证）**：TH3 输出开头打印 SQLITE_SOURCE_ID 并与运行期 `sqlite3_sourceid()` 交叉核对、列出编译期选项，结尾重复版本 ID；错误行固定以单个空格开头（`grep "^ "` 可抽）。通用化：任何 harness 都应输出"构建指纹 + 编译配置"，可 grep 的失败行前缀。
- **跑中（泄漏检测内建）**：每一次测试运行自动跟踪系统资源并报告泄漏（内存、fd、线程、mutex），零配置；fuzzcheck 每用例跑完内存必须归零，非零即 exit(1)。
- **跑后（故障注入类收尾）**：`PRAGMA integrity_check` 例行体检；OOM 组再查 `sqlite_open_file_count==0`；cksum 校验 = 注入前 / 无故障跑完两个合法值之一。
- **跑后（记录）**：multitest 底部两行总汇（失败总数、测试总数、总耗时、SQLITE_SOURCE_ID）记入发布 checklist；各 th3make 的全部构建产物与输出按子目录留档供测后分析。
- **跑后（定性）**：失败先分类——真损坏 vs 假性损坏报告 vs 丢持久性（I/O barrier 语义下允许）vs 资源泄漏无数据丢失；环境变量（journal 模式、synchronous、文件系统类型、SQLite 版本、是否 mmap）要记录，它们正是触发条件。
- **人工在环**：发布 checklist 约 200 项逐项人工核实、刻意不自动化（"keep a human in the loop"）；有的条目几秒核完，有的涉及跑好几个小时的测试套件；需要有人审视输出追问 "Is this really right?"——即使测试本身通过了也可能发现问题。

## 六、循环测试（loop testing）完整跑法

> 注意：官方 testing.html 没有单列 "loop testing" 章节；"循环式"跑法体现在三类异常测试 + 变异测试 + 索引不变性循环中。以下为合并归纳，引用时不要当官方术语。

### A. 失败点递进循环（OOM / I/O 错误共用骨架）

1. **循环什么**：同一个被测操作（一段 SQL/事务），故障注入点 N 从第 1 次（第 1 次分配 / 第 1 次 I/O 调用）开始。
2. **每轮做什么**：设定"第 N 次失败" → 执行操作 → 断言：要么故障未触发且操作成功，要么故障触发且操作以合法错误失败（OOM 族 = 错误码 7 / "out of memory"；不允许"底层失败上层报成功"或"没失败却报错"）。
3. **推进**：N+1，重跑同一操作；每轮前恢复同一磁盘状态（快照 restore）+ PRNG 存档/恢复（保证可复现）。
4. **何时停（自然终止，无需预知总次数）**：
   - OOM：`sqlite3_memdebug_fail` 返回 0 = 该操作根本做不了 n 次分配 → 更大的 N 白试，停。
   - I/O：本轮结束时 `pending` 仍 > 0 = 本轮 IO 调用总数 < N → 更大的 N 不可能失败，停（`-count 100000000` 只是安全阀）。
   - faultsim 泛化版：`nfail==0`（本轮没注入成功）→ 停。
5. **跑多少遍**：整套循环跑两遍——瞬态（只失败一次）与持续（首次失败后一直失败，用 `nRepeat=10000000` 实现等效持续）。

### B. 崩溃测试循环（crash.test / TH3 快照式）

- **TCL 子进程式**：spawn 子进程执行操作、在写操作中段崩；`-delay` 从 1 递增换崩点；每轮换 seed（`int(abs(rand()*10000))`）；崩后父进程重开库，断言 signature（count + 各列 md5）等于崩前 + integrity_check。
- **fin 提前终止技巧**：delay 递增到某一轮"事务直接跑完没崩"（返回 `{0 {}}`）→ 说明后面没有更多 sync 点 → 置 fin=1 break。这把"事务里有几次 sync"变成被测事实。
- **TH3 快照式**（嵌入式，无子进程）：内存 VFS 在第 k 次 I/O 后做快照 → 每轮把快照点后移 → 回滚到快照、注入随机断电型损坏、重开库验格式与事务完整性 → 对每个快照用不同随机损坏重复多次 → 直到操作完整跑完一次不触发快照。
- **规模**：crash.test 顶部 `set repeats 100`（注释留 `#set repeats 10`，日常开发可调小）；crash-3.x 循环 100 次，每轮 delay=$i%5+1 + 新 seed + SQL 夹带 `SELECT random() FROM abc LIMIT $i` 改变 PRNG 消耗；(delay, file, seed) 三元组确定 ⇒ 磁盘终态确定 ⇒ 断言稳定。

### C. 变异测试循环

1. 循环什么：汇编文件里每条分支指令（20,000+ 条）。
2. 每轮：复制 sqlite3.s → 把该分支改成 no-op 或无条件跳转（每分支 2 个变体）→ 汇编链接 → 跑 TH3 查错。
3. 停止：遍历完所有分支；汇总 "survivors"（未被检出的变异）。
4. 时长控制：每测试最长 5 分钟，但 fail-fast（首个错误即退）使多数变异几秒死；命令行限定只变异最近改动的代码块。
5. 误报豁免：`/*OPTIMIZATION-IF-TRUE*/` / `/*OPTIMIZATION-IF-FALSE*/` 注释标记"只加速不改输出"的分支，脚本跳过。（完整 SOP 见 coverage-methods.md。）

### D. 索引不变性循环（sqllogictest index 组）

同一大组 DELETE/INSERT/SELECT/UPDATE 语句反复跑多遍，每遍之间插入不同的 CREATE INDEX / DROP INDEX；断言每遍结果相同（"结果与索引在不在无关"）。test/index/ 下 8 个子组（between, commute, delete, in, orderby, orderby_nosort, random, view）都是这个形态。通用化：任何"查询结果不应依赖物理结构"的不变量都可套此循环。

### E. 等价改写循环（fuzzcheck 查询不变量）

对成功执行的纯 SELECT 的每一行，构造最多 99999 个等价变体（包投影/DISTINCT/ORDER BY/WHERE 等值过滤），逐一验证复现同一行；非确定性函数与粘性 PRAGMA 场景自动关闭检查（避免假阳性）。通用化：metamorphic testing——对每个输出构造语义等价的替身计算，二者必须一致。

### F. 红绿对拍循环（实战纪律）

- 故障注入测试先在"确定失败注入点"上对拍：注入关→过、注入开→红，red-green 闭环，确认测试自身有效。
- 声称修复完成前 revert-fix 必须再红一次（衔接 verification-before-completion skill）。

## 七、一次改动的标准跑法（可执行清单）

1. **改动就位**：merge/更新只落工作目录，未提交状态 = 闸门起点。
2. **第一跑（分钟级）**：跑 L0 快速子集（等价物：quick.rc 思路——全覆盖约 3 分钟、退出码 0/非 0 判定、错误行有固定可 grep 前缀）。过了才谈提交。
3. **若改的是持久化/资源路径**：追加故障注入循环——OOM 与 I/O 错误按"第 N 次失败遍历 + 瞬态/持续两遍"跑，崩溃类按"delay 递增 + 每轮换 seed"跑；每轮后 integrity_check + 泄漏检查（fd 归零、内存归零）。
4. **若改的是修复**：确认暴露该 bug 的新用例已进套件（回归纪律），并做红绿对拍（注入开→红、revert-fix→红）。
5. **失败当场定性**：真失败 / 环境性失败（如缺数据，MinGW 147/147 全绿 vs MSVC 147/138 的 9 个 Opencc 失败要分开统计）/ 假性损坏 / 文档化怪癖（先查 gotchas 清单）。
6. **需要白盒调试时**：换调试跑法——调试构建 + 禁 lookaside（`--lookaside 0 0`）+ valgrind/MSAN 下复跑；测试名/输出里带回 (SQL, delay, seed) 复现三元组（详见 debug-failures.md）。
7. **提交**：显式 commit（带说明）→ 推送；跳过测试的代价立即公开化。
8. **后台持续**：fuzzer 常驻多核跑；产出的 interesting 用例回灌用例库，随 make test 重放（fuzz 发现不复丢）。
9. **发布前**：走 L5 九件套；两行总汇（失败数/测试数/时长/版本指纹）记入 checklist。

## 八、来源与边界

**来源**：01-sqlite-testing.md（两级节奏、harness 数字、跑多少遍、慢工具、固定动作）；03-sqlite-th3.md（TH3 分层、*.rc 预设、multitest 矩阵、变异成本、发布平台矩阵）；08-fault-injection-source.md（循环测试 A/B 骨架）；10-sqllogictest-fuzzers.md（fuzzcheck 重放、分片、索引不变性、等价改写）；02-sqlite-howtocorrupt.md（最小故障注入集、失败定性）；04-sqlite-debugging.md（调试跑法变体）；05-sqlite-quirks.md（版本/配置矩阵）；06-vldb2022-paper.md（600:1、因果论证）；09-fossil-governance.md（提交闸门、多 checkout、反馈回路）；07-changelog201.md（基本排除：无"怎么跑"内容）；notes/00（147/147 分账、red-green）。

**一手来源 URL（2026-11-08 逐个实测 [200] 可达；想学 SQLite 测试从这几页进）**：

| 页面 | URL | 内容定位 |
|---|---|---|
| testing.html | https://www.sqlite.org/testing.html | 测试体系总纲（harness、覆盖、注入、checklist） |
| th3 | https://www.sqlite.org/th3.html | TH3 专有 harness 的公开方法论 |
| howtocorrupt | https://www.sqlite.org/howtocorrupt.html | 失效模式 8 大类 + 9 个历史损坏 bug 账目 |
| quirks | https://www.sqlite.org/quirks.html | gotcha 清单方法论（10 字段模板的范本） |
| debugging | https://www.sqlite.org/debugging.html | 调试设施与观测手段 |
| whynotgit | https://www.sqlite.org/whynotgit.html | 提交闸门与治理（为什么不用 Git） |
| whyfossil | https://www.sqlite.org/whyfossil.html | 同上，SQLite 侧视角 |
| fossil-v-git | https://www.fossil-scm.org/home/doc/trunk/www/fossil-v-git.wiki | 同上，Fossil 侧视角 |
| VLDB 2022 论文 | https://www.vldb.org/pvldb/vol15/p3535-hipp.pdf | 600:1、剖析驱动优化、三条硬约束 |
| 源码树 README | https://www.sqlite.org/src/doc/trunk/README.md | 亲手跑套件的入口 |
| 文档导航 | https://www.sqlite.org/docs.html | 总入口 |
| Fossil 命令索引 | https://www.fossil-scm.org/home/doc/trunk/www/permutedindex.html | Fossil 上手 |

sqllogictest 页面在 www.sqlite.org/sqllogictest/（独立域名已不解析，见 test-design-playbook 第 13 节）。

**边界与未决**：
1. "每晚/nightly"无官方明文：L2"提交/夜间"档是按"12–24 CPU 小时 ≈ 一晚"与 fast/test 档定位的合理归档，非官方文档原话。
2. dbsqlfuzz 日量两说并存：§2 写 10 亿/天，§4.1.3 写 5 亿/天（16 核 × 400/秒推得），原文自身不一致，并存不调和。
3. veryquick 的确切构成（make 目标定义）不在源内；只知道"除 anomaly、fuzz、soak 之外的大部分测试、约 30.47 万用例、几分钟"。
4. soak 的具体内容与停止条件（小时数/迭代数）源内未给（test-ex.rc 只标"长时间运行"）。
5. SLT 的运行频率未写明（720 万条查询的规模有，"多久跑一次"没有）。
6. mutation-test.tcl 全量成本无实测时长（20,000+ 分支 × 2 变体 × 最长 5 分钟 = 上限约 3,300+ 小时，源内只给加速手段）。
7. "loop testing"非官方术语（官方页无此章节），是本笔记对三类异常测试+变异+索引不变性循环的合并归纳。
8. 07 号源基本无贡献（2016 年访谈自述未覆盖测试体系）；其电源循环场景、测试套件当交付物两条归反思域。
9. notes/00 的 147/147 与 147/138 是本机 librime 实战案例的验证矩阵数字，仅取"环境性失败与代码失败分开统计"的方法论，不代表 SQLite 任何套件规模。
