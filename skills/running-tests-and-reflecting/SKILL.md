---
name: running-tests-and-reflecting
description: Use when running tests after a code change and deciding which layers to run (quick subset / nightly matrix / soak / resident fuzzing), when measuring test coverage (statement, branch, MC-DC) and filling gaps with new tests, when a test fails and you need to triage, reproduce and minimize it, when verifying test effectiveness with red-green checks, or when distilling regression tests, gotchas and checklists after a fix. 触发场景: 跑测试、决定跑哪些层、循环测试、覆盖率度量与补测、测试失败排查、flaky/环境性失败、修复后沉淀回归测试。
---

# Running Tests and Reflecting（跑测试与反思）

## Overview（核心原则）

测试不是"跑一次通过就完"，而是一套**分层节奏 + 闭环**：改一次就跑得起的分钟级快速层买来改动速度与信心；失败先定性再动手（大量"失败"其实是环境、用法或测试自身的假阳性）；**bug 不算修复，直到暴露它的用例进入测试套件、且验证过"修复撤掉它会红"**。

为什么值得跑这么勤（SQLite 实证，对照数字见 references/run-strategy.md）：测试代码约为本体 590 倍（92,053.1 KSLOC vs 155.8 KSLOC；论文口径 600:1），全覆盖档在工作站上不到 5 分钟——"aggressive testing drastically reduces the chance of a bug appearing, which generally enables the developers to rapidly implement new features with high confidence"。反馈回路越大，整个系统越必须慢跑以免失控（"The larger the feedback loop, the slower the whole system must run in order to avoid loss of control"）；改一次只跑分钟级层，慢层留给提交/夜间与发布前。

## Iron Law

```
在声称"修复完成 / 测试通过"之前：
1. revert-fix 必须红一次（撤掉修复，新测试必须失败）——没红过的测试不算验证过；
2. 复现该 bug 的用例已进入测试套件（永久回归）——否则 bug 不算修复；
3. 环境性失败与代码失败分开统计——不得混入通过率。
```

## When to Use

- 改完一段代码，要决定**跑哪些层**（快速子集 / 编译矩阵 / soak / 常驻 fuzz）；
- 改的是持久化、资源、异常路径，需要**循环测试**（故障注入、崩溃、不变性循环）跑法；
- 跑完之后要度量**覆盖率**（statement / branch / MC-DC），或按覆盖缺口**补写用例**；
- **测试失败**了，要固定现场、定性分诊、复现并最小化（根因调查移交 `systematic-debugging`）；
- 修复之后要**验证测试有效性**（red-green 对拍）并**沉淀**回归测试、gotcha、checklist。

## 主流程：六个阶段

| 阶段 | 一句话 | 详细内容 |
|---|---|---|
| ① 分层执行 | 决定这次跑什么 | references/run-strategy.md（分层总表、harness 数字、慢工具取舍） |
| ② 循环测试 | 异常类行为的循环骨架 | references/run-strategy.md（A-F 六种循环完整跑法） |
| ③ 覆盖率度量与补测 | 度量"测够了没"并补缺口 | references/coverage-methods.md |
| ④ 失败调试 | 从测试红了到最小复现 | references/debug-failures.md；根因 → systematic-debugging |
| ⑤ 测试有效性验证 | red-green 对拍 | 本文件；证据纪律 → verification-before-completion |
| ⑥ 反思与沉淀 | bug 不修测试不收 | references/reflect-templates.md |

---

### 阶段① 分层执行——决定这次跑什么

按触发时机分层（SQLite 各档频率与时长对照数字见 references/run-strategy.md 第一节）：

| 层 | 触发 | 跑什么 |
|---|---|---|
| L0 改一次 | 每次 check-in 前 | 快速子集（除 fuzz/soak/异常注入类外的大部分测试），目标"足以抓住大多数错误，且只需几分钟而不是几小时" |
| L1 每天多次 | 日常维护 | 全覆盖快速回归（分钟级全覆盖档）+ 快速内存检查高频跑 |
| L2 提交/夜间 | 提交前后台 | 更全档 + 各种编译开关组合（fast/test/debug 档各一跑） |
| L3 持续后台 | 常驻 | fuzzer 常驻多核跑 trunk；interesting 用例回灌用例库 |
| L4 构建时 | 每次 make test | 重放历史 interesting 用例 + 不变量检查；泄漏检测自动执行 |
| L5 发布前 | release | 九件套：多平台×编译器×配置矩阵全绿、soak、动态分析子集、开/关优化两遍、UB 矩阵、覆盖两轮、变异测试、发布矩阵、人工 checklist（详见 references） |
| L6 回归兜底 | 每次修复后 | 回归用例永久进入 L0/L1 的每次运行 |

流程闸门：改动就位（merge/更新只落工作目录，未提交 = 闸门起点）→ 跑 L0 → 过了才显式 commit。把"没测就提交"的代价公开化（autosync/推送即公开）。

**三层执行成本（与上面 L0–L6 平行的一张速查表）**：

| 层 | 内容 | 时机 |
|---|---|---|
| PR required | 格式/静态、关键单元、关键集成、历史回归语料 | 每次 PR |
| Extended | 更大量属性/随机测试、并发交错、跨平台矩阵 | 定期或特定变更触发 |
| Nightly | 长 fuzz、压力、性能回归、环境兼容、大矩阵 | 定时 |

七条纪律（防空跑、固定非确定性、失败可复现、覆盖率不是目标、E2E 不是越多越好、CI 要给诊断）：见 `references/ci-hygiene.md`。

> 你现在的全量 CI（GitHub Actions 每次 push 全矩阵）在这个模型里的位置与升级路径，见文末「落地对照：GitHub Actions 全量 CI」节。

**Checklist（阶段①）**
- [ ] 本次改动按层归位：普通逻辑 → L0；持久化/资源路径 → 追加阶段②；是修复 → 确认回归用例已在套件（L6）
- [ ] 跑前自证版本指纹：输出首尾打印版本 ID 并与运行期交叉核对 + 编译期选项清单（防"测错了版本/配置"）
- [ ] 失败可捞：错误行有固定可 grep 前缀（SQLite 例：单空格前缀，`grep "^ "`）；退出码 0/非 0 有协议
- [ ] 泄漏检测内建：每次运行自动报告内存/fd/线程/mutex；fuzz 类用例每例结束内存归零，非零即失败
- [ ] 长跑保护：中途要切分支答疑时用多工作目录，不打断正在跑的测试
- [ ] 跑后：两行总汇（失败数/测试总数/时长/版本指纹）记入发布 checklist；各配置产物按子目录留档供测后分析

---

### 阶段② 循环测试——异常类行为跑多遍的骨架

OOM、I/O 错误、掉电、崩溃没法一次测完，靠"循环 + 参数化"。完整跑法（六种循环）见 references/run-strategy.md 第六节，要点：

- **失败点递进循环**：同一被测操作，故障注入点 N 从第 1 次开始逐次推进；每轮前恢复同一磁盘状态（快照 restore）+ PRNG 存档/恢复；断言"要么没触发且成功，要么触发且以合法错误失败"（不允许"底层失败上层报成功"）
- **自然终止**（无需预知总次数）：分配失败接口返回 0 / 本轮 IO 调用总数 < N / 本轮没注入成功 → 停
- **两遍模式**：瞬态（只失败一次）与持续（首次失败后一直失败）各跑一遍
- **崩溃类**：子进程在写操作中段崩，delay 从 1 递增换崩点、每轮换 seed；某轮"事务直接跑完没崩"即提前终止（把"事务里有几次 sync"变成被测事实）
- **不变性/等价循环**：同一查询集在 CREATE INDEX/DROP INDEX 之间反复跑、每遍结果必须相同；纯 SELECT 每行构造最多 99999 个等价变体验证
- **随机性只扩覆盖面**（不同 seed = 不同崩溃形态），不决定测试结果

**Checklist（阶段②）**
- [ ] 每轮前置状态可恢复（快照 + PRNG 存档），复现参数（N/delay/seed）编码进测试名
- [ ] 瞬态/持续两遍各跑
- [ ] 每轮收尾体检：结构自检（`PRAGMA integrity_check` 类）；OOM 组查文件计数归零；校验和 = 注入前/无故障跑完两个合法值之一
- [ ] 日常档 repeats 调小（如 100 → 10），发布前全量

---

### 阶段③ 覆盖率度量与补测

方法细节（三档指标定义、gcov 两轮 meta-test 全流程、防御代码三形态、testcase() 机制、变异测试 SOP、缺口归类表）见 references/coverage-methods.md。决策要点：

1. **选口径**：默认 branch coverage（每条机器码分支两个方向都求值过），statement 是最弱指标；关键核心逻辑加 MC-DC；外围组件允许较低目标——**分级设标**，用 gcov 类工具实测而非声称。
2. **gcov 两轮 meta-test**：插桩轮（`-g -fprofile-arcs -ftest-coverage` → `gcov -b`）**测的是测试套件不是产品**；再用交付编译选项重编译重跑同一套测试才是真测试；**两轮输出必须完全一致**（差异 = 未定义行为或编译器 bug——GCC/Clang/MSVC 十年内都出过 bug）。
3. **补测**：缺口先归类再动手——防御性恒真/恒假 → 标注不删；位向量 → 逐位补；边界 → 压线+越线成对；switch 共块 → 逐 case；变异幸存者 → 补测试/删代码/豁免；故障类别 → 电源故障+I/O 错误+OOM 缺哪个补哪个。
4. **变异测试**（关键代码/大改后）：证明每条分支都对输出产生了影响；只对最近改动的代码块做，fail-fast 下多数变异秒级。

**Checklist（阶段③）**
- [ ] 插桩轮与交付轮编译选项分开，两轮输出 diff 一致
- [ ] 缺口归类完毕才写用例（六类缺口表见 references）
- [ ] 新用例验证三连：gcov 恢复达标 → 两轮输出一致 → red-green 先红后绿（衔接阶段⑤）
- [ ] 幸存者逐个处置：补测试 / 删代码 / `/*OPTIMIZATION-IF-TRUE*/` 式注释豁免
- [ ] 发布前固定动作：快速层 + 覆盖测试过动态分析（Valgrind 类），不追全量
- [ ] 覆盖声明 + 两行总汇记入发布 checklist

---

### 阶段④ 失败调试——从测试红了到最小复现

**分工**：根因四阶段调查（假设生成 → 验证 → 收敛 → 修复设计）由 `systematic-debugging` 承担，此处不重复。本阶段只写"从测试失败出发"的特有步骤，交付物是三件套：**可稳定复现的最小失败 + 观测数据 + 已排除的定性结论**。分诊详表、复现技巧、观测分级 L0-L4、调试设施泛化对照表见 references/debug-failures.md。外部锚点（flaky 的定义、确认手段与证据边界；delta debugging 与 git bisect；fuzzing 崩溃件的留存价值）见 references/external-anchors.md。

**第 0 步 固定现场（动手前先保住证据）**
1. 保存完整输出与退出码；大输出按前缀 grep 失败行；不再跑任何会覆盖现场的东西
2. 核对版本指纹与编译选项——失败发生在你以为的那个构建上吗？
3. 记录环境清单（SQLite 例：journal 模式、synchronous、文件系统、版本、是否 mmap；通用化：平台、编译器、依赖版本、环境变量、数据文件——它们正是触发条件）
4. 从测试名/日志抄下复现参数（seed / delay / 失败序号 N / 用例 id）——好测试把参数编码在名字里（`malloc-1.transient.57` = 第 57 次分配失败、瞬态）

**第 1 步 定性分诊（先问"这是哪类失败"，再问"哪里错了"）**
1. **环境性失败**：缺数据/缺配置/平台差异。判别：换环境或补环境后是否消失。**单独记账，不混入代码失败**（实战对照见文末：MSVC 147/138 的 9 个失败全为环境缺数据，与 MinGW 147/147 分开统计）
2. **使用方式错误**：轻易"发现底层严重 bug"时，先对照失效模式清单排查自己的用法（SQLite 例：四年才 9 个致损坏 bug 且全部极 obscure）
3. **文档化怪癖**：查 gotchas 清单——是 bug 还是"feature, not a bug"？分类决定动作（改代码 / 加防御配置 / 记录为已知差异）
4. **测试自身假阳性**：benign 故障未扣除 / 无影响分支 / harness 逃逸面没封死（文件系统、调试 PRAGMA、无限循环、OOM）/ 计数类断言（关优化时预期失败）/ 假性损坏报告（版本混用、索引过期）
5. **底层不可靠**：插桩轮 vs 交付轮输出不一致 = UB 或编译器 bug
6. **真产品 bug**：以上都排除后才进根因流程（→ systematic-debugging）

**flaky（时过时不过）的处置与证据边界**：定义是"代码没变也可能过/不过"。Google 有成文机制：标记 flaky 后**连挂 3 次才报失败**（降低假阳性，但 15 分钟的测试要 45 分钟才暴露破坏）、flaky 率过高则**自动隔离 + 提 bug**、一致性率低于门槛的测试移到 reliability suite **保留覆盖但不 gate 提交**，rerun 只用于已标记 flaky 或用户明确要求（原话与代价见 references/external-anchors.md §1）。**但"必须先能复现才算 flaky"的门槛、隔离时长与归属、consistency rate 的具体阈值都没有公开**——本 skill"换环境后是否消失"的判法仍是我们自己的口径。有一条硬事实：Google 明说隔离会掩盖真 race condition、且 flaky 常在掩盖真实缺陷——所以重跑通过不等于没问题，隔离区里的测试不能"移出主干就没人管"。

损坏类失败另走四分类：真损坏 / 假性损坏报告 / 丢持久性（允许）/ 资源泄漏无数据丢失。

**第 2 步 复现**：最小命令行重跑单个失败用例；固定随机性（seed、PRNG 存档恢复、禁用/替换非确定函数）；快照恢复前置状态（含 journal/wal 全家）；故障注入类先对拍（注入关→过、注入开→红）；竞态类主动构造窄窗口（同刻双事件、边界值 `<` vs `<=`）。

**第 3 步 最小化**：用例分片二分（--slice/--sqlid/--dbid 类，逐次减半到单用例）→ 截断保现场（异常 query 后 halt）→ golden 哈希归零看明文差异 → 导出独立复现文件，摆脱 harness 依赖；复现命令写成一行可执行物。手工二分是 delta debugging 的简化版（系统收窄到 1-minimal，见 references/external-anchors.md §2）；**坏在哪次提交**这一问用 `git bisect` 机器辅助——但它要求一个确定的坏点，flaky 用例无法二分，先复现确认再 bisect。

**第 4 步 观测升级 L0→L4（先便宜后昂贵）**：运行输出与失败自带实测值 → 状态自检（integrity_check / EXPLAIN / 内容指纹）→ trace 家族（位掩码只开所需子集）→ 调试器断点 + 内部结构可视化 + 回溯调用栈 → 内存/UB 工具（先禁内部内存池，防"分配器遮蔽"，如 `sqlite3 --lookaside 0 0`）。

**第 5 步 移交**：带三件套进 systematic-debugging 根因四阶段；进入假设检验循环即移交（观测做到调试器/堆工具级别时，按"谁先拿到证据谁继续"处理）。

**第 6 步 收尾资产化**：→ 阶段⑥。

**Checklist（阶段④）**
- [ ] 现场保住：完整输出、退出码、失败行、版本指纹、环境清单、复现参数
- [ ] 六分类逐项过完，排除依据写下来（根因阶段不必重走分诊）
- [ ] 环境性失败单独统计
- [ ] 复现稳定：随机性封死、前置状态可恢复、命令一行可执行
- [ ] 最小化到单个用例/最小 SQL
- [ ] 移交材料齐：最小复现 + 观测数据 + 排除清单

---

### 阶段⑤ 测试有效性验证（red-green）

测试本身也要被验证——**没红过的测试不知道自己会不会红**。

- **注入对拍**：故障注入测试先在"确定失败注入点"上对拍——**注入关→过，注入开→红**，闭环后才声称测试自身有效
- **revert-fix**：声称修复完成前，把修复撤掉，测试必须红一次（恢复修复 → 绿）。这是 `verification-before-completion`"新鲜证据"纪律的直接应用——引用该 skill，不重抄
- **红的性质**：撤修复要得到**断言红**（`--- FAIL: TestX`），不是编译红（`build failed`/`undefined`）。禁用行为、保留符号（条件恒假/返回值换掉），别删符号——删符号只能证明"代码没了"（source: magpie WM_ACTIVATE mend 复盘，2026-12-04；写法细则见 writing-tests Iron Law）
- **测试缓存会制造假绿/假红**（source: magpie WM_ACTIVATE mend 复盘，2026-12-04）：恢复文件后 `RESTORED` 轮仍红、`go clean -testcache` 后连绿三次——缓存按内容/时间命中，恢复的字节或 mtime 差一点就可能复用旧结果。纪律：**红绿对拍每轮 `-count=1`；恢复后出现可疑红/绿，先清 test cache 再定性**（Go `go clean -testcache`；pytest `-p no:cacheprovider`；对应 harness 同理），别直接归因代码。
- **对拍脚本改写被 git 跟踪的源文件时保行尾**（source: magpie WM_ACTIVATE mend 复盘，2026-12-04）：Windows 上 Python `write_text` 把 LF 写成 CRLF（仓库 `.gitattributes` 要求 `eol=lf`），`git diff --numstat` 显示 0/0（内容等价）但工作树脏了、gofmt/CI 判据会漂。纪律：用 `read_bytes/write_bytes` 或 `newline=''`；脚本结束 `git checkout --` 兜底恢复生产文件；提交前核对 CRLF 计数（`b.count(b'\r\n')` 应为 0）。
- **对拍前提（不确定性封死）**：排序归一（顺序不定用 rowsort/valuesort 类处理）；非确定函数黑名单（被引用即自动关对拍）；粘性 PRAGMA 处理；被测库内部 PRNG 用固定 seed 控制；并列时取值不确定的断言只做存在性/集合比较
- **已知假阳性豁免**：benign 故障单独计数；"只为加速不改输出"的分支用注释豁免；依赖"优化省了计算量"的计数类断言在关优化时预期失败

**Checklist（阶段⑤）**
- [ ] 新回归测试在未修复代码上跑过一次且失败（红），且红是**断言红**不是编译红
- [ ] 注入类测试在注入关下全绿
- [ ] 对拍前封死了不确定性（seed/排序/非确定函数/粘性 PRAGMA）
- [ ] 红绿对拍每轮 `-count=1`；恢复后可疑红/绿已清 test cache 复核
- [ ] 对拍脚本改写过被跟踪文件时：行尾未漂（LF 仓库 CRLF 计数为 0），生产文件已 `git checkout --` 还原
- [ ] revert-fix 证据留档（命令 + 输出）
- [ ] 部署前确认防御宏处于直通形态（`sqlite3_test_control(SQLITE_TESTCTRL_ALWAYS,...)` 类运行时校验）

---

### 阶段⑥ 反思与沉淀——bug 不修测试不收

模板、11 类 bug 沉淀规则表、gotcha 10 字段模板、发布 checklist 全文见 references/reflect-templates.md。核心纪律：

1. **回归政策**："bug 报告不算修好，直到会把 bug 展现出来的新测试用例被加进测试套件。"（SQLite 原文："...not considered fixed until new test cases that would exhibit the bug have been added to either the TCL or TH3 test suites."）回归用例永久进 L0/L1，多年积累成千上万条。
2. **按 bug 类型决定留什么、留哪**：fuzzer crash → 回灌用例库随构建重放；崩溃/掉电类 → 复现脚本+机制解说以注释永久留在测试文件；系统性失败（某 N 起全挂）→ -exclude 表 + 原因注释（先查吞错点是否移位）；错误但暂不能改的行为 → gotcha 记录；发布中暴露的新问题 → checklist 增条。完整 11 类表见 references。
3. **gotcha 记录**：一句可断言的标题 + 现象（可复现示例 + 期望 vs 实际）+ 原因历史 + **为什么不改**（legacy / 体积 / 哲学 / 影响面——没有权衡说明的记录不算合格）+ 影响面与触发条件 + 绕过缓解 + 版本时间线；诚实分级用语（feature not a bug / This is a bug / misfeature / Gets ... Wrong），不把妥协伪装成特性。
4. **修复有效性自证**：red-green（阶段⑤）+ 两轮覆盖输出一致；性能改动要剖析前后对照 + 无退化声明；基准报告如实写失败与缺席，不许静默丢点。
5. **发布 checklist 人工在环**：约 200 项逐项人工核实、刻意不自动化——"需要有人站在最高层审视测试输出，不断追问 Is this really right?——有时跑 checklist 条目时发现问题，即使测试本身通过了"；发现新问题即增补新条目。
6. **静态分析预期管理**：目标定为编译零警告（-Wall -Wextra 等），但消警告的改动也要走全套测试——"为消警告而引入的 bug 比静态分析找到的还多"。
7. **复盘三问**（版本库可答）：这个故障何时、由谁注入？这个内容何时、为何加/删？从这次修复到下一次发布的路径是什么？

**Checklist（阶段⑥）**
- [ ] 复现 bug 的用例进了测试套件（否则不算修复）
- [ ] 用例过了 red-green（阶段⑤）
- [ ] 复现脚本/机制解说留档进测试文件（崩溃类）
- [ ] fuzzer 产物回灌用例库，语料 readme 记录来源
- [ ] 新 gotcha 套模板记录（含"为什么不改"）
- [ ] checklist 增补新条目（若有新问题暴露）
- [ ] 性能改动：剖析对照 + 无退化声明；基准报告如实写失败/缺席
- [ ] 引用非官方调试设施时记录当时版本号；引用测试产物带版本指纹
- [ ] 定期自查：测试代码/产品代码比例（SQLite 590:1 / 论文 600:1）；bus factor（哪块代码只有一个人懂）

---

## 落地对照：GitHub Actions 全量 CI（当前实际用法）

现状（takomitkm/leveldb，push/PR 触发；文档-only 提交 paths-ignore 跳过。2026-11-08 对照远端 workflow 核实，此前的三个升级建议已全部落地）：

- `build.yml` 全矩阵：ubuntu/macOS/windows × clang/gcc/msvc（互斥排布）× debug/release，每格 cmake 全量构建 + `ctest --verbose` 全量 + 三家 db_bench + install 测试；`fail-fast: false`。
- **L0 已落地**：`quick` job（ubuntu/gcc/Debug，gtest_filter 只跑快子集，约 2 分钟、timeout 10 分钟）排在全矩阵前；`win-quick` job（windows/msvc/Debug，只跑 env_windows_test 的 4 个 Windows 特有回归）与 quick 并行——Windows 专属破坏约 3 分钟出信号，不拖全矩阵。
- `fuzz.yml`：ubuntu+windows 两平台，Ninja Release，public-API fuzz 150 runs + recovery fuzz 50 runs，`timeout-minutes: 30`；**seed = `github.run_number`**（每次 push 探新输入，seed 打进日志和 artifact 保可复现）。
- **L6 回归兜底已落地**：`fuzz/regression_seeds.txt` 台账——历史 crash 的 (harness, seed) 每次先逐行重放，修掉的 crash 不许复发；fuzz 失败时 crash-report artifact 带日志 + 命中 seed + 台账填写模板，转正只需一行编辑（阶段⑥"fuzz 产物回灌"的实现）。
- **失败留现场已落地**：quick job 失败传 `build/Testing/`，fuzz 失败传日志与 seed（阶段④第 0 步的 CI 版）。
- ASan 档在校机本地跑，不进 CI。

这套 CI 在分层模型里的位置：

| 分层 | 现状 |
|---|---|
| L0 改一次快层 | quick + win-quick（全矩阵前 2–3 分钟出信号） |
| L2 提交全量 | build.yml 全矩阵 |
| L3 常驻 fuzz | 无常驻；fuzz.yml 是 push 版短 fuzz（seed 轮换已做） |
| L4 构建时重放 | regression_seeds.txt 逐行重放（fuzz 侧） |
| L5 发布矩阵 | 已并入 push（个人项目"全量=发布矩阵"，可接受） |
| 本地慢档 | ASan / 双工具链在校机（MinGW 147/147 那次的做法） |

已经做对的（保留）：

- `fail-fast: false` —— 一格挂不影响别格，天然支持环境/代码失败分账
- 全 job `timeout-minutes` —— 不会挂死烧额度
- fuzz 与单测分开 workflow —— 失败来源一眼分清
- 失败 artifact + seed 进输出 —— 固定现场与复现参数不靠重跑
- regression_seeds.txt 台账 —— fuzz 发现即沉淀为永久回归（L6）

下一个值得做的（按性价比）：

1. **L1 本地档**：push 前本地 `ctest -R <核心用例>` 一轮——GHA 之外的"改一次"档，纯本地纪律，省全矩阵白等。
2. **夜间层**：全矩阵之外的慢档（soak / ASan 矩阵）挂 `schedule` cron 或 `workflow_dispatch` 手动跑，不塞进 push。
3. **防停机**：fork 的 scheduled workflow 60 天无活动自动停——低频项目定期 `workflow_dispatch` 手动唤醒一次。

GHA 机制 ↔ 分层速查：matrix = L5 配置矩阵；`schedule`（cron）= 夜间层；`workflow_dispatch` = 手动触发慢层；path 过滤 = L0 瘦身（已用）；`concurrency` + cancel-in-progress = 省额度；required check = 提交闸门；artifact = 失败现场（已用）；re-run = 重试，重试前先按阶段④定性，别拿重试当修复。

**新 workflow 必须先登记在默认分支**（source: takomitkm/magpie fork 实战，2026-12-04）：GitHub 只从**默认分支**登记 workflow——把 `gui-mend-test.yml` 推上特性分支后 push 不触发、`workflow_dispatch` 也报 "Actions has been disabled"（实为未登记）。正确顺序：① 文件先提交到默认分支（fork 的 `main`）被登记；② 之后 `workflow_dispatch` 用 `ref=<特性分支>` 跑该分支代码。另两条 fork 专坑：fork 的 Actions **默认禁用**，REST `PUT /actions/permissions {"enabled":true}` 返回成功但 dispatch 仍报 disabled——需在网页 Actions 页点一次 "I understand my workflows, go ahead and enable them"；fork 的 `main` 常是旧快照，往它上面加 workflow 提交前先 `git fetch` 对齐远端，否则 push 非快进。

### 数值/仿真域分支（与六阶段并行）

适用：跑仿真/数值计算（FDTD/EME/FEEM 类求解器、参数扫描、逆设计迭代）。判定与分账方式和行为测试不同（来源：Lumerical/Ansys 官方 QA 与收敛测试方法论）：

1. **判定 = 容差内一致**：不是 pass/fail，是"与参考的差 ≤ 容差"；容差具名显式（`wavelength_tolerance` 类，放配置不硬编码）；断言失败消息自带实测偏差值（失败即诊断，不用重跑取证）。
2. **误差归因 = 数值版失败分账**：别假设误差只有一个来源（官方点名的新手误区是默认"网格不够细"）；逐参数扫 Δσ(i)，**变平 ≠ 无误差**，只说明误差被另一个参数主导——换参数继续，产出是"哪个参数值得加精度"的资源决策（EME 算例：模数误差 <0.015% 不用加、横向网格粗档 2% 才该加）。
3. **数值版红绿**：粗档（低精度/粗网格）先跑——若它已明显偏差，证明流程能暴露误差；**快档数据只配迭代期，结论只用收敛档数据**（官方档位数字：mesh accuracy 1 典型误差 10–20%，只配优化 loop；2→3 档只差 1–2%）。优化结果必须全精度复核才算数（官方 Y-branch 流程：varFDTD 优化 → GDS 导出 → 3D FDTD 验证）。
4. **regression 首跑固化风险**：无参考时首跑自动存参考文件（`<element>_stat_refdata.mat`），官方明文首跑结果须人工验证——固化错值 = 以后每次都"对拍通过"地错下去，数值域特有的假绿通道。
5. **对拍差异是诊断信息**：仿真 vs 理论不符，先分"仿真错"还是"参考模型少算了物理"（ring resonator 的 Q 偏差官方归因=理论侧漏了损耗源）。

**Checklist（数值域）**
- [ ] 误差源清单每个参数有 Δσ 扫描安排，最贵的排最后；粗档先筛
- [ ] 结论页注明所用精度档与典型误差；快档数据不进结论
- [ ] 物理不变量（无源性/互易性/守恒律）有布尔断言且全绿
- [ ] regression 参考首跑经人工审；缺席测试（如源数据缺某字段）显式记录

> 误差归因流程、快档/收敛档纪律、首跑固化风险、对拍差异诊断、执行清单：见 `references/numerical-domain-run.md`。

### 战役级分支（多平台/多配置验证战役）

适用：跑跨 OS/FS/运行库配置矩阵的大规模验证。执行层叠加规则（来源：leveldb-validation SOP v1.2）：

1. **准备段成套动作**（开跑前，缺卡不进长测）：冻结被测对象（源码树+二进制哈希）→ 环境能力自测（"存在可执行文件≠能启动"）→ 母盘只读+**每轮新 overlay**（持久性测试禁用 `-snapshot`；`cache=unsafe` 只能当有标签反例）→ 修 harness 缺口并红绿校准**先于**长测 → 校准时长与停止条件。
2. **八态结果状态机**：每条任务必须落 NOT_RUN / PASS / FAIL_CODE / FAIL_HARNESS / BLOCKED_ENV / NEEDS_PORT / UNSUPPORTED / EXCLUDED 之一——FAIL_HARNESS（测试自身错误）是一等公民；NEEDS_PORT 不算已测；"本轮完成"允许保留 BLOCKED/UNSUPPORTED/EXCLUDED 但**公开计数**；准入未闭合的后续卡引用同一 blocker 保持 BLOCKED，收尾仍归档。
3. **截断申报**：每类故障点设预算上限（如 10000/类），达上限仍有未覆盖点时标注"截断"，**不称穷尽**——与"自然终止"（穷举完毕）是两种不同停法，结论不同。
4. **执行卫生**：只按 PID 终止测试进程（禁按名字全杀）；worker 环境指纹首行输出与记录对拍；命令与路径显式传参，不复用上轮目录；每批收尾清进程/端口/挂载。
5. **证据目录契约**：每轮 run-id 固定布局（环境指纹/命令/源码哈希/trace/oracle/results/evidence）；**失败盘与复现输入不删除**，通过盘只留可再生成输入+哈希。
6. **收尾产出 = 支持矩阵行**：每配置一行分级等级（compat-only / functional / process-crash / power-model / unsupported / blocked），不同层的 PASS 不混加；战役交付物是矩阵+公开的 BLOCKED/UNSUPPORTED/EXCLUDED 计数。

**Checklist（战役级）**
- [ ] 开跑前：结论边界书面化、被测对象与环境冻结、停止条件校准、harness 红绿修完
- [ ] 每轮：新 overlay、指纹对拍、oracle 记录先落盘、只按 PID 终止
- [ ] 每类：结果落八态之一、截断显式申报、NEEDS_PORT 不计已测
- [ ] 收尾：支持等级入矩阵、失败证据保全、母盘哈希核验、端口/挂载清零

> 准备段全卡、证据目录完整布局、保全规则、八态执行侧用法：见 `references/campaign-discipline-run.md`。

## Red Flags

- **Testing a normalized copy of the reporter's input**: the reviewer's/counterpart's bytes go into the case verbatim — never tidy spaces, quotes or backslashes; in JSON text those may be the trigger. Assert both "parses" and "value semantics correct": parseable-but-wrong is a silent error (magpie #1473 / #14676 — 38 green cases, one line of raw bytes from the reviewer broke them)


- 声称"测试通过 / 修复完成"，却没有 revert-fix 红过一次的证据
- **恢复修复后仍红/仍绿却不先清 test cache 就定性**——缓存假红/假绿会把你带进错误归因（先 `-count=1` + 清 cache 复跑）
- **对拍脚本改写源文件后不核对行尾/不还原**——内容等价但工作树脏（Windows CRLF vs 仓库 LF），后续 gofmt/CI 判据漂移
- 把环境性失败算进通过率，或反过来把代码失败归咎环境
- "覆盖率 100%，所以没 bug"——覆盖 ≠ 断言强度；gcov 轮测的是测试套件不是产品
- 测试挂了直接跳过/删除测试，而不是写 -exclude 表 + 原因注释
- fuzzer 报崩就当真 bug——先查 harness 逃逸面与使用方式
- 只跑插桩轮（或只信插桩轮的输出），不做交付配置复跑比对
- 静态分析零警告当作质量证据
- 复现不稳定就凭日志直接修
- "变异测试太慢"所以不做——不做增量版（只测最近改动块）
- 把慢层测试塞进"改一次"的循环里——反馈回路拉满，最后谁都不跑了

## Rationalization 表

| 借口 | 现实 |
|---|---|
| 太忙了，直接提交吧 | 提交闸门的意义就是把"没测"公开化；跳过的代价在别人的时钟里偿还 |
| 这个失败一看就是环境问题 | "一看"不算判别；换环境/补环境验证后才算，且要单独记账，不能顺手归零 |
| 新测试逻辑我肉眼验证过，不用红一次 | 没红过的测试最常见故障是永远绿（断言写反/前置没触发）；revert-fix 只要几分钟 |
| 覆盖率 100%，测试肯定有效 | 分支两个方向都走过 ≠ 分支对输出有影响；变异幸存者才暴露断言强度 |
| 循环测试跑 100 遍太久 | 日常调小 repeats，发布前全量；全套本身分钟级 |
| 根因显而易见，不用最小复现 | 凭第一眼修的"根因"大多不是根因；最小复现是根因调查的输入 |
| 这个怪癖太偏了，不用记 | 行为随版本/配置变化时，没记录的怪癖会在下个版本矩阵再咬你一口；没写"为什么不改"的记录不算合格 |
| checklist 人工过一遍太原始 | 刻意人工在环：有的问题只在人审输出时暴露，即使测试全绿 |

## Quick Reference

| 场景 | 动作 | 详细去向 |
|---|---|---|
| 改完代码 | L0 快速层（分钟级），跑前版本指纹 | 阶段①；references/run-strategy.md |
| 改持久化/资源路径 | 故障注入循环（第 N 次失败遍历 × 瞬态/持续两遍） | 阶段②；references/run-strategy.md |
| 发版/大改后度量 | gcov 两轮 meta-test + 变异测试（增量） | 阶段③；references/coverage-methods.md |
| 测试红了 | 固定现场 → 六分类 → 复现 → 最小化 → 观测 L0-L4 → 移交 | 阶段④；references/debug-failures.md；根因 → systematic-debugging |
| 修复声称完成前 | revert-fix 红一次 + 注入关/开对拍 | 阶段⑤；verification-before-completion |
| 修复之后 | 回归用例进套件 + gotcha/checklist 沉淀 | 阶段⑥；references/reflect-templates.md |
| 关键数字速查 | veryquick ≈ 30.47 万用例几分钟；TH3 全覆盖 < 5 分钟；soak 2.485 亿；变异 20,000+ 分支 × 2 变体；checklist ≈ 200 项 | references/run-strategy.md |
| GHA 全量 CI 落地 | 现状映射（L0=quick+win-quick、L2=全矩阵、L4=regression_seeds 台账；原三升级已落地，余下=本地 L1 / cron 层 / 防停机） | 本文件「落地对照」节 |
| CI 分层与防空跑 | PR/Extended/Nightly 三档 + 七条纪律（静默跳过必须报错） | `references/ci-hygiene.md` |
| 发布卫生与派生产物门禁 | 交付面变更⟹版本变更（无版本化交付的项目不适用）；失败分级/派生分支/消费者加载冒烟/一次性环境/告知通道/定时快照 | `references/release-and-ship-ci.md`（magpie plugins CI 提炼） |
| 长矩阵与事件链 | 单 job 逼近 cap→按成本分片；并行缓存 key 隔离；cap 超时且无失败＝执行形状问题；Windows 编译跑逻辑子集+原生子集；跨仓触发等 rate limit 重试；feed 三重校验保持旧值；事件链取消策略按业务语义 | `references/ci-scaling-and-event-chains.md`（magpie 主仓 CI 提炼） |
| 事故模式（真实红过的） |
| 测试基础设施（沙箱/替身/基元） | 全变量家目录沙箱（HOME/USERPROFILE/XDG/APPDATA/代理/agent 变量）+ PATH 失败替身（钥匙串与 agent CLI）+ 隔离自检即全包红 + Marker 子进程继承 + 计时文件池（macOS 首次运行税）+ DeadAddr 低端口死地址 + 门禁脚本自身的 meta-test | `references/test-infrastructure-patterns.md`（magpie testenv 提炼） | flaky 定案顺序（注入复现→修类→发 issue）；时序等状态不等时长；全量跑才红的测试间污染；守卫规则反复违反→检查右移；日志墙钟 vs 报告时间；新测试跨 OS -count | `references/incident-patterns.md`（magpie LESSONS.md 提炼，24 节） |
| PR 视觉证据与制品冒烟 | fork PR 三层安全模型（读密钥 job 不可写/可写 job 不跑 PR 码）；镜像外置冒烟（健康端点+依赖齐全+错误路径）；SOURCE_DATE_EPOCH 固定 digest | `references/ui-preview-and-smoke.md`（magpie ui-preview/docker 提炼） |
| 数值/仿真域 | 容差判定 + 误差归因 + 粗档筛/收敛档下结论 | 本文件「数值域分支」；references/numerical-domain-run.md |
| 战役级 | 准备段八卡 + 八态状态机 + 截断申报 + 支持矩阵收尾 | 本文件「战役级分支」；references/campaign-discipline-run.md |
| 外部锚点 | flaky 的证据边界 / delta debugging 与 git bisect / fuzzing 崩溃件留存 / 变异幸存者判读 / 哪些是"我们自己的口径" | `references/external-anchors.md` |

## 实战对照

magpie-community/plugins#1473 (2026-12-03): the reviewer's raw bytes from #14676 broke a case suite that was 38/38 green — the output parsed but the values were wrong, because my fixtures normalized the reporter's bytes. Four fixes were each red-green-verified by revert-fix (delete the fix -> its case fails; restore -> green); the raw bytes verify 7/7; upstream CI 43 pass / 10873 tests 0 fail. Same root as writing-tests' reviewer pre-check: **a skill only covers the author's own past mistakes; the reviewer's new shape is always off the list — what saves you is not the discipline, it is byte-for-byte alignment with the reported input.**

：librime leveldb 损坏修复（本机案例）

- 现象：小狼毫 `moran_pin.userdb` 报 Corruption，日志 100+ 条/天；源头是 2026-06-04 一次写入中断——leveldb `SetCurrentFile`（rename CURRENT）瞬时失败后，`DeleteObsoleteFiles` 用内存里已前进的 `manifest_file_number_` 把仍被 CURRENT 引用的旧 MANIFEST 删掉 → CURRENT 悬空。
- 修复：librime `LevelDb::Open()` 捕获 IsCorruption 后调 `Recover()`（leveldb RepairDB + Env 锁），+25 行；测试两个（RecoverFromCorruptedDb / SkipRecoveryWhenDbIsLocked），用 `UserDb::Require("userdb")` 组件模式（LevelDb 无 RIME_DLL 导出，测试只能走组件）。
- 验证矩阵分账：MinGW 147/147 全绿；MSVC 147/138——9 个 Opencc 失败全为**环境缺数据**，与代码失败分开统计、不计入回归；WSL 验证 recover 语义零数据丢失。三工具链矩阵（MinGW / MSVC / WSL）各回答一个问题：代码正确性 / 移植性 / 语义。
- 测试基建 gotcha：RepairDB 会把旧文件归档进 `lost/` 子目录，`DestroyDB` 不递归删除 → fixture 用 `std::filesystem::remove_all`；libstdc++ 的 ofstream 只认 `fs::path` 精确类型，`rime::path` 派生类要 `.string()`。
- red-green：故障注入测试先在"确定失败注入点"上对拍——注入关→过、注入开→红，闭环后才声称有效。
- 多编译器矩阵的第二类实证（聚合 fork 收编上游搁置的 Windows PR）：#988 把 `false` 写在 LPBOOL 参数位（MSVC 容忍、GCC 拒绝），#1214 的 `-Wno-deprecated-declarations` 是 clang/GCC 专属旗标（MSVC cl 报 D8021）——收跨工具链/第三方代码必须换编译器各编一遍；这类抓的是**代码可移植性 bug**，不是编译器自身 bug（与"插桩轮 vs 交付轮输出不一致"那条互补）。

## 相邻 skill

| skill | 分工 | 衔接方式 |
|---|---|---|
| `systematic-debugging` | 失败后的根因调查四阶段 | 阶段④只负责"定位到可稳定复现的最小失败 + 观测数据 + 已排除定性结论"，根因流程直接引用该 skill，不在此重复 |
| `verification-before-completion` | 声称完成前必须有新鲜证据 | 阶段⑤的 revert-fix 红绿验证引用该 skill 的证据纪律，不重抄 |
| `code-review-and-quality` | 合并前的多维审查 | 沉淀完成后、合并前建议走该 skill |
| `writing-tests`（同批姊妹 skill） | 测试怎么写（用例设计、断言、harness 搭建） | 本 skill 管"怎么跑、怎么度量、怎么沉淀"；写法不在此重复 |
