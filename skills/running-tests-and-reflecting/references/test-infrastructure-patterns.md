# 测试基础设施模式：testenv（magpie core 提炼）

来源：yetone/magpie 的 internal/testenv 包（2026-12-04 经 gh contents API 通读 testenv.go/program.go/deadaddr.go 全文）。这不是"写测试"的规范，是**测试基础设施自身**的设计——一个包解决"所有测试各自隔离"的公共问题。

## 一、核心设计：跨 OS 的全变量沙箱

**只设 HOME 不够**（Windows 的 Go 从 USERPROFILE 取家；测试会碰到真实的 `~/.claude`）。`Isolate()` 一次性盖住**每个 OS 会读的家目录变量**：

```
HOME / USERPROFILE           → tmp/magpie-test-home-*
XDG_CONFIG_HOME / _DIRS      → home/.config、home/etc/xdg
XDG_CACHE_HOME / _DATA_HOME / _STATE_HOME → home/.cache、.local/share、.local/state
APPDATA / LOCALAPPDATA       → home/AppData/Roaming、Local
```

**清代理变量**（net/http 每进程只读一次路由，第一次请求时就冻结机器代理——之后测试设自己的代理读到的是机器的）。

**清 agent 变量**（agentenv.Vars + ClaudeProviders——agent CLI 的环境变量会指向用户的真实配置）。

**PATH 放失败替身**（inertTools）：系统钥匙串（security/secret-tool——用户的登录在 HOME 之外）、各 agent CLI（claude/codex/cursor-agent/qwen…）、wsl.exe 全部在 home/bin 放一个"立即失败"的替身并置于 PATH 首位。理由写得很直白：**home 隔离覆盖不到这些**——Windows 上测试列出的是真实 WSL distro 的 Codex 会话（#4177）。

**隔离后的自检**：Isolate 末尾**校验 Go 的所有家目录解析都落在沙箱里**（`os.UserHomeDir/UserConfigDir/UserCacheDir` + 每个替身工具的 LookPath），落不进去就返回错误、**一个测试都不跑**——"It runs no test when the home can't be made safe"。这是"构建失败 > 假绿"的基础设施版。

## 二、测试内的家：设 HOME 前先想 USERPROFILE

`SetHome(t, dir)` 同时设 HOME 和 USERPROFILE（Go 在 Windows 只读后者）。**规矩：测试要自己的家，用 SetHome，不用裸 HOME。**

## 三、Marker 继承：测试再启动子进程时保持沙箱

`MAGPIE_TEST_SANDBOX` 环境变量记录沙箱路径；测试再启动自己的二进制（go test 二进制被测试再跑）时**继承沙箱**（读它的 fixtures），不重新隔离。**checkChild 校验**：沙箱路径和所有 folder 变量在临时目录内——Windows 缺 TMP/TEMP 直接报错（Go 会从 USERPROFILE 取临时目录）。

## 四、NoTestLog：关 testlogfile 的成本账

internal/library 的 32.3M 行 testlog 让 go test 进程吃 426s + 6.8GB 内存，macOS CI 的 1/3 分片静默到 45 分钟 cap（#8401）。`NoTestLog()` 在包 TestMain 里把 `test.testlogfile` 置空——**代价是包不再被 go test 缓存**（如同 -count=1），收益是静默消失。给 stat 数百万路径的重包用；轻包不用。

## 五、Program：macOS 的"第一次运行"税

macOS 检查新写可执行文件（首次 exec 前 ~0.25s，单次；并发多新程序时数秒）——所有"计时 fake 回答"的测试都被拖慢。**解法**：`Program(t, path, script)` 从**预跑过的池子**取文件改名写入（已跑过的文件再改名/覆盖不再检查），用归还。**带 `#!` 校验**（写进非脚本的二进制被拒）——与 WriteProgram（包级持久 fake，不回收）分开。

## 六、DeadAddr：死地址的构造

测试里的"死地址"**不能来自"监听后释放的端口"**——内核把它交给下一个要端口的监听器（同进程或别的测试二进制），本该被拒的请求被应答（#8515 假 vendor 应答 421；#9a852ae9d 桥自拨）。**DeadAddr 的端口取在系统 ":0" 分配范围之下**（Linux 32768 起分配，取 20000-32000），先 Listen 确认空闲再 Close 返回。**不 hold 端口**：macOS 对 bound-but-never-listen 的 socket 直接丢 connect，调用方等满超时而不是被拒。

## 七、meta-test：测门禁脚本自身（plugins 的 bump/check test）

- `bumped.test.mjs`：**纯函数单测**——`unbumped(changed, versionAt, packed)` 用表驱动（版本表/打包面表）断言"改了发布的文件而版本没升→点名"、"升版/新包/删包→过"、"README/测试/包外文件→不用升"。
- `check.test.mjs`：**微型独立仓库**——mkdtemp 建一个只含 check.mjs+registry.mjs+fixture 包的假仓库，`Bun.spawnSync` 跑真实 check.mjs 断言退出码与输出。**不加载任何真实插件/凭据/网络**；`finally rmSync` 清理。
- **通用化**：CI 门禁脚本（bump 检查/形状检查/发布门禁）本身要有测试——纯函数拆出来单测，CLI 式门禁用微型仓库子进程测。门禁脚本自身的假绿和它防的假绿一样危险。

## 八、testenv 的定位

1. **包级**（TestMain 一次）：家目录、PATH 替身、代理清空。
2. **测试级**（SetHome/Program/DeadAddr）：单个测试的额外需求。
3. **子进程级**（Marker/checkChild）：测试再启动二进制时保持沙箱。
4. **度量级**（NoTestLog）：重包的 testlogfile 成本。
分层用在哪层，就用哪层的 API——不要每测试自己拼 HOME（#6761 的教训：helper 修一次，per-test 修三次）。

## 九、移植到别的语言/仓库的步骤

1. 找到本语言"Go 的所有家目录解析"等价物（Java 的 user.home、Python 的 Path.home 与 XDG、Node 的 os.homedir + os.homedir 平台差异）——**逐个变量都盖**。
2. PATH 替身按"系统凭据工具 + 各 agent CLI"列清单；替身脚本输出明确错误（不是静默失败）。
3. TestMain 里自检（所有家目录解析落在沙箱），失败即全包红。
4. 计时测试用文件池（macOS 特性；Linux/Windows 直接 WriteFile）。
5. 死地址 helper 用低端口段 + Listen 确认。
6. 门禁脚本拆纯函数给单测；CLI 式给微型仓库子进程测。