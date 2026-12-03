# debug-failures.md — 失败调试设施、分诊与复现技巧

> SKILL.md 阶段④的展开。边界：完整根因调查由 `systematic-debugging` skill 承担；本文件交付到"已得到一个可稳定复现的最小失败 + 观测手段已就位"为止。
> 来源：提取自 `test-skills/sources/` 10 源（主力：04-sqlite-debugging、08-fault-injection-source、10-sqllogictest-fuzzers，辅以 01/02/03/05/06/09、notes/00）；合并底稿见 `test-skills/steps/r3-debugging.md`。

## 一、失败输出的可解析性——"挂了之后能不能快速捞信息"取决于跑之前的设计

- 错误行固定前缀：TH3 错误报告行永远以单个空格字符开头，可从上万行输出里 `grep "^ "` 一键抽取全部失败。
- verbosity 四档可调：每用例 → 每模块起止 → 每配置起止 → 完全静默；默认只打模块起止。
- 退出码协议：无错误返回 0，检出任何问题返回非 0。
- 输出首尾版本指纹：开头打印 SQLITE_SOURCE_ID（与运行期 sqlite3_sourceid() 交叉核对）+ 编译期选项清单，结尾重复一遍——防止"测错了版本/测错了配置"的低级事故。
- harness 自报资源占用（"TH3 memory used: 6373738"），用于判别目标环境资源边界问题。
- 失败自带实测值：integrity_check / signature / cksum / faultsim_test_result 的报错文本里都带实测值（如 `nfail=3 nbenign=1 rc=1 result=... list=...`）——失败即自带现场，不用复跑第一遍。
- 矩阵跑法留档：multitest 每个配置的完整产物按子目录留档，底部两行总汇（失败数/测试总数/时长/版本 ID）——失败后翻的是留档不是重跑。
- 首错即退：TH3 编译成"发现第一个错误就退出"，既是变异测试的加速手段，也让失败点与输出末尾对齐。

## 二、复现——先让失败"稳定发生"，再谈别的

- **测试名即复现参数**：`malloc-1.transient.57` = 第 57 次分配失败、瞬态；`crash-4.2.$i.1` = attach 库 journal、delay=$i、seed 是上一行生成的 $::seed。挂了以后从名字就能人工复现。
- **复现 = 固定三元组 (SQL, delay, seed) 重跑 crashsql**。
- **PRNG 确定性三件套**：
  1. 显式 seed 参数（没有 set-seed API 时，用"消耗固定数量的随机数"当种子：`SELECT randomblob($N%10007+1)`）；
  2. 每轮 trial 前 PRNG 存档/恢复（save_prng_state/restore_prng_state，实现是 `sqlite3_test_control(SQLITE_TESTCTRL_PRNG_SAVE/RESTORE)`）→ do_ioerr_test/do_malloc_test 天然可复现；
  3. 测试名里保留 seed。
  - 原则：随机性只用来扩覆盖面（不同 seed = 不同崩溃形态），不用来决定测试结果。
- **生成器侧对应物**：恒定种子 PRNG 批量生成用例，种子固定则语料可重新生成、可 diff。
- **前置状态恢复原语**：db_save/db_restore 拷贝 `test.db*` 全家（通配必须包含 journal/wal），faultsim_restore_and_reopen 每轮恢复同一磁盘状态——任何"第 N 个故障点上重放同一前置状态"都靠它。
- **每轮重置环境**（-prep 块），不依赖上一轮残留。
- **常用参数组合封装成命名 preset**（TH3 的 40+ 个 \*.rc：quick/test/memdebug/alignmentN...），`./th3make test.rc` 一条命令复现一整套测试策略，避免"口头约定或超长命令行"。
- **复现优先打窄竞态窗口**：官方经验表明损坏 bug 多为 "very tight race"（需两核同刻启动恢复）或单字符边界值（`<` vs `<=`）——复现竞态失败时主动构造这些窄窗口。

## 三、最小化与缩范围

- **用例库分片即二分**：fuzzcheck 的 `--sqlid M..N` / `--dbid M..N` / `--slice M N` / `--skip N`——用例带 id，天然支持二分定位到具体用例。
- **`--script` 导出单用例**为可直接重放的 CLI 脚本（renderDbSqlForCLI，输出 `dbsql%06d.db`）——把"库里的一个用例"物化成独立复现文件。
- **`halt` 控制记录**：在给出异常结果的 query 后面插一条 halt，截断脚本，数据库留在出错现场，供手工调试。
- **`hash-threshold` 调试归零**：golden 文件里大结果集只存 MD5 摘要（体积代价是"失败时看不出哪个值错了"）；调试时把 hash-threshold 设 0，全部结果明文可见。通用三件套：threshold + MD5 + 调试归零。
- **首错即退 + 增量范围**：变异测试只对"最近改动的代码块"执行——缩小怀疑范围的通用思路。
- **失败定位信息直接编码进测试名与测试步骤**：do_test 子步骤拆成 .1/.2/.3（prep / 注入 / 断言），失败输出能精确定位到步。

## 四、定性分诊（triage）——先分类，再动手

失败后第一问不是"哪里错了"而是"这是哪类失败"。六分类：

1. **环境性失败**：缺数据/缺配置/平台差异。判别：换环境或补环境后是否消失。实战：MSVC 147/138，9 个 Opencc 失败全是环境缺数据，与代码失败分开统计，不计入回归。
2. **使用方式错误**（数据库场景特有，通用化为"调用约定误用"）：官方四年只出 9 个损坏 bug 且全部极 obscure——如果测试轻易"发现损坏 bug"，大概率踩中使用错误，先对照失效模式清单排查用法。
3. **文档化怪癖**：先查 gotchas 清单——是 bug 还是"feature, not a bug"？分类决定动作（改代码 / 加防御配置 / 记录为已知差异）。
4. **测试自身假阳性**：
   - benign 故障未扣除：库内"允许失败的探测性调用"要单独归类计数，否则误报或漏测；
   - 无影响分支：变异测试中"只为加速、不改变输出"的分支是 false-positive，用 `/*OPTIMIZATION-IF-TRUE*/`/`/*OPTIMIZATION-IF-FALSE*/` 注释豁免；
   - harness 层假阳性：fuzz 输入不可信，逃逸面（文件系统、调试 PRAGMA、无限循环、OOM）没封死时收获的全是 harness 假阳性；
   - 计数类用例：依赖"优化确实减少计算量"的断言在关优化时必然失败——属预期内，需豁免；
   - 假性损坏报告：版本混用时损坏检测可能过于激进（3.7.0 案例，文件其实没坏）；跨版本/跨平台后"号称确定性"的函数输出微变，索引看起来像坏了（stale expression index）。
5. **底层不可靠**：两轮覆盖比对（插桩轮 vs 交付轮）输出必须完全一致；任何差异说明代码有未定义/不确定行为或编译器有 bug——SQLite 十年内在 GCC、Clang、MSVC 三家都遇到过编译器 bug。
6. **真产品 bug**：以上都排除后才进入根因流程（→ systematic-debugging）。

**损坏类失败的专有四分类**：真损坏 vs 假性损坏报告（"过度激进的损坏检测"，3.7.0 型）vs 丢持久性（sync 失败只丢 durability 不损坏，官方允许）vs 资源泄漏无数据丢失（空页泄漏，integrity_check 报告但无数据损失）。

## 五、观测手段分级（从便宜到昂贵，逐级升级）

| 级别 | 手段 | 工具/命令（SQLite 例） | 适用 |
|---|---|---|---|
| L0 运行输出 | 日志/verbosity/退出码/版本指纹 | 错误行前缀 `grep "^ "`、multitest 总汇、signature/cksum 报错文本 | 一切失败的第一手材料 |
| L1 状态自检 | 结构自检、执行计划 | `PRAGMA integrity_check`、`.eqp full` + `.echo on`（每条语句执行前打印 EXPLAIN + EXPLAIN QUERY PLAN）、signature（count+每列 md5sum）、cksum | 结果不符、疑似损坏 |
| L2 跟踪 | trace 家族 | `.eqp trace`（= `.eqp full` + VDBE tracing/`PRAGMA vdbe_trace`）；`PRAGMA vdbe_addoptrace=ON`；`.treetrace 0xfff`（SELECT/DML 代码生成逻辑）；`.wheretrace 0xff`（WHERE 子句逻辑）；fuzzcheck `--result-trace/-v`；VDBE_PROFILE 剖析 | 查询规划器/字节码生成/性能回归 |
| L3 调试器 | 断点+结构可视化 | gdb 断点 `test_breakpoint()`、`test_addoptrace` 断点、13 个 `sqlite3Show*()` 例程、回溯调用栈 | 需要看内部状态/定位生成点/崩溃 |
| L4 动态分析 | 内存与 UB 工具 | 禁 lookaside（`sqlite3 --lookaside 0 0` 或 SQLITE_CONFIG_LOOKASIDE）+ valgrind/MSAN；memsys2（-DSQLITE_MEMDEBUG）；UB 矩阵：-ftrapv / -fsanitize=undefined / MSVC /RTC1 / -funsigned-char 与 -fsigned-char 各跑 / 32 与 64 位 / 大小端 / 多架构；资源泄漏自动检测（每次运行内建） | 内存类失败、移植性疑点 |

升级原则：
- 逐级升级，先便宜后昂贵；valgrind 是模拟器（≈智能手机原生速度），只对子集跑（发布前 veryquick + TH3 覆盖测试过 Valgrind）。
- trace 类按位掩码只开所需子集，避免输出淹没；`0` 全关。
- memsys2 与 valgrind 检查项相同但快得多 → 可以更频繁、跑更长测试——快工具高频跑、慢工具发布前跑。
- VDBE_PROFILE 类剖析严格说是性能回归调试，不属于"测试红了"流程主干；放在 L2 作为性能类失败的专用出口，勿混用于正确性失败。

## 六、内存类失败的专项动作

- 症状：泄漏、use-after-free、缓冲区溢出在 valgrind/MSAN 下观测不到。
- 先怀疑 lookaside 池"遮蔽"：lookaside 是小对象内存池，池内分配绕过通用堆分配器，堆调试工具看不到池内发生的事。
- 动作：`SQLITE_CONFIG_LOOKASIDE` 接口禁用（CLI 即 `sqlite3 --lookaside 0 0` 启动，两个 0 分别是每槽字节数与槽数）→ 再上 valgrind/MSAN 复跑。
- 注意：faultsim 层的 faultsim_restore_and_reopen 本来就固定关 lookaside——故障注入测试默认就处于"工具可见"状态。
- 通用化：任何"内部内存池/缓存/arena"都会遮蔽堆工具；调试内存类失败前先关掉内部池，让分配全部走可观测的主分配器。

## 七、不确定性封死（flaky 对拍的前提）

- **排序归一**：引擎返回顺序不定是天然不确定性——nosort 仅限 ORDER BY/单行结果；其余用 rowsort/valuesort（客户端渲染后文本 strcmp），排序发生在哈希之前。
- **非确定性函数黑名单**：34 个函数（avg/count/max/min/sum/random/randomblob/日期时间族/group_concat/窗口函数等）一旦被用例引用，不变量对拍检查自动关闭——非确定性输出没有对拍意义。
- **粘性 PRAGMA**：hard_heap_limit / reverse_unordered_selects 一旦被用例打开，后续不再做不变量检查（避免假阳性）。
- **控制内部 PRNG**：fuzzcheck `--prng-seed N` 控制被测库内部 PRNG；crashsql -seed + restore_prng_state。
- **两轮输出比对**：插桩构建与交付构建的输出必须一致，不一致 = UB 或编译器 bug。
- **断言写法配合**：并列时取值不确定的情形（如聚合裸列跟随 max 所在行），断言只做存在性/集合比较，不做具体行比较。

## 八、失败调试完整流程（从"测试红了"开始）

**第 0 步：固定现场（动手前先保住证据）**
1. 保存完整测试输出与退出码；对大输出用错误行前缀（如 `grep "^ "`）抽取全部失败行。
2. 核对版本指纹与编译选项（输出首尾的版本 ID / 等价物）——确认失败发生在你以为的那个构建上。
3. 记录环境变量清单：journal 模式、synchronous 设置、文件系统类型、引擎版本、是否 mmap——它们正是失效条件的组成部分。
4. 若 harness 含随机参数，从测试名/日志抄下复现参数（seed、delay、失败序号 N）。

**第 1 步：定性分诊（这是哪类失败？）**
按第四节六分类过一遍：环境性 → 使用方式错误 → 文档化怪癖（查 gotchas）→ 测试假阳性（benign 故障/无影响分支/harness 逃逸/计数类）→ 底层不可靠（两轮比对）→ 真产品 bug。环境性失败单独统计，不混入代码失败的账。损坏类先走四分类。

**第 2 步：复现**
1. 用最小命令行重跑单个失败用例（preset rc / 命名测试名）。
2. 固定随机性：固定 seed、PRNG 存档恢复、禁用/替换非确定函数。
3. 恢复前置状态：快照原语（db_save/db_restore 或等价物）让失败从同一磁盘状态出发。
4. 故障注入类失败先对拍 red-green：注入关→过、注入开→红，确认失败真的由注入引起。
5. 竞态类失败：主动构造窄窗口（双核同刻、边界值）复现。

**第 3 步：最小化**
1. 缩范围：用例库分片二分（--slice/--sqlid/--dbid 范围逐次减半）直到单个用例。
2. 截断保现场：halt 在异常 query 后截断脚本；golden 哈希归零看明文差异。
3. 导出独立复现文件（--script / 等价导出），摆脱 harness 依赖。
4. 复现命令与参数写成一行可执行物（测试名即参数的原则反向应用）。

**第 4 步：观测升级**
按第五节 L0→L4 逐级加观测：先读失败自带实测值 → integrity_check/.eqp full → trace 家族（按位掩码只开子集）→ 调试器断点 + AST 可视化 + 回溯调用栈 → 内存/UB 工具。内存类失败记得先禁 lookaside。

**第 5 步：移交根因调查**
带着"最小复现 + 观测数据 + 已排除的定性结论"进入 systematic-debugging 的根因四阶段。

**第 6 步：收尾资产化**
复现脚本留档进测试文件；修复伴随回归用例；失败用例回灌用例库；系统性失败写 -exclude 表与注释；需要定位"哪个提交引入"时用 VCS 取证能力（bisect/blame/重建历史构建）；若根因是新的使用误区/怪癖，增补 gotchas 清单与 checklist 条目。

## 九、SQLite 特有调试设施与通用化对照表

| 设施 | 是什么 | 什么时候用 | 通用化对应物 |
|---|---|---|---|
| `SQLITE_DEBUG` 构建 | 预处理宏：开启全部 6754 条 assert（引擎慢约 3 倍），也是下面多数设施的总开关 | 调试任何 SQLite 内部问题之前；test.rc/quick.rc/memdebug.rc 预设自带 | 调试构建（NDEBUG 反向）：assert/内省代码只在 debug 配置编译 |
| 调试构建四件套 `-DSQLITE_DEBUG -DSQLITE_ENABLE_EXPLAIN_COMMENTS -DSQLITE_ENABLE_TREETRACE -DSQLITE_ENABLE_WHERETRACE` | 后两个非官方支持选项，文档未收录；库和 CLI 都要编 | 需要看字节码注释/规划器内部时 | verbose 诊断信息的编译期开关组 |
| `.eqp full` / `.eqp trace` / `.echo on` | CLI dot-command：执行前打印每条语句的 EXPLAIN + EXPLAIN QUERY PLAN；`.eqp trace` 额外开 VDBE tracing（`PRAGMA vdbe_trace`）；`.echo on` 让输出带原始 SQL | 语句行为与预期不符，先看"SQLite 打算怎么做" | EXPLAIN 类命令 + echo/verbose 回显 |
| `PRAGMA vdbe_trace` / `PRAGMA vdbe_addoptrace=ON` | 字节码执行跟踪 / 每追加一条 opcode 即显示 | 看字节码逐条执行；配合 test_addoptrace 断点定位 opcode 生成点 | 解释器/VM 指令级 trace 开关 |
| `test_addoptrace` 断点 | 每次追加 opcode 都调用的钩子例程；在其上断住 = 每次追加都停；单步到目标 opcode 后回溯调用栈找生成点。仅 SQLITE_DEBUG 构建有效 | 调试 bytecode 生成器，定位"这条 opcode 哪来的" | 高频事件钩子函数 + 断点 → 事件驱动的定位法 |
| `.treetrace 0xfff` / `.wheretrace 0xff` | 代码生成器最复杂部分的低级跟踪；数值参数（可十六进制），每个 bit 开不同调试部分；`0` 全关。需库+CLI 都以三宏编译 | 查询规划器回归、看规划器内部决策 | 分级 trace flag 位掩码（如日志分模块 bit 位） |
| `sqlite3ShowExpr()` 等 13 个 `sqlite3Show*()` | SQLITE_DEBUG 构建下调试器内可调用的例程，把 Expr/Select/SrcList/Trigger/Window 等 AST 打成 ASCII 图；不是 API、随时可能变、仅供交互调试 | 断点处看"SQLite 正在操作的变量"长什么样 | 内部结构 pretty-printer（debug-only、非 API 承诺） |
| `.breakpoint` + `test_breakpoint()` | CLI 的 no-op 命令，唯一作用是给调试器提供可断住的锚点；脚本任意位置插入，gdb 对 test_breakpoint() 设断，到达后补设其他断点/变量跟踪 | 想从脚本中途某点开始白盒调试，不想单步穿过海量初始化 | 无害断点锚点命令 / test-only trap 函数 |
| `sqlite3 --lookaside 0 0`（SQLITE_CONFIG_LOOKASIDE） | 启动时禁用 lookaside 小对象内存池 | 泄漏/UAF/越界在堆工具下看不到时，先排除分配器遮蔽 | 关闭内部内存池/缓存，让分配全部走可观测的主分配器 |
| valgrind / MSAN / memsys2（`-DSQLITE_MEMDEBUG`） | 模拟器级堆检查；编译器级堆检查；SQLite 自带快版替代分配包装器（检查项同 valgrind 但快得多） | 内存类失败；valgrind 只在发布前对子集跑，memsys2 可高频跑 | ASAN/MSAN/Valgrind 类工具 + 自研快速检查器互补（快工具高频、慢工具深查） |
| UB 检查矩阵（-ftrapv / -fsanitize=undefined / /RTC1 / char 符号性 / 位宽 / 字节序 / 架构） | 仪器化构建重跑全套测试 | 移植性疑点、两轮输出不一致时 | UBSan 矩阵 + 交叉编译矩阵 |
| `PRAGMA integrity_check` / signature / cksum | 结构自检 pragma / 表内容指纹（count+每列 md5sum）/ sqlite_master+全表 md5 | 每次故障注入后例行体检；崩后断言状态不变量 | 状态指纹/校验和自检命令 |
| TH3 错误行前缀（单空格）+ 版本指纹 + verbosity 四档 | 机器可解析输出约定 | 大输出文件里捞失败；确认测的是哪个构建 | 结构化日志：稳定前缀 + trace id + 多档 verbosity |
| save_prng_state / restore_prng_state（`SQLITE_TESTCTRL_PRNG_SAVE/RESTORE`） | TCL 命令，PRNG 状态存档/恢复 | 参数化循环测试每轮重放前 | RNG 状态快照/恢复 API（测试钩子） |
| crashsql / do_ioerr_test / do_faultsim_test（-prep/-body/-test） | 故障注入驱动：子进程崩溃、I/O 错误计数、OOM 注入 | 掉电/IO/OOM 类失败的复现与遍历 | 故障注入 harness（OS 抽象层注入） |
| fuzzcheck `g.zTestName`/`g.zTextName`、`--script`、`--slice/--sqlid/--dbid/--skip`、`--result-trace/-v`、`--prng-seed N` | 崩溃时调试器里读全局变量名定位是哪个用例；导出可重放 CLI 脚本；分片与逐条跟踪（源笔记两处分别写作 g.zTestName 与 g.zTextName，以当时代码为准） | fuzz 用例崩溃后的定位与重放 | 测试当前用例名暴露为可读全局态 + 用例 id 化检索 |
| `halt` / `hash-threshold 0` | sqllogictest 控制记录：截断保现场 / 调试归零看明文 | 对拍失败时看具体差在哪条记录哪个值 | golden 文件的明文调试模式 |
| VDBE_PROFILE | SQLite 自带编译期剖析选项；论文凭它精确定位到"哪几条虚拟指令慢" | 性能回归（测试绿但变慢） | 内建 profiler / perf 出口 |
| `/*OPTIMIZATION-IF-TRUE*/` / `/*OPTIMIZATION-IF-FALSE*/` | 源码注释，标记"只为加速、不改变输出"的分支，令变异测试豁免 | 变异测试假阳性处置 | 无影响分支标注（供测试工具豁免） |

注意：所有调试设施以 SQLITE_DEBUG 构建为前提，否则静默失效；且调试设施非官方支持、随时可能变，笔记与脚本引用时要记录当时 SQLite 版本。源04 的设施面向"理解核心库本身而非应用"，错拿去调试应用层是归因错误。

## 十、失败即资产（调试的收尾）

- bug 复现脚本永久留在测试文件里（crash-5.x 注释完整记录当年 auto-vacuum bug 的复现脚本）。
- 任何 bug 修复必须伴随一个能复现它的测试用例进入套件，否则不算修复。
- fuzzer 发现的每个 crash、每次 invariant 失败都回灌用例库（--load-sql/--load-db/--load-dbsql）成为永久回归；readme 表记录语料来源。
- 系统性失败（从某个 N 开始全挂）的知识固化成 -exclude 表 + 注释说明原因，比删测试好。
- 每次事故/新特性沉淀为新测试模块；发现新问题就增补发布 checklist 条目。
- 子进程崩溃消息做兼容映射（Windows `child killed: unknown signal`、LeakSanitizer 报错 → 标准消息），避免 harness 层误报。

## 十一、与 systematic-debugging skill 的衔接

**直接交给它、这里不重复的话题**：根因四阶段调查流程本身（假设生成、假设验证、收敛到根因、根因确认后的修复设计）；"先理解系统再改代码"、禁止无假设乱试的纪律；修复后的 revert-fix 红绿验证（属 verification-before-completion）。

**本 skill 交付给它的输入（衔接点）**：
1. 一个可稳定复现的最小失败（复现命令一行可执行、随机性已固定、前置状态可恢复）。
2. 观测数据：trace 输出、断点现场、AST 图、integrity_check/signature 报告、失败自带实测值。
3. 已排除的定性结论：不是环境性、不是使用错误、不是文档化怪癖、不是测试假阳性（含排除依据）——让根因阶段不必重走分诊。

**反向依赖**：systematic-debugging 的"收集证据"阶段需要本文件的观测分级表（L0→L4）来选择手段；其"复现"阶段需要 seed/快照/PRNG 恢复技巧。

**边界案例**：观测做到 L3/L4 时（调试器断点、堆工具）已与"根因调查"重叠——操作上按"谁先拿到证据谁继续"处理：本 skill 负责把工具跑起来、拿到第一手现场；进入假设检验循环即移交。

## 十二、来源与边界

**来源**：04-sqlite-debugging.md（全部 7 条调试技巧、场景速查、SQLITE_DEBUG 前提警示）；08-fault-injection-source.md（测试名即复现参数、PRNG 三件套、快照原语、失败自带现场、-exclude 表、crash-5.x 留档）；10-sqllogictest-fuzzers.md（halt/hash-threshold、fuzzcheck 分片与调试、不确定性封死）；03-sqlite-th3.md（输出可解析性三件套、留档、preset、首错即退）；02-sqlite-howtocorrupt.md（失败定性四分法、环境变量清单、窄竞态窗口、假性损坏案例）；01-sqlite-testing.md（动态分析全家、泄漏自动检测、两轮比对、UB 矩阵）；05-sqlite-quirks.md（gotchas 优先排查、合格失败记录、断言写法）；06-vldb2022-paper.md（VDBE_PROFILE）；09-fossil-governance.md（VCS 取证一句衔接）；07-changelog201.md（排除：无失败调试素材，"GDBM" 命中是存储引擎误报）；notes/00（分工铁律、147/138 环境失败案例）。

Grep 覆盖说明：`minimal`、`heisenbug`、`flaky`、`replay`、`root cause`、`core dump`、`verbose` 等英文词形在 10 源中零命中；对应概念以中文词形命中（最小、隔离/子进程隔离、确定性、根因、现场、观测、插桩、verbosity），已全部收入。

**边界与未决**：
1. systematic-debugging 的阶段划分按 notes/00 的描述（"失败后的根因调查四阶段"）衔接，未逐字核对该 skill 全文；落地时以同目录下 `systematic-debugging` skill 的实际阶段名为准。
2. 通用 bisect 流程缺失：源09 只确认 Fossil/Git 支持 bisecting，无操作细节；"git bisect 定位引入提交"的标准步骤需另行补充或标注不在素材范围。
3. flaky 的统计手法缺失：重跑 N 次统计失败率、quarantine、retry 分析等通用手法在 10 源中无直接素材；素材只提供"封死不确定性"这一根本解法。
4. 设施表中"通用化对应物"列由笔记推断，非源文原文；落地时按目标项目实际情况改名。
5. 源04 页面未覆盖 ASAN/UBSAN（内存调试工具只提到 valgrind 与 MSAN）、未覆盖 PRNG 播种与环境变量——相关内容在 01/08/10 号源。
6. fuzzcheck 崩溃变量名两处写法不一（g.zTestName / g.zTextName），以实际代码版本为准。
7. VDBE_PROFILE（性能剖析）严格说是性能回归调试，放在观测分级 L2 作为性能类失败出口，勿混用于正确性失败。
