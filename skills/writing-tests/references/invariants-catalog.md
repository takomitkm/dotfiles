# 不变量目录（断言与判定设计）

> SKILL.md 第 4 阶段（断言与不变量）的展开。测试怎么"判定通过"——oracle 路线、六类不变量家族、红绿验证、失败定性。SQLite 实例仅作对照例，通用化写法见各节。合并自步骤 w4-assertions.md。

## 1. 判定通过的四条 oracle 路线（期望值从哪来）

期望值从不手写，共四条路线，两两可叠加：

1. **跨实现对拍（differential testing）**：用独立开发的引擎/实现自动生成参考答案，"人只写查询，不写答案"。独立实现犯同一个错的概率低。（SQLite 实例：sqllogictest 用 PostgreSQL、MySQL、SQL Server、Oracle 10g 生成参考结果。）
2. **golden-file + 内容哈希对拍**：completion 模式（参考实现回填结果）/ validation 模式（被测实现对拍）两模式分离，completion 幂等；期望值维护成本→0，rebaseline 成本低。（格式全解见 `test-design-playbook.md` 第 5 节。）
3. **蜕变关系（metamorphic）当期望值**：不依赖参考实现也不依赖 golden file，写"改写后必须同结果"（见第 3.4 节）。
4. **安全/健壮性属性**：只查"崩不崩、漏不漏、自洽不自洽"，不需要任何期望值。（fuzzcheck 头注释明说 "No attempt is made to verify the output"。）

两套体系回答两个不同的问题：对拍体系答"算得对不对"（结果正确性）；fuzz/注入体系答"会不会崩/漏/自相矛盾"（健壮性）。缺一不可，且都不需要手写期望值。

观念旁注：对比测试用自己的真实场景/数据，比任何厂商 benchmark 可信。测试代码是架构图的一等公民——VLDB 论文 Figure 1 里 Test Code 与 Utilities 并列在 Accessories 层，测试是架构组成部分而非外挂。

## 2. 不变量家族总表（6 类）

| 家族 | 是什么 | SQLite 实例 | 通用化写法 |
|---|---|---|---|
| **白盒不变量** | 埋在源码里的断言，验证内部状态假设（前置/后置条件、循环不变量、持有锁、写顺序），fuzzer 命中即报 | 6754 条 assert()；ALWAYS()/NEVER() 三形态三遍一致；testcase() 1184 处；sqlite3_mutex_held/notheld；journal-test VFS 监视"先 journal 后 DB"顺序违者断言；SQLITE_ENABLE_EXPENSIVE_ASSERT 昂贵档 | 关键内部不变式写成可开关的断言（调试构建开、生产关），给每个断言配"触发即失败"的观测通道；对"顺序必须如此"的资源操作写顺序监视器 |
| **黑盒自检（integrity_check 类）** | 被测系统自带的结构完整性检查，注入/崩溃后例行跑，期望值是字面量 "ok" | `PRAGMA integrity_check`（报告 free list 缺页等）；tester.tcl integrity_check proc（期望 {ok}）；faultsim_integrity_check（非 ok 即 error）；TH3 崩溃测试"重开库检查格式完好" | 提供/调用系统自检入口，每轮异常后必跑；自检失败信息要含实测差异明细 |
| **指纹对拍** | 把状态或输出压成一个指纹值（哈希/计数），断言"前==后"或"实测==参考" | signature proc（count + 每列 md5sum，崩前崩后对拍）；cksum proc（sqlite_master+表内容+2 个 pragma 的 md5，∈{注入前, 无故障值}）；sqllogictest hash-threshold MD5 + label 等价群组；TH3 版本指纹头尾交叉核对；manifest 文件 SHA3-256 逐文件验证 | 设计一个便宜的"状态指纹"函数（内容摘要而非全量快照），测试前后各取一次；对大输出用规范化+排序+哈希，保留"阈值调 0 看明文"的调试退路 |
| **蜕变关系** | 不写期望值，写"变换后结果必须不变"的关系；对每个输出构造语义等价的替身计算，二者必须一致 | fuzzinvariants.c：每行结果必须被等价改写复现（包投影/DISTINCT/ORDER BY/WHERE 等值过滤，最多 99999 变体）；粘性 PRAGMA 与 34 个非确定函数自动关闭检查；虚表放弃判定；损坏单独归类 | 找领域内的"等价改写"（round-trip、投影、排序、常量过滤），把"改写后必须同结果"写成通用检查器；先封死非确定性（黑名单/粘性开关），否则全是假阳性 |
| **泄漏与资源不变量** | 每组测试/每个用例结束后，资源计数必须归零；异常路径（OOM/IO 错误）之后也不许泄漏 | sqlite_open_file_count==0（fd）；-ckrefcount：btree_pager_stats ref ∈{0,1} 且 pager state==0；sqlite3_memory_used()==0 否则 exit(1)；harness 每次运行自动跟踪泄漏；lookaside 先禁用再查 | 每组用例收尾固定跑一组零值断言（fd/内存/句柄/引用计数）；用计数器接口暴露内部资源账目；查泄漏前先关掉会遮蔽账目的缓存池 |
| **错误行为不变量（"两种结局必居其一"类）** | 注入故障后不预测具体结局，只断言结果落在合法结局集合内；"底层失败但上层报成功"与"没失败却报错"都是违例 | do_ioerr_test：{未触发且成功} ∪ {触发且失败}；-cksum：checksum ∈ {旧值, 完整执行后的值}；OOM：{正确结果, "out of memory"}，写语句另加{无效果/回滚}；faultsim_test_result 白名单（首项=无故障正确结果，有故障不得取首项）；崩溃测试 signature ∈ {崩前, 事务完成后}；畸形文件必须报 SQLITE_CORRUPT | 把"可接受结果集合"显式列成白名单（首项=无故障正确结果），断言"实际 ∈ 集合"且"无故障 ⇒ 恰为首项"、"有硬故障 ⇒ 报对类型的错"；benign 失败单独计数并从硬故障中扣除 |

## 3. 家族展开

### 3.1 白盒不变量（源码内断言）

- **assert() 密集埋点**：SQLite 核心含 **6754 条 assert()**，验证函数前置/后置条件与循环不变量；数量多且在性能关键位置——**开启 assert 引擎慢约 3 倍**，生产构建禁用（NDEBUG），定义 **SQLITE_DEBUG** 才启用。
- **ALWAYS()/NEVER() 宏三形态**：包裹"预期恒真/恒假"的防御性条件，兼作注释标明防御代码：

```c
/* 1. 发布形态（直通） */   #define ALWAYS(X)  (X)                  #define NEVER(X)   (X)
/* 2. 测试形态（断言） */   #define ALWAYS(X)  ((X)?1:assert(0),0)  #define NEVER(X)   ((X)?assert(0),1:0)
/* 3. 覆盖度量形态 */       #define ALWAYS(X)  (1)                  #define NEVER(X)   (0)
```

  测试套件**三种形态各跑一遍、共三遍，三遍结果必须完全一致**。另有运行时检查 `sqlite3_test_control(SQLITE_TESTCTRL_ALWAYS,...)` 验证部署时宏确实处于直通形态。
- **testcase() 宏**（源码 **1184 处**）：参数是"希望有测试用例让它既取真又取假"的条件；非覆盖构建是 no-op，覆盖度量构建里检查真假两侧都有测试。三种用法：边界值两侧强制（`testcase(a==b)` / `testcase(a==b+1)`）、switch 多 case 共块逐一标注（`testcase(op==OP_Add)` / `testcase(op==OP_Subtract)`）、位掩码逐位验证（保证 MC/DC 第 2 条"每个条件独立影响判定结果"）。
- **mutex 断言**：`sqlite3_mutex_held()` / `sqlite3_mutex_notheld()` 在 assert() 中大量使用，验证 mutex 在所有正确时刻被持有与释放。
- **journal-test VFS**（顺序不变量监视器）：监视数据库文件与 rollback journal 之间的所有磁盘 I/O 流量，确保没有任何内容在"先写入并 sync 到 journal"之前被写进数据库文件；**发现不符即触发断言失败**（机制细节见 `fault-injection-mechanisms.md` 第 2.9 节）。
- **昂贵断言档**：TH3 的 test.rc 启用 `-DSQLITE_ENABLE_EXPENSIVE_ASSERT`——断言也分级，贵的只在专门配置开。
- **白盒断言是 fuzzer 的抓手**：assert 内部状态断言（如校验次级日志状态）让 fuzzer 命中即报。官方 howtocorrupt §8.9 的 bug（`<` 误写成 `<=`，3.35.0 引入，3.37.2 修复）正是定制 fuzzer 命中"校验次级日志内部状态的 assert() 语句"发现；原文："had it not been for the intensive use of assert() statements in SQLite, the persistence and tenacity of the security researchers, and their customized state-of-the-art fuzzer"——无此组合，obscure bug 可能多年不被注意。

### 3.2 黑盒自检（integrity_check 类）

- **`PRAGMA integrity_check`**：结构层自检。官方每版本跑模拟电源故障/I/O 错误/OOM 测试验证无损坏；integrity_check 可报告空闲链表缺页等异常（如 3.6.16–3.7.2 incremental_vacuum 丢页 bug：不丢数据、只是文件变大、integrity_check 报 free list 缺页）。
- **integrity_check proc**（tester.tcl）：`do_test $name [list execsql {PRAGMA integrity_check} $db] {ok}`——期望值就是字面量 `ok`。
- **faultsim_integrity_check**（malloc_common.tcl）：`set ic [$db eval { PRAGMA integrity_check }]; if {$ic != "ok"} { error "Integrity check: $ic" }`——faultsim 层的固定加固版本，报错文本自带实测值。
- **验收标准模板**：I/O 错误测试收尾必跑结构检查确认无损坏；崩溃测试验收 = "要么完全成功、要么完全回滚 + 结构检查通过"。
- **每轮注入后例行体检**：howtocorrupt 可执行条目——用 integrity_check 做每轮注入后的例行体检。
- 崩溃测试还要求"重开库后检查格式完好"（TH3 快照路线的验收步骤之一）。

### 3.3 指纹对拍（signature / cksum / 哈希）

- **signature proc**（crash.test）：`proc signature {} { return [db eval {SELECT count(*), md5sum(a), md5sum(b), md5sum(c) FROM abc}] }`——表内容的指纹 = 行数 + 每列 md5。用法：崩前 `set ::sig [signature]`，崩后重开库再取一次，`do_test crash-1.3.$i { signature } $::sig` 断言**崩后状态 == 崩前**。
- **cksum proc**（tester.tcl 第 2121-2139 行）：对 `sqlite_master` + 全部表内容 + 两个 pragma 做 md5。do_ioerr_test 的 `-cksum` 用法：循环前先**无故障跑一遍**记录 `$::goodcksum`，注入前再取一次 `$::checksum`；失败后重开库取 cksum，**必须等于"注入前的 checksum"或"无故障跑完的 checksum"二者之一**——写失败后数据库必须还是这两个合法状态之一。
- **sqllogictest 的 MD5 对拍**：`hash-threshold N` 之上不落具体值，落一行 `<N> values hashing to <md5>`（样本：`30 values hashing to 3c13dee48d9356ae19af2515e05e6b54`）；验证时对被测引擎输出做同样的规范化渲染 + 同样排序 + MD5，比 32 字节摘要。排序发生在哈希之前。计数单位是**值**不是行。阈值默认建议 **10~20**；**调试时把 hash-threshold 设 0 看明文**，或用 `halt` 截断保留现场。
- **值渲染规范化是对拍前提**：integer 按 `printf('%d')`、浮点按 `printf('%.3f')`、NULL→`NULL`、空串→`(empty)`、控制字符→`@`；无 ORDER BY 的多行结果必须 rowsort/valuesort 用渲染后文本 strcmp——把天然不确定性在客户端归一才能对拍。
- **label 等价群组**：同一 label 的查询（无论写法差异、引擎差异、甚至被 skipif 跳过）必须同结果——"语义等价"变成可机械检查的属性。
- **指纹断言稳定的前提是确定性**：(操作序列, 故障点参数, seed) 三元组确定 ⇒ 磁盘终态确定 ⇒ signature 断言稳定；seed 三件套见 `fault-injection-mechanisms.md` 第 8 节。
- **版本指纹自证**：TH3 测试输出开头打印 `SQLITE_SOURCE_ID` 并与运行期 `sqlite3_sourceid()` **交叉核对**、列出编译期选项，结尾**重复**版本 ID——防"测错了版本/测错了配置"的低级事故；两行总汇连同版本 ID 记入发布 checklist。
- **VCS 层完整性**：manifest 文件内含树中每个文件的名字与 SHA1/SHA3-256 hash，可写脚本逐一对源码文件验证；check-in hash = manifest 本身的 SHA3-256（去掉末行 "# Remove this line..." 再算）；重算 hash 即发现文件的意外改动；SHAttered 后两周交付 SHA-3 迁移——"attacks only get better, never worse"（哈希升级纪律）。

### 3.4 蜕变关系（metamorphic 不变量）

- **fuzzinvariants.c（2022-06-14，19,551 字节）核心思想**：传入刚返回 SQLITE_ROW 的 sqlite3_stmt，"记录当前行输出 → 构造一个应返回同一行的替代查询 → 跑替代查询并验证确实返回同一行"。
- **变体查询生成表**（最多 **99999** 个变体）：对原查询 `<query>` 逐行验证它能被以下等价改写复现：

```
0     SELECT * FROM (<query>)
1     SELECT DISTINCT * FROM (<query>)
2     SELECT * FROM (<query>) ORDER BY 1
3     SELECT DISTINCT * FROM (<query>) ORDER BY 1
4     SELECT * FROM (<query>) WHERE <all-columns>=<all-values>
5     SELECT DISTINCT * FROM (<query>) WHERE <all-columns>=<all-values>
6     SELECT * FROM (<query>) WHERE <all-columns>=<all-values> ORDER BY 1
7     SELECT DISTINCT * FROM (<query>) WHERE <all-columns>=<all-values> ORDER BY 1
N+0   SELECT * FROM (<query>) WHERE <nth-column>=<value>
N+1   SELECT DISTINCT * FROM (<query>) WHERE <nth-column>=<value>
N+2   SELECT * FROM (<query>) WHERE <nth-column>=<value> ORDER BY 1
N+3   SELECT DISTINCT * FROM (<query>) WHERE <nth-column>=<value> ORDER BY N
```

  改写走不同代码路径（DISTINCT、隐式排序、WHERE 常量传播、索引选择不同），两边不一致就是查询引擎缺陷。
- **触发条件**：语句执行成功（SQLITE_DONE）、纯 SELECT（没碰 pragma、无黑名单函数、无非查询语句）、非 EXPLAIN、有输出行。计数进 g.nInvariant，收尾报告 "fuzzcheck: %u query invariants checked"。
- **自动关闭检查的两类豁免**（防止假阳性）：
  - 粘性 PRAGMA：`hard_heap_limit` / `reverse_unordered_selects` 一旦被用例打开，后续不再做不变量检查（"BTS_BADPRAGMA is sticky. ... should inhibit all future attempts at verifying query invariants"）；
  - 非确定性函数黑名单（**34 个**：avg/count/max/min/sum/random/randomblob/date/datetime/julianday/strftime/unixepoch/group_concat/json_group_array/window 函数等）——只要用例引用了它们（BTS_BADFUNC），不变量检查即关闭。理由：不变量比较要求查询结果可复现，非确定性输出没有对拍意义。
- **放弃判定的场景**：虚表场景下等价性不保证——"invariant-error ignored due to the use of virtual tables"；损坏数据库单独归类——"invariant-check: failed due to database corruption"。
- **失败报告**：reportInvariantFailed 打印原查询、替代查询与两边的完整结果。
- **通用化**：任何有"等价改写"概念的领域（编译器 IR、查询计划、正则引擎、序列化 round-trip）都可以套：对每个输出构造一个语义等价的替身计算，二者必须一致；代价是必须先把环境里的非确定性封死。

### 3.5 泄漏与资源不变量

- **设计承诺**：SQLite **即使在 OOM 或磁盘 I/O 错误等异常之后也绝不泄漏内存**；TCL 和 TH3 都在**每一次测试运行中自动跟踪系统资源并报告泄漏**（内存、文件描述符、线程、mutex 等），零配置。
- **fd 泄漏计数**：每组 malloc 测试后 `do_test malloc-1.X { catch {db close}; set sqlite_open_file_count } {0}`——全局 fd 计数（os_*.c 维护、Tcl_LinkVar 暴露）必须归零（malloc-1.X ~ malloc-5.X 全是这个模式）。
- **pager 引用计数**：do_ioerr_test 的 `-ckrefcount`——`btree_pager_stats` 的 ref 必须为 0（无事务）或 1（有事务）；且 autocommit 且 normal 锁模式下 pager state 必须为 0（xUnlock 失败可能把锁留在文件上，兜底检查）。
- **内存归零断言**：fuzzcheck 每个用例跑完 `if( sqlite3_memory_used()!=0 ){ fprintf(stderr,"Memory leak: %lld bytes in %d allocations\n",...); exit(1); }`——**泄漏即失败 exit(1)**，随后 heap limit 复位；fuzzershell 同样 "An error is raised if there is a memory leak"。
- **泄漏检测的前置条件**：lookaside 分配器是绕过主堆的小对象内存池，堆调试工具（valgrind/MSAN）看不到池内的事，泄漏/越界/UAF 可能被遮蔽；排查内存问题先禁用 lookaside（`SQLITE_CONFIG_LOOKASIDE`，CLI 即 `sqlite3 --lookaside 0 0`），再上 valgrind/MSAN 复跑。
- **快速版内存检查器**：`SQLITE_MEMDEBUG` 插入 memsys2 包装器，检查项与 Valgrind 相同（内存泄漏、缓冲区越界、使用未初始化内存、use after free），但快得多→可更频繁、跑更长测试；Valgrind（模拟器）只跑子集（每次发布前 veryquick + TH3 覆盖测试过一遍）。
- **harness 自报资源**：TH3 每个配置结束打印 "TH3 memory used: 6373738"——harness 自身占用也进输出，帮发现目标环境资源边界问题。
- **通用结论**：故障处理代码最常见的 bug 不是崩溃而是资源泄漏；每组 trial 后一个 `count == 0` 断言成本极低。

### 3.6 错误行为不变量（合法结局集合）

**先于测试定义"可接受结果集合"**：
- 每种故障类型注册时就绑定合法错误表：`FAULTSIM(oom-*) → {{1 {out of memory}}}`、`ioerr-* → {{1 {disk I/O error}}}`、`interrupt → {{1 interrupted} {1 interrupt}}`——"哪些错误消息是合法的"定义在故障类型上，不散在测试里。
- 断言模板：`faultsim_test_result {0 {1 {} {} 1}}`——第一项 = 无故障正确结果；其余可接受错误由注册表合入。strict 版加一条：有硬故障时**不得**取第一项（机制与代码见 `fault-injection-mechanisms.md` 第 4.4 节）。
- 持久化语义的合法集合：掉电后 ∈ {事务效果保留, 事务效果回滚}；IO 失败后 cksum ∈ {旧值, 完整执行后的值}；OOM 后 ∈ {正确结果, OOM 错误}（写语句四选一：成功/无效果/回滚等，注释列 1/2a/2b/2c）。
- I/O barrier 语义下**允许丢持久性、不允许文件不一致**——"损坏（corruption）"与"丢持久性（loss of durability）"是两类不同断言。

**I/O 错误的核心不变量**（"两种结局必居其一"）：
- 原文注释："One of two things must have happened: 1. We never hit the IO error and the SQL returned OK 2. An IO error was hit and the SQL failed"——判定式：`expr { ($s && !$r && !$q) || (!$s && $r && $q) }`，其中 `$s = ($::sqlite_io_error_hit==0)`。翻译：**要么错误从未触发且脚本成功，要么错误触发且脚本失败**——不允许"底层失败了但上层报成功"，也不允许"没失败却报错"。
- **benign 修正**：若失败全是 benign 的（`hit > hardhit`）而 body 返回 0（成功），强制按失败算（`set r 1`）——benign 失败是"库承诺自行处理"的探测性调用，不构成违例，但也不许当成功路径混过断言。

**OOM 后判定不变量**（do_malloc_test，预期结果恒为 `{1 1}`）四条：
1. 无硬失败（nFail-nBenign==0）⇒ body 必须成功（报错即挂，包括 SQL 自身语义错误——保证测试自身健康）；
2. 有硬失败 ⇒ body 必须以 OOM 族错误失败：错误码 7（SQLITE_NOMEM）、消息 "out of memory"、或 db 句柄已被销毁（`[info command db]==""`）；
3. 有硬故障却成功 ⇒ 测试失败；报了别的错 ⇒ 测试失败；
4. SELECT 的合法结局二选一（doPassiveTest）：`{1 {out of memory}}` 或正确结果。

**崩溃测试的状态不变量**（crash.test 三层断言模式）：
1. **崩没崩**：crashsql 必须返回 `{1 {child process exited abnormally}}`（Windows 的 `child killed: unknown signal` 和 LeakSanitizer 报错都映射回标准消息）；
2. **状态不变量**：重开库后 signature 必须等于崩前（未提交事务必须回滚）；
3. **integrity_check**：结构层无损坏。
- "delay 太大没崩"的处理（fin 技巧）：`if { $c == {0 {}} } { set ::fin 1; set c {1 {child process exited abnormally}} }`——改写成"算崩过"让本轮 do_test 过，`if {$::fin} break` 提前结束循环；"事务里有几次 sync"由此变成被测事实。
- crash-1.8/1.10 反向验证：崩点超过实际 sync 次数 ⇒ 事务正常完成（返回 `{0 {}}`）且**数据真的变了**。

**具体错误文本断言**（ioerr-10）：不止断言"错误了"，而是断言"报的是这个错"：`if {$msg != "UNIQUE constraint failed: t1.a"} { error $msg }`。

**损坏响应断言**（畸形文件三类改动）：改数据中段字节→内容变化仍良构；改未使用字节→无影响；**改定义结构的字节（关键场景）**→必须以 **SQLITE_CORRUPT** 返回码报告，同时不发生缓冲区溢出、NULL 指针解引用或其他不健康行为。

**抽象**：**断言不变量集合，而不是断言具体结局**。掉电后的合法结局是集合；测试不预测走到哪条，只断言落在集合内。faultsim_test_result 是把这个思想模板化的成品。

### 3.7 契约与怪癖断言（期望值跟着被测契约走）

- **把怪癖固化为具体断言**（9 条模板，锁定当前行为防止无意改变）：
  - `SELECT 1='1'` → 返回 0（类型比较语义）；
  - INSERT 'wxyz' 进 INTEGER 列成功且原样存回（灵活类型）；
  - TRUE/FALSE 即整数 1/0（无独立 BOOLEAN 类型）；建名为 TRUE 的列后，同名列使关键字退化为标识符而非字面量（3.23.0+ 兼容例外）；
  - 2000 字符进 VARCHAR(50) 不截断；
  - 普通 PRIMARY KEY 插 NULL 成功 / INTEGER PRIMARY KEY 插 NULL 自动转唯一整数 / WITHOUT ROWID 与 STRICT 表报错（主键三态）；
  - 触发器名叫 "AFTER" 且是 BEFORE 触发器（关键字当标识符）；
  - 外键默认 OFF（不加 PRAGMA 时不强制）；
  - 双引号字符串字面量行为（DQS）；
  - 聚合裸列并列时**只做存在性/集合比较，不做具体行比较**。
- **配置变体下同一套断言预期不同**：默认编译 vs `-DSQLITE_DQS=0` / `-DSQLITE_ENABLE_ICU` / `-DSQLITE_DEFAULT_FOREIGN_KEYS=1`——DQS=0 下双引号用例应报错。
- **版本矩阵用例**：行为随版本变化的条目必须跨版本跑（TRUE/FALSE 关键字 3.23.0+、DQS 警告 3.27.0、DQS 可关 3.29.0、STRICT 3.37.0、CLI 默认关 DQS 3.41.0）。
- **跨引擎对照**："同一 SQL 在不同引擎结果不同"是预期内的——先查差异清单再写预期。
- **让步写法**：不确定的输出只断言存在性/集合；期望值本身要跟着被测契约走。

## 4. 红绿验证：证明"测试本身有效"

- **红绿校准（实战教训，最高优先级）**：故障注入测试要先在"确定失败注入点"上对拍——**注入关→过，注入开→红**——red-green 闭环后才说明断言真的接到了故障上；否则"测试永远绿"可能只是注入根本没生效（假绿）。与 `verification-before-completion` skill 衔接：revert-fix 必须红一次（详见该 skill，本文件不重复）。
- **自然红绿基线**：故障点遍历循环里，每个 N 都先跑 prep（无故障路径）再注入；do_malloc_test 明确判"无硬故障却报错⇒测试失败"——**0 故障轮就是绿基线，注入轮就是红要求**；0 号轮红不了说明注入器坏了，正常轮绿不了说明断言对了。
- **崩没崩本身是断言**：crashsql 返回标准崩溃消息才算注入成功；返回 `{0 {}}` 说明 delay 超过 sync 次数，用 fin 技巧提前 break——"注入器确实触发了"也要验证。
- **变异测试（mutation testing）**：源码→汇编（gcc -S）→逐条遍历汇编把每条分支指令改成**无条件跳转或 no-op**→重编译→验证测试套件能抓住这个变异。TH3 的 mutation-test.tcl 自动化全过程，最后显示 **"survivors" 汇总——幸存者 = 未被检出的变异**，即断言薄弱处。规模：分支指令超过 **20,000** 条 × 每条 **2 个**变体 × 每个测试最长 **5 分钟**；加速两招：harness 首错即退（fail-fast，多数变异几秒结束）+ 命令行限定只变异**最近改动的代码块**。误报豁免：只为加速、不改变输出的分支（strHash 例：改 no-op → 死循环超时；改无条件跳转 → 哈希恒 0——0 是合法哈希，只是链表退化变慢）用 `/*OPTIMIZATION-IF-TRUE*/` / `/*OPTIMIZATION-IF-FALSE*/` 注释豁免。信号解读：幸存者 = 要么代码可删（库更小更快）要么测试不足。
- **分支对输出的影响断言**：gcov 证明每条分支两个方向都走过还不够，要证明每条分支**都对输出产生了影响**；分支若对输出无影响 ⇒ 要么删代码要么补测试。
- **gcov 两轮 meta-test**：① `-g -fprofile-arcs -ftest-coverage` 编译运行 + `gcov -b` 出报告——这一轮"测的是测试套件不是产品"（meta-test），只验证覆盖到位；② 用**交付（as-delivered）编译选项**重编译重跑——这一轮才是真测试；**两轮输出必须完全一致**，差异=未定义行为或编译器 bug（GCC、Clang、MSVC 三家十年内都出过 bug，故必须按交付配置复测）。
- **对拍双跑类红绿**：
  - **开/关优化双跑**：`sqlite3_test_control(SQLITE_TESTCTRL_OPTIMIZATIONS,...)` 运行时禁用优化，整套测试开/关各跑一遍，**输出必须相同**——证明优化不引入错误；依赖"优化确实减少计算量"的计数类用例（数磁盘访问/排序操作/全表扫描步数）单独豁免。
  - **ALWAYS/NEVER 三形态三遍一致**（见第 3.1 节）同属此类。
- **对拍有效性的前提**：确定性封死（非确定函数黑名单、粘性开关）——见第 3.4 节。
- **红绿校准的自动化程度**：源00 的 red-green 教训是人工流程；SQLite 侧对应物是变异测试与 0 故障基线轮，但"注入点校准"没有现成自动化工具可抄——落地时需自行设计（如注入器自检 proc）。

## 5. 失败定性与环境分账（红了之后先分类再动手）

- **失败定性四分法**：真损坏 vs 假性损坏报告（文件没坏）vs 丢持久性（I/O barrier 语义允许）vs 资源泄漏无数据丢失——分类决定动作。再对照失效类别标注（断电丢失/部分写/乱序持久化/多进程并发/外部篡改/硬件/OS 非标/配置/自身 bug）归因。官方经验：四年只出 9 个损坏 bug 且全部极 obscure——轻易"发现损坏 bug"大概率是踩中使用错误而非库自身 bug。失败现场记录环境变量：journal 模式、synchronous、文件系统类型、版本、是否 mmap——这些正是触发条件。
- **怪癖分类**：每个失败先查 gotchas 清单——bug 还是文档化怪癖？（分类词汇与模板见 `failure-modes.md` 第 6 节。）
- **benign 故障分账**：nFail = 全部注入失败数；nBenign = 发生在"库承诺自行处理"代码区的失败数；**硬失败 = nFail − nBenign**。断言用硬失败口径，否则要么误报要么漏测。I/O 错误侧同构：`sqlite3_io_error_hit` 与 `sqlite3_io_error_hardhit` 分开计数。
- **环境性失败分账**（实战案例）：验证矩阵 MinGW 147/147 全绿、MSVC 147/138——9 个 Opencc 失败 = 环境缺数据，非代码问题；统计时单列，不混入代码失败。
- **已知吞错点固化**：`-exclude` 表 + 注释说明原因——哪些错误点会被上层合法吞掉，是测试跑出来的知识；一类系统性失败（某个 N 开始全挂）先查是不是吞错点移位。
- **豁免的显式化**：计数类用例在关优化跑时单独豁免；OPTIMIZATION-IF-TRUE 豁免变异测试；fuzzinvariants 对虚表/损坏库放弃判定或单独归类。
- **报告纪律**：基准/对照报告里失败与缺席要写出来，不许静默丢点（VLDB 论文明写 "certain DuckDB measurements are omitted because DuckDB encountered an error"）。
- **测试哲学**："Although SQLite cannot claim to be bug-free, its aggressive testing drastically reduces the chance of a bug appearing"——测试买的是低概率+改动信心，不是零 bug 承诺。

## 6. 判定结果的呈现与可判定性（要点）

- **报错自带现场**：integrity_check / signature / cksum / faultsim_test_result 的报错文本里都带实测值（如 `nfail=3 nbenign=1 rc=1 result=... list=...`）——失败即自带现场。
- **失败定位编码进测试名**：`malloc-1.transient.57` = 第 57 次分配失败、瞬态；`crash-4.2.$i.1` = attach 库 journal、delay=$i；子步骤拆成 .1/.2/.3（prep/注入/断言）。
- **机器可解析输出**：错误行固定可 grep 前缀；退出码 0/非 0；verbosity 分档；总汇行（"0 errors out of N tests"）连版本指纹进发布 checklist。
- 完整的输出/命名约定见 `test-design-playbook.md` 第 4 节。

## 7. 断言设计分步可执行清单（15 步）

1. **先选 oracle 路线**：有参考实现→跨实现对拍；输出可规范化→golden-file+内容哈希；有"等价改写"概念→蜕变关系；只关心健壮性→安全属性（crash/泄漏/自洽），不写期望值。两两可叠加。
2. **给状态造指纹函数**：内容摘要（count+md5）而非全量快照；测试前存、断言点取；要求确定性——(输入, 种子, 配置) 三元组固定 ⇒ 指纹稳定；种子用"消耗随机数"实现，每轮显式传参。
3. **为每类故障定义合法结局集合**：白名单首项 = 无故障正确结果；每种故障类型（transient/persistent 各一）绑定自己的合法错误消息表；断言"实际 ∈ 集合"且"有硬故障 ⇒ 不取首项"。
4. **区分硬失败与 benign**：库"允许失败自行处理"的探测性调用单独计数；断言口径用 硬失败 = 总失败 − benign。
5. **每组用例收尾跑资源零值断言**：fd 计数==0、内存归零、引用计数∈{0,1}、句柄清空；异常路径（OOM/IO 错误）之后同样跑——"异常之后也不泄漏"是设计承诺。
6. **每轮注入后例行跑结构自检**：integrity_check 类检查，期望值字面量 "ok"，非 ok 报错并带实测差异。
7. **校准 red-green 再信任结果**：先在确定失败注入点上验证"注入关→过、注入开→红"；注入器触发本身也是断言（崩没崩/nfail>0）；固定红绿基线轮（0 故障轮必须绿）。
8. **对关键断言做变异验证**：分支翻转成 no-op/无条件跳转，抓不住 = survivor = 补测试或删代码；"只加速不改输出"的分支显式豁免并注释。
9. **双跑对拍抓不确定性**：开/关优化两遍输出必须相同；插桩轮与交付配置轮输出必须一致；三形态（直通/断言/常量）三遍一致——差异即 UB 或编译器 bug 的信号。
10. **封死非确定性再写蜕变检查**：非确定函数黑名单、粘性开关处理、超时与资源上限（VDBE_OP 100000/表达式深度 500/LIKE 100/堆 100M）、虚表放弃判定、损坏单独归类。
11. **期望值跟契约走**：不确定的输出只断言存在性/集合；配置变体下预期不同要显式写；跨实现差异用条件记录（skipif/onlyif）+ 同 label 固化，不藏进 #ifdef。
12. **失败输出自带现场**：断言报错带实测值（nfail/nbenign/rc/result/list）；失败定位编码进测试名；子步骤拆 .1/.2/.3；错误行固定可 grep 前缀；总汇行连版本指纹进 checklist。
13. **哈希断言留调试退路**：hash-threshold 10~20，失败时归零看明文或 halt 截断现场；值渲染先规范化再哈希。
14. **测对版本**：输出头尾打印版本指纹并交叉核对（构建期 vs 运行期），列编译期选项；引用产物一律用不可变 hash。
15. **环境失败分账统计**：环境性失败（缺数据/缺配置）与代码失败分开计数、分别报告；失败与缺席要写出来，不许静默丢点。

## 8. 边界与未决（保留自步骤源）

- **dbsqlfuzz 源码私有**：覆盖率引导细节未证实；fuzzcheck 侧确认其产物走不变量+recovery 检查链，fuzzer 本体变异策略只有头注释级描述。
- **fuzzinvariants 的局限**：非确定函数（34 个）与粘性 PRAGMA 场景自动关闭检查；虚表场景放弃判定——蜕变关系不是无条件适用，前提"结果可复现"要靠环境加固保证。
- **ioerr 扩展码断言被临时关闭**：do_ioerr_test 的 `-erc` 当前版本被临时强制为 0——上游自己也在降级某条断言，原因未展开。
- **crash VFS 注释与代码不符**：ATOMIC 家族注释与代码是保守近似——注入器自身行为也要核实，不能只信注释。
- **TH3 专有**：开源用户拿不到、不能重跑；只能借鉴其设计（版本指纹、三形态、survivor 等）。
- **SLT 明文列出的两大坑**：UNIQUE 列的 NULL 跨引擎语义不同（避免在 UNIQUE 列用 NULL）、无 ORDER BY 的多行结果顺序不定（禁 nosort）——对拍期望值的两类经典歧义源。
- **覆盖与抗攻击的张力**：100% MC/DC 保"正常使用鲁棒"、fuzz 保"恶意输入鲁棒"——双轨并行，不做单指标优化。
- **源07 无断言机制素材**：2016 访谈明确未讲测试体系，仅观念旁注可用。
