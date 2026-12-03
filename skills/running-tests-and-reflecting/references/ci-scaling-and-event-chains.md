# 大矩阵分片、步骤 cap 与事件链 CI（magpie 主仓提炼）

来源：yetone/magpie 的 test.yml / release.yml / channels.yml / notes-mirror.yml / docker-daily.yml / privacy-filter.yml（2026-12-04 经 gh contents API 通读）。与 `release-and-ship-ci.md`（plugins 仓）互补：那边是发布卫生门禁，这边是**长测试矩阵的工程化**与**跨仓/外部事件链**。

## 一、长测试矩阵的分片：同一套测试拆成小 job

magpie 的 macOS 单 job 要 **~93 分钟**（3 核 runner），Test step 超 75m cap 而**没有一个测试失败**（#6903）——等于裸奔。修法不是调 cap，是**拆**：

- macOS 四分片：`build/pkg-shards.sh` 把包分三份 + gateway 单独一份；
- race 只在 Linux 上跑一次（gateway 无 macOS-only 代码，race 套件双平台跑等于浪费 ~30 分钟 × 2）；
- Windows 整跑（包少）。

**通用化**：单 job 逼近 runner cap（无论 30m/45m/75m）时，不是调高 cap，而是把**包按成本分组拆片**，长包（gateway 这类有 t.Setenv 不能 t.Parallel 的）单独成片。拆完每片的墙钟 < cap 一半。

## 二、每分片独立构建缓存 key（并行分片的共享缓存坑）

macOS 四分片共享 setup-go 的单一 cache key，结局：**先完成的分片保存了 key，其他分片全部从冷构建**——实测同一 run 里第一个测试 1 分钟跑、第二个 10 分钟、第三个 29 分钟，第三个挂 45m cap（#6903）。修法：key 里加分片标识 `go-$RUNNER_OS-$RUNNER_ARCH-${PART:-whole}-`，每片独立 key。修复后每片 20 分钟左右。

main 上额外两层：分片先删旧 key 再保存自己的（`actions: write` 权限，`gh cache delete`），因为仓库 10GB 缓存配额与镜像构建共享。

**通用化**：并行 job 共享缓存 key = 先完成者污染后来者；**并行键要含分片标识**；缓存配额紧张时旧 key 由 CI 自己删。

## 三、步骤级 cap 的实战教训：cap 是报警器，不是护栏

test.yml 注释里的事故链（全有出处编号）：

- 某包 44 分钟**无任何输出**（无 panic 无栈，#5267）→ 加步骤 timeout 45m；
- gateway 测试 892s/4286 个用例，正常增长（10-28 的 450-600s → 重跑接近 30m 报警而**无测试挂**，#2191）→ 结论**不是加 timeout**，是**分片并行**（`go test -c` + `build/race-shards.sh` 每核一个进程排队取下一块）；
- macOS 网关 job 93 分钟超 cap（#6903）→ 分片。

原则：**cap 超时而无失败** = 测试执行形状不对（顺序跑太多、太依赖共享状态），解法是分片/并行/按包拆，不是调高 cap。反过来 cap 太松会拖累整个 run 排队——"main 的后续 push 全部排在其后，手动取消"。

## 四、Windows 原生子集模式：编译全套，跑原生子集

macOS/Linux 整跑全套，Windows 上 `go test -run '^$' ./...`（**只编译**）+ **按包跑原生子集**：

- 插件 stderr 两个端到端测试（需要 bun，缺则 skip）；
- MCP health、usage cache（USERPROFILE 隔离 + 原生 ChangeTime）、update install（真 Windows 可执行文件/句柄rename/回滚）、session moves（NTFS ChangeTime、Codex 归档）、dsh configuration、VS Code 检测、Installed apps 注册表项。

**驱动**：测试里有些用 `$HOME` 伪造家庭目录——Windows 不读 HOME（读 USERPROFILE）；有些依赖 Unix 文件模式或真实 Winsock/注册表。**全套在 Windows 上跑会假红，假绿都不安全**。解法：跨平台编译跑"逻辑子集"，原生行为（句柄、NTFS、注册表、Winsock）单独成组在真实 OS 上跑。

## 五、跨仓发布事件链：触发、重试与外部依赖降级

release.yml（tag v* 或 workflow_dispatch）只做**触发**：

- 校验版本号格式（`^[0-9][0-9A-Za-z.+-]*$`，含换行/引号会以 JSON 污染 payload）；
- `gh api .../dispatches` 触发 magpie-releases（构建/签名/公证/发布都在那边，签名密钥只在那）；
- **owner PAT 与 gh 共享 5000/hr API 限额**：v0.1.3561→3573 连续 13 个版本发版失败 "API rate limit exceeded"、没发布出任何一个。修法=`set -euo pipefail` + 循环重试**等到限额重置**，deadline 75 分钟。

通用化：跨仓/外部 API 的 workflow，三件事缺一不可——**格式校验前置**（坏输入不进重试循环）、**等待型重试**（rate limit 是时间问题，重试要能等 reset，不是 100 次快速失败）、**上限与降级**（等不到就红，而不是无限等）。

## 六、Feed 契约：外部 feed 三重校验 + 保持旧值

channels.yml 读 usemagpie.ai 的 `/api/latest?channel=stable|daily`（每小时的 cron + release 完成后 workflow_run 双触发），写 channels 分支的 stable.json/daily.json。三重校验，**任何一重不过都保持旧文件**：

1. 读不到（curl 失败）→ `::warning::` 保持旧；
2. **答错 channel**（feed 的 `.channel` 与请求 channel 不符）→ warning 保持旧（跨 channel 污染防护）；
3. **版本号非法**（`^[0-9]+\.[0-9]+\.[0-9]+$` 不匹配）→ warning 保持旧。

且**幂等**：`git diff --cached --quiet` → "no channel changed" 退出。

**通用化**：消费外部状态的 workflow，契约校验三件套——可达性、**响应自洽性**（答的是不是你问的）、**格式合法性**。任何一重失败降级为 warning 并保持旧工件，这正是"feed 不可读时保持旧文件"（channels.yml 原话：While a feed can't be read its file stays as it was）。

## 七、多系统最终一致：notes-mirror 的每小时重抄

notes-mirror.yml：release notes 一次复制后，下游（DeepSeek）拒绝时下游仓每小时重写一次（:23 cron），本仓 :53 拉取补抄——**只要本仓的 notes 还缺 `<!-- lang:zh -->` 标记且下游已补上，就再抄一次**。幂等、无 diff 不提交。

**通用化**：多系统异步传播（notes、镜像、channel 列表）不要指望一次同步成功；**重试以"终态条件"为判据**（缺标记才重抄），不是固定次数。

## 八、构建矩阵的兼容性选择（privacy-filter.yml）

pf-serve 构建矩阵：linux-amd64 选 **ubuntu-22.04（最老 glibc）**而非 latest——**目标是能跑在老系统上**；windows-amd64 在 ubuntu 上交叉编译省 macOS runner。

**通用化**：构建矩阵按**目标兼容性**选 runner，而不是默认 latest；交叉编译能省专用 runner 就省（代价：真机行为差异要被原生子集测试补，衔接第四节）。

## 九、事件链与幂等（docker.yml→docker-daily.yml）

docker.yml 发版时构建并推 `:vX` 镜像；docker-daily.yml **只读** feed 的 keepDaily 答案，把 `:daily` 重指到已构建的 `:vX`——**从不构建、从不动 latest/stable/edge**。触发链 `workflow_run`（docker.yml 完成）+ cron 双通道，`concurrency: docker-daily` + `cancel-in-progress: false`（**发布类事件链不取消**：与 test.yml 的 PR 取消策略相反——测试可以丢，发布不能丢）。

**通用化**：事件链分层（构建/发布/重指），每层幂等；**取消策略按业务语义选**：测试类可 cancel-in-progress（省额度），发布/同步类必须串行不取消。

## 十、与本 skill 的映射

| 主仓实践 | skill 既有 | 新增落点 |
|---|---|---|
| 分片 macOS 四分 | L2 全矩阵 | 分片按成本分组、长包单列（本节一） |
| 每分片独立缓存 key | 无 | 本节二 |
| 步骤 cap 与"无失败超时" | 失败定性六分类 | cap 超时且无失败＝执行形状问题（本节三） |
| Windows 原生子集 | 移植的平台语义 | 编译跑逻辑子集 + 原生行为成组（本节四） |
| 跨仓 release 触发 + rate-limit 等候重试 | 无 | 本节五 |
| feed 三重校验 + 保持旧 | release-and-ship-ci 的元数据降级 | feed 契约三件套（本节六） |
| notes 每小时重抄终态判据 | 无 | 本节七 |
| 最老 glibc runner、交叉编译 | 战役级平台矩阵 | 构建矩阵按兼容性选（本节八） |
| workflow_run 链 + 不取消发布 | GHA 速查 concurrency | 取消策略按业务语义（本节九） |

## 十一、局限

- 分片脚本（pkg-shards.sh / race-shards.sh）是 Go 仓的实现；其他语言按"按成本分组、排队取块"复刻。
- Windows 原生子集依赖真实的 Windows runner 池；纯 CI 无 Windows runner 的项目退化为交叉编译 + 逻辑子集，标注未验部分。
- 本节每条事故编号（#2191/#5267/#6903 等）出自 workflow 注释，仓库为公开仓库；未逐条回读对应 issue 原文（引的是注释里的结论）。