# 测试事故模式库（magpie LESSONS.md 提炼）

来源：yetone/magpie 的 LESSONS.md「Concurrency and tests」「Red tests and releases」两节（2026-12-04 通读原文）。每条事故带 issue/commit 编号，出自仓库公开记录。与 `external-anchors.md`（外部口径）互补：那份是"行业怎么说"，这份是"我们踩过什么、怎么定的案"。

## 一、flaky 定案：先注入，再修类，不重跑

**核心纪律**（magpie 的 review 标准）：

- **固定红色先修**——"A test that fails on main is a bug to fix now"；"The same on main" 必须 `git fetch` 后**指名 sha**，不指名的不算。
- **注入延迟/顺序定案，不反复重跑**：TestPluginSOCKSProxy 超时 60s 被当"负载抖动"，注入复现是 60.03s 红、2.4s 绿（9a852ae9d）——真因是测试释放的端口被 netproxy 桥占用，桥拨自己。**同一复现模式用了三次**，第三次 #7871 修了 helper 本身（`testenv.DeadAddr`，死地址永远不来自测试关掉的监听器）。
- **重跑不是定案手段**：0f8e4ebc、229ce19a、9e35eef3 三个时序 flake 靠注入复现。"Green 30 of 30 locally is no answer"。
- **修类不修样**：#1794 同一条 flake 四天被"seen again"三次没人接；修法是等状态、两边留余量（"Fix the class, not the sample"），不是给那一条测试打补丁。

**定案顺序**（按 magpie 的事故链）：注入复现 → 读"用户会遇到什么"而非"重跑会怎样"（#7112 的 "quit with nothing started" 读起来像负载，实为真竞态）→ 修类（状态等待/余量/资源所有权）→ 红绿验证 → 发 issue（带输出，同 commit）。

## 二、时序测试：等状态，不等时长；两边留余量

**五起"固定等待"集体翻车**（10-14 一次 CI 三红）：`TestClaudeRunEndsAfterStructuredOutput`（固定等待）、`TestAgentGoneInTheRetryPause` 的 100ms、`TestCanceledRequestRestsNobody` 的 50ms、`TestProviderListReadsSettingsOnce` 的 2s（改成数解析次数）、`TestCursorEditorCopiedOncePerChange` 的 100ms。

**规矩**：**等状态或数次数，永不等固定时长**；余量两边留（时序测试两边留余量，10-08 起成规）。

**构造时序竞态**：注入延迟复现比"重跑到挂"快且确定（50ms sleep 复现三连红）。**但注入延迟只用于复现**——复现后修的是"等待什么状态"。

**一个反例**：TestSocketTurnBodiesFreed 的"内存泄露"查了 goroutine dump 没找到持有者，加 300ms 延迟也过——真因是 `context.WithTimeout` 被取消后 closure 留在 timer heap 里。**读堆路径找到的**，不是加延迟——时序测试的"延迟复现"有边界：涉及 GC/timer/内存语义的，要读堆路径。

## 三、测试间污染：只在全量跑红的测试

**特征**：单跑绿、全量红。红时**二分跑在它之前的测试**（`-run '^(前半段|目标)$'`），不重跑。

**三类污染源**（每类都反复出现）：

1. **进程生命周期**：测试启动的子进程活过了测试（orphan gateway.test 占 96% CPU 30 分钟；插件宿主活过它的 HOME——#6761 双跑才红）。**规矩：Whatever a test starts ends when the test does**；`t.Cleanup` 里停进程，而不是测试体末尾。
2. **共享 HOME/环境**：helper 给新 HOME 时**也得停掉旧 HOME 下还在跑的进程**（#6761 的修法：claudeHome 停宿主前后各一次）。cleanup 注册顺序：`t.TempDir`/`t.Setenv` 之前注册的先跑——helper 的等待要放这里。
3. **进程级缓存/单例**：新 XDG_CACHE_HOME 但没重置 catalog（#8705，deepseek list 残留给 m1 借了 level）——**"不知道"状态断言用真实模型名会被残留污染，用假 id（m1）就干净**；反之"不知道"的用例放最后重置。

**修复位置陷阱**：只修测试不修 helper，下一个测试再踩（#6761 当时的修法 per-test，后来才进 helper）。

## 四、子进程读取者：启动前设好，不是返回后

**两起同形事故**：shim 的读取者先跑、进程后设置字段（#6887，CI 三连红后加 50ms sleep 复现 3/3）；Claude bridge 工具在 `start` 返回后才设（#8437，加载跑着的进程读工具_use 时还没设）。**规矩：每个 goroutine 读字段，先问谁写、读者会不会先跑；启动前设完**。

## 五、GUI 测试的计数污染：页面自己发的请求

Settings 每画一次发 `GET /api/settings/https`（4623f5419），GUI 测试把 `/api/settings/` 下的一切计数写成——8 个文件红。隐藏页发 `POST /api/page-away`（80a315a70）让计数测试差 1。**规矩**：数页面请求的测试，先列出**页面自己发的**请求再下结论；只统计页面能体现的副作用（`#6781`：路由每画一次发请求，只数会填充可见行的）。

**编辑器高度变化的影响面**：往编辑器加一行会跑**所有打开该编辑器的 GUI 文件**（97 个匹配 rt-gedit），不只是点名它的文件——因为页面在矮窗口下的滚动行为变了。**规矩：改共享组件后 grep 所有引用它的测试文件**。

## 六、共享文件字节恢复：cleanup 不能走被测代码

`TestFetchPrivateEntries` 写坏 settings.json、`t.Cleanup` 里调用被测代码 `settings.Save(was)` 恢复——Save 拒绝写无法解析的文件、cleanup 丢错误，坏文件等到下一个测试才爆。**规矩：恢复用读到的字节原样写回（或给测试自己的 HOME）；cleanup 检查写回是否成功**。

## 七、断言强度：名字保证的测试要会红

**两起"假绿"**：`bbe8825c0`/`ggbdpq` 的测试**名字承诺了一条保证、旧代码上却绿**——验收标准：**为一条保证命名的测试，手工破坏让它红一次再合**（"A test named for a guarantee fails when it breaks"，10-08 起成规）。

**分配条带相对同调用小尺寸**：固定 allocs 上限在 Linux 51/Windows 130（#5123）——改成"同调用小尺寸 vs 大尺寸"对比（400 vs 4 模型，#6937 仍是"手工破坏缓存后红"）。

## 八、新路由/新字段：跑守卫测试，不只跑自己的

加新路由只跑 `cli -run ContextCap` → parity 测试（列举所有路由）和 GUI keep 测试（列举所有字段）在 main 上红了 **#6102/#6103**。**规矩**：新路由/字段改动跑整个包 + **grep 守卫测试里的 parity map**；新增文件要跑**扫描整个目录的守卫**（nav-timeout、i18n-keys）——它们"无浏览器也能跑"，是目录级护栏。

## 九、被取消的 run 什么都不测

10-14 十次 push 九次互相取消，#3c4b4dc97 从来没有自己的 run；main 最近 40 次 run 里 30 次被取消（12-01），最近 58 次里 49 次（10-28）。**规矩：看 main 的颜色看具体 workflow**（`gh run list -w Test`），别的 workflow 绿不代表 main 绿；tag 之前确认**带你的 commit 的 run 真的跑完过**。**发布前全量套件单跑一次**（"One full suite runs on a machine at a time"；锁要能超时——node --test 无超时曾把锁Hold 8h45m，#8534 给 test-ui 加 timeout+force-exit）。

## 十、分配/内存类测试：-race 单独跑一次再合

分配条带在 -race 下红（sync.Pool 在 race 下放弃 1/4，#3472/#3956）——**Test green 只证明那个 split**；test.yml 的 Race job 只在 Test 过后跑，所以一直没暴露。**规矩：断言分配/池节省的测试，合入前用 -race 跑一次**（`raceOn` 标记，10-28 起）。

## 十一、报告复现：用报告者的原字节，不是有代表的样本

- #823：拿编造的 `<tool_call>{json}` 证明 Trae 案例，报告人回来补了真实格式，之后又长两种格式。
- 截断和空响应体进测试（模型输出解析器先收几个真实失败回合）。
- **vendor 拒绝我方但服务自家客户端 → diff 每个请求头**再做 fallback（#256：四次 fallback 才发现缺 X-GitHub-Api-Version）。
- **拒绝归因先分清**：账号/模型/请求内容（"把 agent 的 system prompt 当账号故障，让 WorkBuddy 账号休息了 5 天"）——同请求第二账号验证。

## 十二、fixture 纪律：报告者的字面字节

**写测试喂入 fixture 用报告者/现场的字节原样**（不许 tidy 空格/引号/后斜杠），断言值语义。真实案例见 writing-tests 的 #1473 实战对照（同一形状在 JSON 解析器上重演过一次）。

## 十三、修复范围：fix the class，不 fix the sample

- 修一个 flake 的 helper 时**修所有同类**（死地址进 `testenv.DeadAddr` 而不是每测试绕）。
- "passed alone" 的 flake **不是没原因**（9c377231、3f4287e6 都有真因）——查 `git log` 里点名该 run/test 的 commit，可能已被别人修了（85fd35ab 与 e34e53a1 两个会话同时修了同一个 lost tail）。
- **发 issue 带输出、同 commit**（"filed 'under load' 的 27 个 issue"是反面教材）；重复标题先搜测试名（#2169/#2711/#2737 同一个测试被报三次）。
## 十四、时钟纪律：固定日期要对照代码读的所有时钟

- **3c4b4dc97**：usage 的时钟固定 2026-10-15 12:00，但 `/api/sessions/overview` 用**真实的今天**数七天——UTC+8 本地过，CI UTC-8 当"明天"全红。**规矩：持有路径读过的每一个时钟，或用 time.Now() 写 fixture；跑一遍 TZ=UTC、一遍远离时区。**
- **`time.Now() - span` 不等于 `time.Now()`**：#8606 写 5-50 分钟前的 rollout，在本地午夜后 50 分钟内一条对话跨两天被计两次，CI UTC 00:30 红。**注入午夜附近的 now 看到红再修**（fixture 挪到昨天正午）。
- **测试不 swap time.Local**：4028687b8 用 +08:00 覆盖 time.Local——所有 time.Now 读它，和上个测试遗留的 goroutine 竞态，-race 红。**把时区做成被检方自己的变量**（memoryZone），不在测试里改全局。
- **等状态，不等"ready"信号**：TestServingGatesTools 等 gateway listener 后立刻读 tool gate——listener 先就绪、gate 加载完才设。**"ready" 标志之前的断言可能未就绪；读设标志的代码，看你要断言的事在标志前还是后完成**（#6016，300ms 注入 3/3 红后改成等 gate 本身）。

## 十五、守卫测试右移：规则被反复违反时，把检查挪到工作实际运行的地方

- 新路由只跑 `cli -run X` → parity 守卫（内/cli、GUI keep）红了 #6102/#6103；**11-15 同一规则又漏了**（#6786）——之后检查**挪到工作本来就跑的地方**：internal/gui 的 `TestEveryRouteIsNamedForTheCLI`。
- 同理：agent 守卫挪到 internal/agent 的 `TestEveryAgentNamedForTheLibrary`。
- **通用化（GH 提炼）：一条规则在同一日 2-3 天内三次被违反 → 单靠 write-forget 规则不成立，把检查放进已有测试路径（门禁测试进包测试、目录扫描进目录守卫），不做独立人工纪律。**

## 十六、流式/协议字节对账：允许协议允许的东西，失败消息精确计数

- TestPassthroughResponsesBigLastEvent 字节对字节比较 2MB 流——SSE 客户端都跳过的 `: keepalive` 注释没排除，且失败消息按 raw 计数（报 17字节 实为 12 字节 keepalive + 5 字节差异）。**规矩：流式对账排除协议允许的噪音（SSE 注释行头）；失败消息定位"body 从哪字节分叉 + 两侧各有什么"。**
- keepalive 注入复现（keepHeldEvery=1ms）3/3 红验证修复。

## 十七、边界/计数类测试在 -cpu 1 跑

- #9dcec6751 约束 LIST 次数（目标 45/200 调用），多核对 39——**单核下上传撞上 prune pass 多列一次，44-68 红**。测试没错，代码确实多干活（真 bug 被测试抓到）。**规矩：约束工作计数的测试，合入前 `-count=10 -cpu 1,4` 两档跑；单核暴露的是真实调度放大。**

## 十八、日志测量与"安静不算挂"

- **墙钟 vs 报告时间的鸿沟**：#6903 内部/library 报告 297s 墙钟 2008s——testlogfile 59.7M 行 5GB（每个 agent lookup stat 整个 PATH）。**测法：`go test -c` 造二进制 + `-test.testlogfile=<file>` 按 kind/path 数行**（#898e1dbf0：stamp 一次 pass，41.5M 行、543s/211s）。**`-count=1` 关掉了这个日志**——测量档别用。
- **安静 log 不是挂**：go test 按包序输出，慢包压住后面的行，输出成 burst——705d67efc 把 44 分钟静默当挂（实为内部/library 在 step 中段才开跑）。**取消前比最后 burst 的时间和已报包的累计 seconds**；go 1.26 二进制退出后只等 5s pipe，残留子进程解释不了静默。
- **日志全量保留到红命名**：5b12407e8 用 tail 管道丢了失败名，97e0ecdaa "3736 tests in, 127 red" 不是跑完写的。**规矩：`tee` 到自己的文件，grep 不靠现场；跑完再写记录**；验证脚本先落日志再 grep（#8163 的 tail -3 失败无名跑了 3 次才发现）。

## 十九、新测试/移植测试：-count 跨可能失败的每个 OS

- #8274 的移植测试作者 Windows -count=3 绿、macOS 一跑绿——macOS -count=15 红 4/15（stand-in 背景预热覆盖了测试刚写好的 fake）。**规矩：新测试/移植测试在可能失败的每个 OS 上 -count=15（至少 10）跑一遍；fake 记录自己的入参与父进程，红时一次定位调用方。**

## 二十、只在 CI 的 OS 上红的：CI runner 上探测，开关对照

- internal/sessions 的 EBADF（#6368/#6785）只在 macOS CI 红——本机 macOS 27 不复现。**定案法：从红首现前一天的系统代码变更找嫌疑（6f3e76626 的 FSEvents WatchRoot 标志）→ CI runner（macos-14/15/latest）开-关-开-关探测：916 次 EBADF 开、0 次关。** 探测比"本地重跑至红"更确定，且一次定位变量。

## 二十一、cache key 改动看第二跑

- #6903 的分组缓存 key 第一跑"working"——第二跑 restore 命中 primary key 永不重存（key 只随 go.sum 变时，锁死在首次）→ 每跑重建所有变动。**判断 cache key 改动看第二跑的 post step 消息，不看第一跑的 save；加 save 前查 `gh api repos/OWNER/REPO/actions/cache/usage`（10GB 配额）。**

## 二十二、Windows CI 只编译测试：Windows-only 的红别处看不到

- TestCursor Windows 红三天没人看见（CI 只编译）。**规矩：Windows-only 的失败先在 Windows box 上跑包再下结论；"red the same at main" 前先读 issue（6 天没人接的 #5928 是一行修复——filed 不等于 owned，小修复谁看到谁拿）。**

## 二十三、CI 外置制品完整性（plugins dist.mjs 补充）

`dist.mjs` 给每个 tarball 记 **sha512 integrity**（npm 写法），magpie 安装时只装 integrity 匹配的 tarball；**一个版本打一次永不重打**（已装过的文件保持装过的内容；包移出仓库后仍留在 index 供已装的）。**与 release-and-ship-ci 的幂等提交合起来：派生分支 = 内容寻址 + 版本唯一 + 单写。**
`changes.mjs`（changes.json）：git log 读 package.json 版本（`-U0` diff 识别 bump commit），CHANGELOG.md 优先于 commit subject，每包最多 50 条、文本 4000 字符截断；**日期取 bump commit 的落盘日**，都没有则空——供 Plugins 页"What's new"。**这是测试/发布工程结合：** changelog 缺失时的兜底取值链是"commit subject"，不是"猜"。

## 二十四、telemetry 的披露同步

- telemetry 是**allow-list**（只发已知 id）；改发送内容要**同 commit 重推导披露面**（README 的 Privacy 节、site 文档 en/zh/ja）。**规矩：允许清单 + 披露面一起改，一处忘了就是隐私泄漏。**

## 二十五、新文件的名字先查树：git diff --stat 看删除

8fa91a852 把新测试写进已有同名列文件（`dsh_idle_test.go` 已有一个流超时测试），**整个文件被带走**；ac2340d 丢了三个测试。**规矩：push 前对"新"测试文件跑 `git diff --stat`——只该有 insertions；出现 deletions 说明你在覆盖别人写的（别的会话的）测试。**

## 二十六、读依赖源码的测试要有依赖在盘上

TestTrayMenuOpenFrameIsWails 读 Wails 源码（`go list -m` Dir）——CI 全新模块缓存没解包，main 红 25 分钟。**规矩：测试读依赖源码时，测试内 `go mod download`，或把要查的字节放 testdata。**

## 二十七、数据文件的测试跑"每行可读"，不断言行数副本

85cdb3bb7 给 contributors-aliases.txt 加一行，手跑 aliases() 而没跑全量测试——credits.test 钉死了文件的三行，cli job 此后每次 push 红。**规矩：测 checked-in 数据文件的测试跑"每行解析、无警告、无遗漏"（79d72db40），不断言行数——数据变了测试照常跑，而不是加一行红一次。**

## 二十八、脚本在 GUI 的每种模式里都跑

navpages.js 读 `#nav` 不查模式 → 面板（无 #nav）每次画页抛异常。**规矩：Settings 加载的脚本要在 window/面板/gateway 每种模式跑（`?mode=panel`）；打开页面的失败先读 `pageerror` 栈再当"超时加载"。**

## 二十九、表格行对齐：名字与控制件同行，靠基线不靠猜 padding

所有编辑器网格（`.editor`、对话框体、高级区、Connect）首布局取行基线；无文本控制件（开关、图标框）中间带一条文本线；**以文本字段开头的行按字段顶对齐**（`--field-h`）——WebKit 每次布局重排基线行，聚焦字段重排会把页面滚回自身。`form-align.test.cjs` 量每个编辑器里每个标签与其控制件的间距。**规矩：新控制件类型进 form-align.test.cjs；新编辑器加进它的清单。**

## 三十、守卫测试读代码，不断行维护的清单

old-webkit 检查每个脚本被 index.html 加载，lazy 文件靠**手工豁免清单**——headerpresets/navpages/pasteread 各自加上没进清单，main 红了一周，每个 GUI 记录的引用都挂着它。**规矩：豁免从代码推导**（读 `import("./x.js")` 调用），未 import 的文件照样红；**11-17 的正确版本**：tui_zh_named/library_named 测试直接读别的包的源文件——加标签/加 agent 的改动在**自己的 run** 里红。

## 三十一、无浏览器守卫必须进 CI

nav-timeout.test.cjs 只读测试源码、无需浏览器，**但 CI 从不跑 GUI 文件**——它 main 红了 11 天（#5425），每个新测试复制 5s 默认值，每个 push 的记录引它。**规矩：为某类错误写的守卫测试，放到每次 push 都跑的地方（test.yml 的 Linux job）；issue 上的 patch 在下一个 "seen again" 之前拿走。**

## 三十二、Playwright 的 WebKit ≠ WebKitGTK

布局/动效类改动 WebKit 过但真 Linux 应用（WebKitGTK 关合成）下崩溃（f5dd4d604，用户报冻窗）。**规矩：带动效或新浏览器 API 的 GUI 改动，真实 Linux 应用里也试。**

## 三十三、路径变量沙箱要盖代码读的所有变量

Grok App 的目录从 $XDG_DATA_HOME 读——测试沙箱设了 HOME/XDG_CONFIG/XDG_CACHE **没设 XDG_DATA**，drift 测试 ubuntu CI 红。**规矩：沙箱变量清单对照代码实际读的；测试里强切 OS 分支。**

## 三十四、两条路径比较时两边都解析链接

3bb9575dc 只解析一侧的 rtk 路径与 winget 记录比较——macOS 的 /var 是 /private/var 的链接，红在校里。**规矩：一侧走 EvalSymlinks，另一侧也要（代码里和测试的 want 里）；在临时目录是链接的机器上跑（macOS）。**

## 三十五、路径断言按文件自身编码写字面值

TestPluginImportCarryOnOffRemove 要 filepath.Join 的全反斜杠路径进 raw JSON——import 替换 `${CLAUDE_PLUGIN_ROOT}` 是按字面写的（`C:\...\acme-kit/scripts/lint.sh`），JSON 又翻倍反斜杠，**只在 Windows 红**（CI 不跑 Windows 测试故无信号）。**规矩：路径断言按代码写入用的编码写（JSON 里反斜杠翻倍），不要在单测里 join 后直接比。**

## 三十六、集合旁保留的对象要把兄弟也留着

#2278 把 dirent 清单移出 sync.Pool（"每次收集前集合已空"），**但 64KiB 读缓冲留在旁边**——集合复用、Get 在别的 P 或 -race 的 lost Put 在测试的 64KiB 窗口内造新缓冲，macOS CI 红（#5990）。**规矩：在集合旁保留某物 = 保留这个集合的所有同类物（用两个集合在测试窗口内复现，红 5/5 验证）。**

## 三十七、等 vendor 的发布步骤自带 timeout-minutes

notarytool 的 `--timeout 30m` 只限它等 Apple 的时间——**步骤级挂着 90 分钟**（v0.1.3737），占住 macOS runner，镜像 job 超时、版本没发出去。**规矩：每一步有 timeout-minutes，发布步骤按 vendor 最坏等待设上限。**

## 三十八、复现用 CI 的 Go 版本

#1184 本地 go1.27.1 复现不了——CI 跑 1.26.x，真因是 1.26.8 segfault（Docker `golang:1.26.8` + `GOTOOLCHAIN=local` 匹配 CI 才有）。**规矩：只在 CI 版本上复现的失败，本地用同版本容器复现——不是本地版本。**
