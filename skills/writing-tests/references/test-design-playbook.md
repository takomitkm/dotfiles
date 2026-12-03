# 测试设计手册（分层、组织、golden-file 对拍、生成与沉淀）

> SKILL.md 第 2 阶段（分层设计）与第 5 阶段（参数化与补全）的展开。SQLite 的测试体系为解剖标本，抽出任何项目可用的设计决策；全部数字保留作量级参照。合并自步骤 w2-design.md。

## 1. harness 选型与分工（一个被测库配多套独立 harness）

**四大 harness**：

| harness | 语言/形态 | 定位 | 规模数字 |
|---|---|---|---|
| TCL Tests | TCL 脚本 | 与核心同源码树、开发期主力测试 | 测试脚本 **1390 个文件共 23.2MB**；**51445 个独立用例**，大量参数化 → 一次完整跑**数百万**条；另 TCL 接口 C 代码 27.2 KSLOC |
| TH3 | C（专有） | 100% branch + 100% MC/DC；嵌入式平台；只用公开接口、按部署配置测编译产物；完整测试=多次运行生成多个测试程序、链接同一 SQLite 库、在目标平台分别运行 | **76.9MB / 1055.4 KSLOC**；**50362 个独立用例**，高度参数化 → 一次全覆盖约 **240 万**实例；发布前 soak 约 **2.485 亿**条 |
| SQL Logic Test (SLT) | .slt 脚本 | 跨引擎对拍（PostgreSQL、MySQL、SQL Server、Oracle 10g），验证同一 SQL 答案一致 | **720 万条查询，1.12GB 测试数据** |
| dbsqlfuzz | libFuzzer + 自定义 mutator（专有） | **同时变异 SQL 和数据库文件**，到达只变异单侧到不了的错误状态 | **336 个种子文件**；每天约 **10 亿**次变异（另一处写 5 亿/天，原文两处不一致，并存） |

**四大之外的专项小程序**：`speedtest1.c`（典型负载性能基线）、`mptester.c`（多进程并发读写压力）、`threadtest3.c`（多线程压力）、`fuzzershell.c`（跑部分 fuzz）、`jfuzz`（libFuzzer，针对 JSON 函数的 JSONB 输入）。

**多套独立 harness 的设计理由**：不同 harness 用不同语言/形态/检查目标，从不同角度打同一个库——"多样性本身是设计目标"（extremely diverse）；多个独立开发的 fuzzer 是好事，隐蔽问题更可能被 uncover（两个 fuzzer 只共享 libFuzzer 底座，由不同团队写维护）。

**harness 的历史演进教训**：TH1（TCL 子集的可移植重实现，没活下来但成了 Fossil 脚本语言）→ TH2（运算符前缀记法脚本语言）→ TH3（C 程序生成器，2018-05-19 时已超 50 万行源码/1709 个文件）——为在 TCL 无法编译的 SymbianOS 上测试而生；航空电子厂商兴趣促成按 **DO-178B** 严格标准设计。失败的尝试也能在别的角色发挥价值；工具选型允许多次迭代。

## 2. 测试层级决策表（23 行）

判断入口是"被测对象/风险"，每行给具体形态与验收。

| # | 被测对象/风险 | 用哪类测试 | 具体形态与验收 |
|---|---|---|---|
| 1 | 核心逻辑的常规功能路径 | 参数化功能用例 | 只用公开接口写；同一用例 × 配置矩阵跑；回归速度分钟级 |
| 2 | 编译产物/交付物本身（编译器可能引入 bug） | 按部署配置的"测产物"层 | 用交付编译选项重编译重跑；与插桩轮输出比对必须一致；"Test what you fly and fly what you test" |
| 3 | 结果正确性（求值逻辑算没算对） | golden-file 对拍 / 差分测试 | 人写 prototype（不写答案）→ 参考实现 completion 回填 → 被测实现 validation 对拍；或 metamorphic 不变量（等价改写必须同结果） |
| 4 | 跨实现一致性 / 迁移目标引擎 | 跨引擎对照用例 | 同一脚本喂多引擎；差异用条件记录 + 同 label 显式化；对照前先查差异清单 |
| 5 | 内存耗尽路径（OOM） | 异常注入循环 | 仪器化 malloc 第 N 次分配失败，N 递增至自然收敛；瞬态+持续各一遍；验收=报资源错误或成功、资源归零 |
| 6 | I/O 失败路径（磁盘满/硬件故障/网络中断） | 异常注入循环 | 替身文件层第 N 次 I/O 后注错，N 递增；persist 双模式；exclude 固化合法吞错点；收尾结构检查 + checksum 集合断言 |
| 7 | 崩溃/断电的持久化正确性 | 崩溃测试（子进程 + 快照循环） | 子进程中途崩 + 写重排/破坏；或内存快照回滚+随机断电型损坏（每快照换种子重复多次）；验收=全做完成全回滚 + 结构检查；合法结局集合断言。断电必须模拟（真实断电不可行） |
| 8 | 多种失败叠加 | 复合失败测试 | 崩溃恢复中再注入 I/O 错误/OOM |
| 9 | 恶意/畸形输入的健壮性（crash、断言、泄漏） | fuzz（结构感知） | 状态与操作**一起**变异的复合输入；harness 环境先加固；验收=不崩不漏 |
| 10 | 畸形文件 | 畸形文件用例 + fuzz | 良构文件改字节三类（数据中段→内容变仍良构；未用字节→无影响；**结构定义字节→必须报"损坏"错误码**且无溢出/解引用）；每类至少有用例 |
| 11 | 结果自洽性（无参考答案时） | metamorphic 不变量检查 | 每行结果必须被等价改写复现；前提=非确定性已封死（见 invariants-catalog.md 第 3.4 节） |
| 12 | 边界值（最大列数、语句长度、整数极值） | 边界值测试（两侧成对） | 恰好推到定义边界 + 越过边界报错 |
| 13 | 已知 bug 不复发 | 回归测试 | bug 不算修好，直到会展现它的新用例进套件；崩溃测试文件的注释保留 bug 复现脚本 |
| 14 | 优化器不改变语义 | 禁用优化对拍 | 全套开关优化各一遍输出必须一致；计数类用例豁免 |
| 15 | 有无索引结果一致（结构不变性） | 索引不变性循环 | 同一查询组 × CREATE/DROP INDEX 循环反复跑 |
| 16 | 并发（多进程/多线程） | 专项压力程序 | 多进程并发读写 / 多线程压力程序；锁持有断言辅助 |
| 17 | 性能（有没有变慢 / 典型负载什么水平） | 基准程序 + 剖析 | 基线程序；改动前后剖析图对照、声明无 appreciable degradation；基准纪律见第 10 节 |
| 18 | 覆盖数字是否可信 / 测试是否真有效 | meta-test + 变异测试 | 插桩轮验证套件覆盖；变异找 survivor（机制见 invariants-catalog.md 第 4 节） |
| 19 | 未定义行为 / 编译器差异 | UB 检测构建矩阵 | sanitizer 各跑全套；char 符号性两遍；32/64 位 × 大小端 × 多架构；补故意触发 UB 的用例（如 `SELECT -1*(-9223372036854775808);`）；源头规避示例：SQL 里整型列相加不直接用 C 的 `+`，先查溢出、会则改用浮点加法 |
| 20 | 资源泄漏 | harness 内建检测 | 每次运行自动跟踪报告（零配置）；用例收尾内存归零 |
| 21 | 长时间稳定性 | soak 档 | 长跑 preset；与日常档物理分离 |
| 22 | 引擎怪癖/版本行为差异 | 断言用例 + 版本×配置矩阵 | 怪癖固化为具体断言；跨版本跑；配置变体至少两组 |
| 23 | 环境性失败与代码失败的区分 | 验证矩阵统计口径 | 环境缺数据造成的失败单独归类 |

**测试投入配比基准**：测试代码与脚本 590 倍于本体（92053.1 vs 155.8 KSLOC）；"over 600 lines of test code for every line of code"。自检问句：自己项目的测试投入是否严重偏低。

## 3. 节奏与档位（什么时候跑哪一档）

- **check-in 前**：子集 **"veryquick"**，约 **30.47 万**用例，包含除 anomaly、fuzz、soak 之外的大部分测试；设计思想="足以抓住大多数错误，但只需几分钟而不是几小时"。
- **日常工作**：全覆盖回归 **< 5 分钟**（工作站），"改一次跑一次不心疼"。
- **发布前**：所有测试在**多个平台、多种编译期配置**下全部跑通；soak 约 2.485 亿条；veryquick 和覆盖测试都过一遍内存检查器（模拟器太慢，只跑子集）。
- **rc 分档 preset**（40+ 个文件，把常用参数组合命名而不是超长命令行）：
  - `quick.rc`：8 个参数，跑快速 100% 覆盖测试（3 分钟），-Os + DEBUG；
  - `cov.rc`：测覆盖率；`min.rc`：100% 覆盖所需最小测试集；
  - `fast.rc`：大多数测试（跳过 soak）+ 交付编译选项（如 -O3）；
  - `test.rc`：同 fast 的测试集但不优化 + DEBUG + 昂贵断言；
  - `test-ex*.rc`：长时间 soak；`memdebug.rc`：+ 内存调试分配器；`extensions.rc`：开扩展；`alignmentN.rc`：给知名下游的对齐组合。
- **发布矩阵**：自动编译含变体（sqlite3.c / sqlite3udl.c=-DSQLITE_ENABLE_UPDATE_DELETE_LIMIT / sqlite3ss.c=-DSQLITE_SMALL_STACK 三个合并版变体），并行跑 **44 个**组合（各档 × 对齐 × sanitizer × valgrind × -m32 × 换编译器 × 编译开关），实测 "0 failures on 44 th3makes and 198583082 tests in (07:16:01) 3 cores"；一次 multitest 耗 **12-24 CPU 小时**；全部产物按子目录留档供测后分析；底部两行汇总（失败数、测试总数、总时长、版本 ID）**记入发布 checklist**。
- **发布 checklist**：约 200 项、逐项人工核实、**刻意不自动化**（keep a human in the loop）、人审输出追问 "Is this really right?"、发现新问题即增补条目。
- 提交纪律：没测不提交；收工前自查"改了没提交"清单（test-before-commit 结构性闸门）。

## 4. 模块组织、命名与输出约定

### 4.1 模块组织
- **一个 .test 文件 = 一个模块**（TH3 惯例），可含几十到几千个独立测试。
- **模块头部声明适用条件**：描述该测试在何种情况下有效；runner 按配置自动筛选兼容模块。脚本侧对应物是能力探测：`ifcapable !crashtest { finish_test; return }`（能力来自 build 时注入的选项表）——**不满足就优雅退出，不硬跑**。
- **语言选型不求统一**：C、SQL、混写皆可；**约 2/3 的 TH3 测试模块是纯 SQL**——能写成声明式/数据驱动的用例就不写成过程代码。
- **生成器模式**：TH3 本身是测试程序生成器——`tclsh mkth3.tcl *.test *.cfg >testprog1.c` 把"模块子集 × 配置子集"物化成自包含 C 程序（含全部支撑接口与 main()，唯独不含被测库），再与被测库一起编译；无参数运行、stdout 出进度与诊断、退出码判定；嵌入式用交叉编译后传到设备。
- **无任意上限 + 可拆片**：理论上可一锅端生成单一程序（全量超 85 万行/58MB），但提供拆分能力适配资源受限目标。
- **语料按四层组织**：特性定点（evidence）/ 结构不变性（index）/ 随机覆盖（random）/ 大规模组合（select1-5）——分别覆盖"已知特性、实现策略无关性、未知组合、规模压力"（详表见第 5.5 节）。

### 4.2 命名惯例（失败定位信息编码进测试名）
- 脚本用例名编码"组.序号.循环轮次.子步骤"：`crash-1.1`、`crash-1.2.$i`、`crash-4.1.$i.1`、`malloc-1.transient.57`（组.模式.失败点 N）、`1-oom-transient-57`（自动生成 `$name-$faulttype-$iFail`）——**挂了以后从名字就能人工复现**。
- TH3 输出按 `配置.模块`（`c1.pager08`、`64k.auth01`）。
- 每个 do_test 子步骤拆 .1/.2/.3（prep / 注入 / 断言），失败输出精确定位到步。
- 错误文本自带实测值（`nfail=3 nbenign=1 rc=1 result=...`），失败即自带现场。
- label 是"语义等价群组"命名（label-xyzzy、label-plover）。

### 4.3 输出约定（让结果机器可消费）
- 错误行**永远以单个空格字符开头** → 大输出文件 `grep "^ "` 一键抽取。
- verbosity 四档可调：每用例 → 每模块起止 → 每配置起止 → 全静默。
- 头尾版本自校验：输出开头打印版本指纹（与运行期接口交叉核对）+ 编译期选项，结尾重复版本 ID——防"测错版本/测错配置"。
- 退出码协议：无错误返回 0，检出问题非 0。
- 关键行样例：`Config-begin c1.` / `Begin c1.pager08` / `End c1.pager08` / `Config-end 64k. TH3 memory used: 6373738` / `All 226 VDBE coverage points reached` / `th3: 0 errors out of 1442264 tests in 213.741 seconds. 64-bit little-endian`——**harness 顺带报告自身资源占用与覆盖点到达数**。
- multitest 缩写：`~` = `-DSQLITE_`，`++` = `-DSQLITE_ENABLE`（每行压进 80 列）。

### 4.4 adapt：复用现有用例
- **驱动 proc 复用是主形态**：51+ 个 `*fault*.test` 文件全部构建在 do_faultsim_test 之上；新故障测试=在统一骨架上填 `-prep/-body/-test` 三段（最小范本见 fault-injection-mechanisms.md 第 5.5 节）。
- **故障类型注册表 + glob 选择**：`do_faultsim_test 1 -faults oom*` 一行选出全部 OOM 变体；新故障类型=注册一个新条目。
- **参数 preset 复用**：40+ 个 *.rc 文件把常用参数组合命名，`./th3make quick.rc` 即复现一整套测试策略。
- **fuzz 产物回灌**：外部 fuzzer 产物统一装载进用例库，CI 全量重放——fuzzer 找到的每个 crash 沉淀为永久回归资产。
- **回归用例的固定去向**：每个修复的 bug 必须有暴露它的新用例进入套件。
- **怪癖沉淀为断言**：踩到引擎怪癖→固化为断言用例并记录"为什么不改"的权衡（写法见 invariants-catalog.md 第 3.7 节）；发现新问题→checklist 增补条目防复发。
- 注：SQLite 官方没有"如何 adapt 既有测试文件"的专门文档页；以上是源内可证的 adapt 机制。

## 5. golden-file 对拍（sqllogictest 全格式）

> 官方术语是 prototype script / full script / validation；"golden-file 对拍"是社区通用说法。断言侧（哈希指纹、渲染规范作为断言前提）的判定视角见 invariants-catalog.md 第 3.3 节。

### 5.1 动机与两模式
- 差分测试：不手写期望值，让"独立开发的另一个引擎"自动生成参考答案；人只写查询不写答案——"generating test vectors is tedious... designed to sidestep this tedium by using independently developed database engines to generate the reference test results automatically"。
- **两种运行模式**：**prototype script**（不含结果）→ **completion 模式**（参考引擎跑出结果回填成 **full script**）→ **validation 模式**（被测引擎跑 full script 对拍验证）。官方命令样例：

```
sqllogictest -odbc DSN=mysqlslt MySQL prototype.test >full.test
sqllogictest -verify full.test
```

- 等价替代：两边各自 completion 后 diff：

```
sqllogictest full-1.test >full-2.test
diff full-1.test full-2.test
```

- completion 幂等：喂 full 脚本进去也行，输入里的旧结果被真实结果覆盖。
- 定位声明：只管结果正确性，不管性能/索引/磁盘内存/事务并发（"concerned only with correct results"）。

### 5.2 记录格式逐字段
- 文件是行式 ASCII 文本（不做 Unicode——目的在测查询与 join 逻辑）；`#` 开头行为注释；记录之间用空行分隔，按顺序求值。
- **statement 记录**：首行 `statement ok`（预期成功）或 `statement error`（预期失败）；SQL 在后续行；**一条 statement 只允许一条 SQL；末尾不写分号**（终止符由各引擎接口层添加）。
- **query 记录**：`query <type-string> <sort-mode> <label>`（后两者可选）。
  - `<type-string>`：每列一个字符，`T`=text、`I`=integer、`R`=float；同时声明列数（如 `III` 三列整数）。
  - SQL 在第 2 行到 `----` 行之前；`----` 之后是期望结果，每值一行；省略 = 期望空集。
  - `<sort-mode>`：`nosort`（默认；只该用于带 ORDER BY 或单行结果的查询，否则顺序未定义跨引擎不可比）；`rowsort`（客户端收集全部输出后**按行**排序，比较用渲染后 ASCII 文本的 strcmp——所以 '9' 排在 '10' 后面）；`valuesort`（同 rowsort 但**打散行结构逐值排序**）。
  - `<label>`：脚本内等价群组——同 label 的查询结果哈希必须一致，用于验证"两条逻辑等价的查询产生相同输出"。
- **渲染规范**（跨引擎可比的前提）：整数 `printf('%d')`；浮点 `printf('%.3f')`；NULL 渲染 `NULL`；空字符串 `(empty)`；非空字符串内控制字符/不可打印字符渲染 `@`。
- **控制记录**：`halt`（调试用，忽略脚本其余部分——插在异常查询后保留现场）；`hash-threshold <N>`（结果值数超过阈值就不逐值落盘，改存 MD5）。
- **条件记录**：`skipif <engine>` / `onlyif <engine>` 写在 statement/query 前缀；被 skip 的记录在 completion 模式仍原样回显；validation 模式下带 label 时跳过执行但**仍参与同 label 的等价校验**。
  - 官方两范例：PostgreSQL 要求列别名必须带 AS（`skipif postgresql` + 两种写法共用 label-xyzzy）；MySQL `/` 永远浮点除、整数除要用 DIV（skipif mysql / onlyif mysql 共用 label-plover）——**引擎差异显式写进语料，不藏进代码**。

### 5.3 MD5 哈希对拍机制
- `hash-threshold N`：结果值超过 N 个就不逐值记录，改存一行 `<N> values hashing to <md5>`（实录样本：`query I nosort` + 30 行结果 → `30 values hashing to 3c13dee48d9356ae19af2515e05e6b54`）。
- 计数单位是**值不是行**（一行三列算 3 个值）；验证时被测引擎输出做同样的规范化渲染 + 同样排序（排序发生在哈希之前）+ MD5，比 32 字节摘要。
- 为什么用哈希：体积（"makes the full test scripts much shorter"，百万级值可无限扩语料）+ 对拍效率 + 代价（"at the cost of obscuring the results"——失败时看不出哪个值错）的对策（调试时 threshold 设 0 看明文，或 halt 截断保留现场）。
- **默认建议 10~20**：小结果集保留明文（可读可 diff），大结果集才哈希——阈值是"可读性 vs 体积"的调节旋钮。

### 5.4 NULL 的两个坑
- UNIQUE 列里的 NULL 语义跨引擎分裂（一批引擎一派、另一批相反——**避免在 UNIQUE 列用 NULL**）。
- NULL 排序位置不一致（有的排最前、有的排最后——可能返回 NULL 的查询禁用 nosort，改用 rowsort/valuesort）。

### 5.5 语料四层组织

| 组 | 内容 | 用途 |
|---|---|---|
| test/evidence/ | 每个语言特性一个文件（聚合函数、触发器、视图、DROP 系列、REINDEX、REPLACE、UPDATE 等） | 定点测试 |
| test/index/ | between、commute、delete、in、orderby、orderby_nosort、random、view（8 子组） | 结构不变性：同一查询集 × CREATE/DROP INDEX 循环 |
| test/random/ | aggregates、expr、groupby、select（4 子组） | 随机生成查询海（模板+PRNG） |
| test/ 根 | select1.test ~ select5.test | 经典大规模随机 SELECT 群（select1.test 258KB） |

引擎无关性三支柱：格式只依赖 ASCII + 渲染规范；条件记录显式隔离引擎差异；label 绑定"不同写法同一语义"。

## 6. 生成式用例（sqllogictest 官方建议）

1. 每个测试脚本从**完全空库**开始，前几条记录是 CREATE TABLE（用基础语法、常见类型 INTEGER / VARCHAR(30) / REAL 以最大化跨引擎可移植性）。
2. 数据取值保持在合理范围（小整数、短字符串、只用 32 位 IEEE float 高位）——"测的是语句求值逻辑，不是极值处理"。
3. 用动态语言实现模板方案，生成成千上万条查询；用 **PRNG 随机填模板**；**在程序开头用常量播种 PRNG**，保证重跑生成完全相同的脚本。
4. 生成器应实现的 **5 个子程序**：随机重排结果集元素 / 随机选表中列子集做 UPDATE / 生成随机 WHERE 子句 / 生成定长内随机字符串字面量 / 生成非关键字随机标识符。
5. 典型脚本形态：CREATE → INSERT 初始数据 → 数千条随机 UPDATE/DELETE/INSERT，**每条写语句后跟若干 SELECT 验证内容符合预期**。
6. 结构建议：LIMIT/OFFSET 查询 segregated 到单独脚本（只在不支持引擎上跳过）；所有查询要么带 ORDER BY 要么用排序修饰符保证输出顺序确定。
7. **索引不变性循环**：同一大组 DELETE/INSERT/SELECT/UPDATE 反复跑多遍，每遍之间插入不同 CREATE INDEX / DROP INDEX——证明"有无索引结果相同"（只验证结果正确，不验证索引使用效率）。
8. 实证细节：select1.test 里 INSERT 故意随机打乱列书写顺序（`INSERT INTO t1(e,c,b,d,a) VALUES(...)`），扩大列绑定路径覆盖。

**故障点循环枚举**（异常注入的生成范式）：见 `fault-injection-mechanisms.md` 第 3.3/4.2 节（"第 N 次失败"遍历 + 瞬态/持续双模式 + 崩溃点三维循环）。

## 7. 参数化放大

- 51445 个 TCL 独立用例参数化跑出数百万次；50362 个 TH3 用例参数化跑出 240 万实例——**用例数 ≠ 执行数，用"用例 × 参数矩阵"以小博大**。
- TH3 的参数维度是运行时配置：UTF8 vs UTF16、不同页面大小、不同 journal 模式等；模块 × 配置正交（1444 个测试模块 × 47+ 种配置），每个模块头部声明适用条件，runner 自动筛选，**不为每种环境复制用例**。
- 编译开关维度实例化：~STAT4/~DESERIALIZE/~BYTEORDER/~MAX_ATTACHED=125/-funsigned-char/-fsigned-char/-m32/CC=clang/-fsanitize=undefined 等。
- 故障维度：transient/persistent × 9 类故障 × 第 N 次失败点。
- 生成式放大：模板 + 恒定种子 PRNG 批量生成数千~数百万条；种子固定则语料可重新生成、可 diff。

## 8. 覆盖口径与投入配比

- **覆盖强度阶梯**：statement coverage（行执行过即算）⊂ branch coverage（每条分支**两个方向**都求值过）⊂ MC/DC（判定取遍结果 + 每条件取遍结果 + 入口出口被调 + **每条件被证明独立影响判定结果**）。
- 典型例子：`if( a>b && c!=25 ){ d++; }` 100% 分支覆盖至少要 3 个用例：`a<=b`；`a>b && c==25`；`a>b && c!=25`。任一用例都能给 100% 语句覆盖，三者齐备才是 100% 分支覆盖。
- C 短路求值下 branch ≈ MC/DC，主要差距在**布尔向量**：掩码"任一位置位"即过分支覆盖，但 MC/DC 第 2 条可能不满足 → 用 testcase() 逐位补齐（宏机制见 invariants-catalog.md 第 3.1 节）。
- 覆盖口径选"机器码分支"而非源码语句/行；扩展模块明确允许 < 100%——核心与扩展**分级设标**。
- **fuzz 与 MC/DC 的张力**：达 100% MC/DC 的代码更易被 fuzz 找出问题（MC/DC 不鼓励防御代码，无防御代码 fuzzer 更易找到出错路径）；分工=MC/DC 保"正常使用鲁棒"，fuzz 保"恶意输入鲁棒"；策略=两者都做；正向协同=100% MC/DC 让 fuzzer 发现的 bug 能低风险快速修复。**风险清单必须同时含"意外失效"与"恶意输入失效"两类。**
- 变异测试、gcov 两轮、优化对拍等"证明测试有效"的机制：见 `invariants-catalog.md` 第 4 节。

## 9. 可复现与状态管理惯例

- **PRNG 纪律**：每轮 trial 前 save/restore；随机性只扩覆盖面（不同 seed=不同崩溃形态），不用来决定测试结果——完整机制见 `fault-injection-mechanisms.md` 第 8 节。
- **文件系统快照原语**：拷 `test.db*` 全家（**通配必须含 -journal/-wal**）→ 每个故障点从同一磁盘状态出发只需一行恢复调用（重开 + 扩展错误码开 + lookaside 关的固定加固）——见 `fault-injection-mechanisms.md` 第 5.3 节。
- **造状态的两个固定习惯**：先 `do_execsql_test X.0` 造状态 + 存快照；或直接在 prep 里恢复快照。
- **主动制造危险状态**：硬编码 cache_size=10 强制 spill——不等脏页状态偶尔发生。
- **规模旋钮留注释**：`set repeats 100` 旁边留 `#set repeats 10`（日常开发调小）。

## 10. 基准与性能用例纪律

- 预热 10s + 测量 60s、3 次取均值、方差可忽略才报、一位有效数字、差距过大用对数坐标、单因素改动显式声明（如只允许对照组单线程）、**不偷偷降 durability**（构建基准时刻意不设 `SQLITE_DEFAULT_WAL_SYNCHRONOUS`——跑测试/基准不许偷偷降低被测系统的保证）、失败与缺席如实写出。
- 性能改动合入声明 "no appreciable performance degradation" + 剖析图对照；先剖析后优化，拒绝直觉驱动（向量化直觉被 VDBE_PROFILE 数据推翻）。
- 观念旁注：对比测试用自己的真实场景/数据，比任何厂商 benchmark 可信（客户自建场景 bake-off，对手有原厂调优支持仍输）。

## 11. fuzz 用例的组织与沉淀

### 11.1 fuzzcheck 定位与容器
- 定位：外部 fuzzer 产物的"回归重放器 + 安全检查器"——找 crash、assertion fault、内存泄漏；**"No attempt is made to verify the output"**（不验证输出正确性——正确性归 sqllogictest 链条）。fuzzer 侧负责变异与覆盖引导，fuzzcheck 负责重放 + 深度检查。
- **用例容器即数据库**：

```sql
CREATE TABLE db(    dbid INTEGER PRIMARY KEY,  -- database id
                    dbcontent BLOB             -- database disk file image );
CREATE TABLE xsql(  sqlid INTEGER PRIMARY KEY, -- SQL script id
                    sqltext TEXT               -- Text of SQL statements to run  );
CREATE TABLE IF NOT EXISTS readme( msg TEXT -- Human-readable description of this test collection );
```

- 执行语义：**db 表每个库 × xsql 表每个脚本 = 笛卡尔积**（SQL 池与数据库池独立）；db 表为空时全部脚本对空内存库跑；readme 在测试开始前打印。
- 语料构建与管理：`--load-sql`/`--load-db`/`-m '描述'` 装载；`--info`（只看不跑）、`--rebuild`、`--export-db`/`--export-sql`、`--sqlid M..N`/`--dbid M..N`/`--slice M N`/`--skip N`（子集与分片，便于并行和二分）、`--prng-seed N`。

### 11.2 dbsqlfuzz 复合输入
- 单个原子输入 = 数据库镜像（hex 文本）+ 分隔行 `\n--\n` + SQL 脚本；普通文本可 diff/可入库/可被文本型 fuzzer 变异。
- 稀疏记号 `[NNNN]`（及 `[+NNNN]`）把输出游标直接跳到第 NNNN 字节——大稀疏库不必写 0 填充。
- 识别：开头是 `\n--\n`，或前 8 个 hex 字符是 `53514c69`（文件头魔法串 "SQLi"）；配套 SQL 函数 `isdbsql(TEXT)` 方便在用例库内筛查。
- **配置位图编码进输入固定偏移**：字节 72-75 每位翻转一个 SQLITE_DBCONFIG_*（enable_fkey 0x0001、enable_trigger 0x0002、enable_view 0x0004、enable_qpsg 0x0008、trigger_eqp 0x0010、defensive 0x0020、writable_schema 0x0040、legacy_alter_table 0x0080、stmt_scanstatus 0x0100、reverse_scanorder 0x0200、strict_aggregate 0x0400、dqs_dml 0x0800、dqs_ddl 0x1000、trusted_schema 0x2000）；字节 76-83 送优化器开关——fuzzer 变异到这几个字节等于随机组合引擎配置。
- 与经典模式的本质区别：语句与数据**协同演化**（语句可引用恰好被变异出来的 schema/内容），专打"状态×语句×配置"交集的深层缺陷；每个库测试前先跑一遍 recovery（恢复过程本身也是 fuzz 目标，可关）。
- **输入模型三代演进**：纯 SQL 文本（fuzzershell 2015，AFL；去 dot-command 防 `.shell rm -rf ~` 类逃逸；`|****<...>****|` 分隔多用例可合并 AFL queue）→ 独立数据库文件（dbfuzz 2016 命令行给磁盘 fuzzed 库；dbfuzz2 2018 libFuzzer 变异库文件 + **固定 SQL 全家桶**：integrity_check、dbstat、UPDATE 交换两列、ALTER TABLE RENAME、INSERT...SELECT、DELETE...IN、REINDEX、DROP TABLE、VACUUM）→ DB+SQL 原子复合输入（dbsqlfuzz 2020）。AFL 路线自身的服务窗口：3.8.10（2015-05-07）起成为标准测试策略的一部分，3.29.0（2019-07-10）起被更好的 fuzzer 取代。
- TCL 层 fuzz 模板：fuzz.test/fuzz2-4.test + fuzz_common.tcl 用 TCL 模板生成 SQL（模板数据在 fuzzdata1-8.db），**用模板同步生成期望结果**——检查"结果算错"类缺陷；fuzz_malloc.test/fuzzerfault.test 把故障注入框架与 fuzz 语料组合（注入 IO 错误/OOM 后跑 fuzz 语料，测错误处理路径）。

### 11.3 沉淀闭环
- 历史 test case（AFL/OSS-Fuzz/dbsqlfuzz）收成数据库文件放主源码树，"make test" 时重放。
- 从数十亿 fuzz 用例中只挑**几千个 interesting**（展现前所未见行为的）——"fuzzer 实际发现的 bug 一定在 interesting 集合里，但 fuzzcheck 跑的大多数用例从来不是真 bug"。
- **fuzzer 家族 → 缺陷类别映射**（哪个工具打哪类失效）：sqllogictest=查询/连接逻辑算错；fuzzcheck=外部 fuzz 产物的安全回归+结果自洽+损坏库恢复；dbsqlfuzz=语句×数据×配置组合的深层缺陷；dbfuzz=损坏/恶意数据库文件的打开与查询；dbfuzz2=btree/页面级损坏路径+固定 SQL 全家桶；ossfuzz=常规 SQL 解析执行；fuzzershell=CLI shell 路径（且封死 `.shell rm -rf ~` 类逃逸）；sessionfuzz/changesetfuzz=changeset apply 路径；fuzz*.test=SQL 语义正确性（模板同步生成期望值）；fuzz_malloc/fuzzerfault=注入 IO/OOM 后的错误处理路径。
- **替代效应实证**：dbsqlfuzz 加入内部测试套件后，OSS-Fuzz 等外部 fuzzer 的 bug 报告**几乎归零**（"all but stopped"）——复合输入 fuzzer 覆盖了外部 fuzzer 此前打得到的缺陷面。
- fuzz harness 环境加固清单：见 `fault-injection-mechanisms.md` 第 7 节。

## 12. 测试设计分步可执行清单（6 阶段 34 步）

**阶段 0：定位与配比**
1. [ ] 写出被测对象的"部署形态"清单（编译产物、配置开关、目标平台）——至少一层测试要打在最终交付物上（Test what you fly）。
2. [ ] 估算测试投入配比并与 600:1 基准对照；低于一个数量级要写明理由。
3. [ ] 列出测试入口约束：被测面只暴露哪些公开接口/导出符号（决定用例走 API、SQL 还是组件）。

**阶段 1：需求清单化（从失效推用例）**
4. [ ] 把失效模式清单逐条转为测试需求：每条至少一个用例或一个"明确不测"决策。
5. [ ] 按决策表（第 2 节）给每条需求选定测试类别。
6. [ ] 检查故障注入三件套（OOM / I/O 错误 / 断电-崩溃）是否齐备，缺哪个补哪个。
7. [ ] 标注每条需求的验收不变量集合（合法结局列表；首项=无故障正确结果）而非单一期望值。

**阶段 2：组织结构设计**
8. [ ] 决定模块划分：一个测试文件 = 一个模块；每个模块头部写清适用条件；能力探测用开关，不满足则优雅退出。
9. [ ] 把"测试内容"与"运行配置"拆成正交两维：枚举配置维度（字符编码、页面大小、日志模式、线程模式、编译开关……），同一用例集跑矩阵，不为每种环境复制用例。
10. [ ] 语料分层：特性定点层 / 结构不变性层 / 随机覆盖层 / 大规模组合层，四层各归位。
11. [ ] 设计命名规范：测试名编码"组.序号.循环轮次.子步骤"（+ 失败模式 + 失败点 N），挂了从名字即可复现。
12. [ ] 设计输出约定：错误行加固定可 grep 前缀；verbosity 分档；退出码 0/非 0；日志头尾打印被测版本指纹 + 编译选项并交叉核对。

**阶段 3：用例生成**
13. [ ] 正确性用例：只写 prototype（查询不写答案）→ 参考实现 completion 回填 → 被测实现 validation 对拍；golden 生成与消费必须同源。
14. [ ] 大结果集用 hash-threshold（建议 10~20）压体积；调试模式归零看明文或 halt 截断；值渲染规范化 + 排序归一。
15. [ ] 生成式用例：恒定种子 PRNG + 模板 + 5 个子程序；小值域；每条写语句后跟验证 SELECT；INSERT 故意打乱列序。
16. [ ] 已知差异显式化：引擎/版本差异用条件记录 + 同 label 等价群组写进语料，不散落在代码里；UNIQUE 列避 NULL；可能出 NULL 的查询禁 nosort。
17. [ ] 异常注入用例：复用统一驱动骨架（注册表 + glob 选择 + prep/body/test 三段）；故障点 N 递增循环至自然收敛；瞬态+持续双模式各一遍。
18. [ ] 随机性设计：每轮 save/restore PRNG；seed 进测试名或显式传参；(SQL, delay, seed) 三元组固定 ⇒ 结果可复现。
19. [ ] 边界值成对设计：恰好在边界 + 越过边界各一个。
20. [ ] fuzz 用例设计：输入保持普通文本（可 diff 可入库）；考虑"状态+操作+配置位图"复合输入；环境加固清单逐项核对。
21. [ ] 崩溃类用例：子进程承载崩溃；文件系统快照/恢复原语先行（快照通配含日志）；每个快照点换随机损坏重复多次。

**阶段 4：有效性自证**
22. [ ] red-green 对拍：先在"确定失败注入点"上验证（注入关→过，注入开→红）。
23. [ ] 覆盖度量：先插桩轮验证套件覆盖到位（meta-test），再按交付配置真跑，两轮输出比对必须一致。
24. [ ] 变异测试（关键代码）：分支翻转找 survivor；幸存者逐个处理（补测试或删代码）；只加速不改输出的分支加豁免注释；成本控制=fail-fast + 只变异最近改动块。
25. [ ] 优化对拍：全套开关优化各一遍，输出必须一致；计数类用例豁免。

**阶段 5：节奏与档位**
26. [ ] 建立 preset 档位：quick（分钟级全覆盖，日常）/ fast（+交付优化）/ test（+DEBUG+昂贵断言）/ test-ex（soak）/ cov/min（覆盖专用）/ memdebug / extensions。
27. [ ] 两级节奏落地：提交前跑 veryquick 级子集（抓大多数错误、几分钟）；发布前全集 × 多平台 × 多编译配置。
28. [ ] 发布矩阵：并行数十组合，产物按子目录留档，两行总汇（失败数/测试总数/时长/版本 ID）记入发布 checklist。
29. [ ] checklist 人工在环：发布清单逐项核实、刻意不自动化、人审输出追问 "Is this really right?"、新问题即增补条目。
30. [ ] 提交纪律：没测不提交；收工前自查"改了没提交"清单。

**阶段 6：沉淀闭环**
31. [ ] 回归纪律：bug 不算修好直到暴露它的用例进套件。
32. [ ] fuzz 产物回灌：interesting 用例（展现前所未见行为）收进用例库随常规测试重跑；用例库带 id/描述/可检索/可分片。
33. [ ] 环境性失败与代码失败分开统计（验证矩阵里注明如"9 个失败=环境缺数据"）。
34. [ ] 上层吞错点知识固化进 exclude 表 + 注释。

## 13. 边界与未决（保留自步骤源）

1. **"adapt existing test"的行文传统没有直接官方文档**：源01 元信息明确声明 testing.html 没讲 TCL 测试文件的具体写法惯例；本文档收进的 adapt 证据是间接的（驱动 proc 复用、51+ fault 文件同构、rc preset、模块同构注释）。
2. **dbsqlfuzz 日均量原文两处不一致**：一处写每天约 10 亿次变异，另一处写每实例每秒约 400 用例 × 16 核 ≈ 每天 5 亿。原文如此，两说并存未强行调和。
3. **dbsqlfuzz 的变异策略与覆盖率引导细节不可验证**：源码私有（不在公共树），能确证的只有 fuzzcheck 头注释与输入格式解码逻辑。
4. **TH3 闭源**：设计方法论公开，但 50362 个用例本身、1444 个模块的实际内容拿不到；可迁移的是模式不是素材。
5. **fuzzcheck 的"变异策略/覆盖率反馈"不在 fuzzcheck.c**：它只是重放器 + 深度检查器；变异与引导在外部（dbsqlfuzz/OSS-Fuzz libFuzzer/AFL）。
6. **sqllogictest 域名与仓库可达性**：sqllogictest.org DNS 已不解析，只能走 www.sqlite.org/sqllogictest/；对拍对象清单（PostgreSQL/MySQL/MSSQL/Oracle 10g）是页面写作时点的现状，当前是否仍在逐版本对拍无后续数据。
7. **permutations.tcl 在 master 已移除**："按配置族批量重跑"在最新树上由何种机制承载未确证。
8. **单元测试 vs 集成测试的词汇在源中几乎不出现**：SQLite 文档不用 unit/integration 二分法，而用 harness 类型 + 检查目标（结果正确性 vs 健壮性）+ 节奏档位来分层。决策表里的映射措辞已尽量贴源。
9. **golden 一词在 SQLite 官方文档中不用**：官方用 prototype/full/validation；本文档沿用社区说法但标注官方术语。
10. **源07 访谈（2016 年）明确不含测试体系细节**：其贡献只有动机史与"客户场景 bake-off"观念，机制细节以其他源为准。
