# 移植的坑：外部依据与可引用原话

`SKILL.md` 的「移植/照搬既有实现时的失效清单」一节的外部支撑。每条注明**证据等级**：
**Confirmed**＝权威文档/源码/实测明确写了；**Likely**＝来源可靠但属推断或经验之谈；**Unknown**＝找不到依据、只有本机案例。

---

## 1. 克隆代码会分叉，修复只落一处（Confirmed）

**来源**：Wikipedia "Code clone"（https://en.wikipedia.org/wiki/Code_clone）

> "if it needs updating, there is a risk that only some of the duplicates will be updated, leaving the others as-is."

> "the vulnerability exists in the duplicate even after it is fixed in one copy."

要点：克隆的分类学（exact/syntactic/semantic）在该页未严格给出，分类有主观性——空白、注释、变量名不同也算重复，甚至功能等价即可算。**维护成本随之上升**：改动可能只应用到部分副本，副本随时间互相漂移。

→ 对应本 skill：**同一事实只留一处**（offer 判据与 reader 判据各写一遍 → 漂移）；注释同样只留一处。

---

## 2. 一套测试跑多个平台：靠分层与参数化，不靠复制（Confirmed）

**来源**：SQLite "Testing"（https://www.sqlite.org/testing.html）与 "TH3"（https://www.sqlite.org/th3.html）

SQLite 不是"一套测试到处跑"，而是**四套独立 harness**：TCL（主开发套，51,445 个用例，大量参数化）、TH3（可移植 C 套，面向嵌入式/专用系统，只用公开接口，50,362 个用例）、SQL Logic Test（同一批 SQL 回放给 SQLite 之外的引擎 PostgreSQL/MySQL/SQL Server/Oracle 比对答案）、dbsqlfuzz（同时变异 SQL 与数据库文件）。

> "All of the tests above must run successfully, on multiple platforms and under multiple compile-time configurations, before each release of SQLite."

> "TH3 tests SQLite in an as-deployed configuration using only published and documented interfaces."

> "TH3 is able to run on embedded platforms that lack the support infrastructure of workstations."

> "TH3 tests are designed to run on embedded and specialized platforms that would not easily support TCL or other workstation services."

纪律：测试必须在不同编译器、优化开关、字符有无符号、32/64 位、大小端下各跑一遍；**覆盖插桩版与生产版必须输出完全一致**（不一致即 UB 或编译器 bug 信号）。

TH3 的做法值得直接抄：**测试主体只用公开接口**（平台差异隔离在 harness 层与配置头里，配置头决定哪些用例在当前配置下有效）。

→ 对应本 skill：移植测试时把平台差异收进可注入的缝；跨平台断言要"同一主体、多种配置"而不是复制多份。

---

## 3. Windows 平台语义：大小写、保留名、代码页（Confirmed）

**来源**：MS Learn "Naming Files, Paths, and Namespaces"（https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file）与 "Code Pages"（https://learn.microsoft.com/en-us/windows/win32/intl/code-pages）

命名/路径：
- "Do not assume case sensitivity."（NTFS 支持 POSIX 大小写语义但默认不是；POSIX 系统会当成不同名字）
- 路径组件用反斜杠分隔；保留设备名 `CON PRN AUX NUL COM1…COM9 LPT1…LPT9`（带扩展名同样保留，如 `NUL.txt`）
- 名字不以空格或句点结尾；保留字符 `< > : " / \ | ? *` 与 0x00–0x1F

代码页：
- "All [ANSI versions of API functions] use the currently active code page."
- "Data converted from one SBCS or DBCS code page to another is subject to corruption, because the same data value on different code pages can encode a different character."
- "Data converted from Unicode to SBCS or DBCS is subject to data loss, because a given code page might not be able to represent every character used in that particular Unicode data."
- 新代码应走 Unicode，避免代码页差异与本地化问题。

→ 对应本 skill：编码不是"加个 encoding 参数"就完了——代码页互转会**改字或丢字**，跨平台测试数据要显式声明其编码。

---

## 4. 行尾：checkout 出来是哪种由配置决定（Confirmed）

**来源**：git-config `core.autocrlf`（https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreautocrlf）

- `true`：入库 CRLF→LF、出库 LF→CRLF
- `false`：不转换
- `input`：入库 CRLF→LF、出库不动

仓库里存的是归一化的 LF，检出时按配置还原平台合适的行尾。

→ 对应本 skill：行尾差异不是"仓库坏了"，是配置；移植来的文件若带 CRLF，入库会被折成 LF（diff 会显示整文件变化——本次 dotfiles 提交时就见到过 "CRLF will be replaced by LF" 警告）。

---

## 5. 目录列举顺序没有跨平台保证（Confirmed，本机实测）

本机实测（magpie plugins #1863）：依赖目录列举顺序的 tie-break 测试——
- Windows（NTFS）：去掉 tie-break **不红**（NTFS 恰好按名列举）
- WSL（ext4）：去掉 tie-break **红**（先列 `s.enc`）

即"Windows 上按名"是 NTFS 的巧合，不是契约。维护者原话：*"Removing the tie-break turns it red in WSL (ext4 lists `s.enc` first) but not on Windows, where NTFS already lists names in order. That's fine: the test guards the order where the directory doesn't."*

→ 对应本 skill：任何"取第一个/最后一个文件"或依赖列举顺序的逻辑，必须显式排序，且测试要在**顺序不保证的那个平台**上守。

---

## 6. 变异/输入变形能挖出绿测试漏掉的 bug（Confirmed，机制层面）

**来源**：LLVM SanitizerCoverage（https://clang.llvm.org/docs/SanitizerCoverage.html）

该页确证的是**数据流引导的 fuzzing** 支持与 `trace-pc-guard`（每条边一个 `uint32_t` guard）：

> "Support for data-flow-guided fuzzing."

该页本身**不**描述"用覆盖率反馈去变异语料"（那是 libFuzzer 的机制），所以此处只作为"覆盖率引导可以系统性地找 bug"的机制佐证，不作为变异测试流程的引用。

dbsqlfuzz（SQLite 自述）则是**同时变异 SQL 与数据库文件**走到单输入 fuzzer 到不了的状态——变的是"输入 + 状态"两端。

→ 对应本 skill：本次 #1863 的维护者手法（亲手关掉缓存/放宽判据/倒排序，看测试红不红）就是最轻量的变异测试；libFuzzer 式的语料变异是它的工业化版本。

---

## 7. 移植 vs 重写：移植带走的知识比想象中多（Confirmed，观点）

**来源**：Joel Spolsky "Things You Should Never Do (Part I)"（https://www.joelonsoftware.com/2000/04/06/things-you-should-never-do-part-i/）

> "The idea that new code is better than old is patently absurd."

> "When you throw away code and start from scratch, you are throwing away all that knowledge."

该文针对的是"整产品重写"，不直接谈"从别的项目搬代码"。**移植的类比**：搬过来的是原作者踩坑换来的知识与隐含前提；丢掉重写，等于丢掉这些。

→ 对应本 skill：**照搬时把隐含前提一起搬**（前提清单先行），而不是只搬代码形状。

---

## 8. 本机案例（Confirmed，来源见 SKILL.md）

| 来源 | 移植踩的坑 |
|---|---|
| magpie plugins #1863 | 谓词副本漂移（offer 判据 vs reader 判据）；注释副本；照搬单文件 `existsSync` 到目录 store 变宽；移植来的缓存测试在删掉缓存后仍绿；平台目录顺序差异只在 WSL 露出来 |
| leveldb #1387 | fork README 断言的因果（构建开关泄漏到消费者）被消费者工程 5 分钟证伪——**库内全绿测不到消费面** |
| leveldb #1385 / memsearch | 整文件替换移植会静默抹掉目标版本独有功能（无报错） |
| memsearch #856–#859 | 对抗输入进错误处理器自身（except 块二次引爆） |

---

## 9. 没找到外部依据的（Unknown）

- "同一谓词只留一处"作为一条**通用工程原则**的权威出处（上面 #1 的克隆文献讲的是"重复代码"，不完全等价于"同一判断被两处独立实现"）；本 skill 把它作为实操规则给出，依据是 #1863 的实弹。
- 移植测试必须"亲手弄坏一次"这一**流程要求**的外部出处（LLVM/SQLite 讲的是覆盖与 fuzz 机制，不含"移植后重做红绿校准"这条流程）；依据是 #1863 与本 skill 的 Iron Law。
- Electron safeStorage 的 `v10` 格式细节（本地 State + DPAPI + AES-256-GCM）无外部文档可引——这是本机实测（Desktop 0.2.9）得到的，属私有格式。
