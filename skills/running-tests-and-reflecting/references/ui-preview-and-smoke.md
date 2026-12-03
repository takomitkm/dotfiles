# PR 视觉证据与外置冒烟：ui-preview 与 docker smoke（magpie 提炼）

来源：yetone/magpie 的 ui-preview.yml 与 docker.yml（2026-12-04 通读）。前者是"PR 级视觉证据"，后者是"构建产物外置冒烟"——都是 CI 里**把"感觉对不对"变成"可验证证据"**的手法。

## 一、ui-preview：PR 的真实截图 + 录制

**做什么**：改 UI 的 PR 自动截真实应用截图（跨页/需要点击的还录屏、画鼠标轨迹），贴在 PR 描述底部（`.github/ui-preview/` 下）。

**安全模型（值得抄的三层）**：

1. **fork PR 用 `pull_request_target`**（读 main 的脚本），因为 fork 的代码拿不到 secrets；
2. **读密钥的 job（record）不能写仓库**——record job 持有 DeepSeek key（低限额的环境，无审批：任何 PR 的代码都能读到它），权限只有环境变量；
3. **能写的 job（publish）绝不跑 PR 的代码**——publish 只用 detect 的产出贴 PR 描述。

两层 job 边界 = **读密钥与写仓库永远不在同一个 job**。fork PR 的代码可以跑（record job 里 build+run），但它碰不到仓库写权限、也碰不到高价值密钥。

**产物**：PR 描述固定区块里的截图/录屏，评审"看效果"不靠想象。录屏带鼠标轨迹（跨页/点击类改动才需要），单页改动只要截图。

**检测**：`detect` job 用 main 的脚本判断这次 PR 是否动了 UI（sparse-checkout 只取 `.github/ui-preview/`，`persist-credentials: false`），PR 的 diff 交给 record job 供录制脚本参照。

## 二、docker.yml：镜像级外置冒烟

**做什么**：构建镜像后跑一整套**真实冒烟**——启动 → `/v1/models` 200 → `magpie healthcheck` → bash/sh 可用（用户 NAS 面板的终端）→ node/npm/npx/uvx/uv/python 都在 PATH（Passings_z 在 X 报 "npx not found" 的教训）→ 未知模型请求 4xx 且响应体有 `.error.type`。

**五个值得抄的点**：

1. **固定 `SOURCE_DATE_EPOCH: 0`**（docker.yml 注释）：冷缓存构建给 node/npm/uv 的层重新生成 digest，用户重复下载——把镜像里所有文件/目录时间戳钳到固定 epoch（distroless 同款），digest 与构建时钟解耦。**代价**：镜像 created 日期显示 1970，改这个值会让所有层 digest 全变。
2. **native arm runner 不用 QEMU**：linux/arm64 直接上 ubuntu-24.04-arm。交叉编译省 runner 但行为差异大（privacy-filter.yml 反其道按目标兼容性选 runner——两者按成本/风险选，见 ci-scaling-and-event-chains.md）。
3. **回滚验证**：冒烟里断言"未知模型 4xx 且 error 类型在"——错误路径也要冒烟，不只 happy path。
4. **PR 只构建不推**；推送（login）只在 tag/main。
5. **缓存**：`--cache-from/to type=gha,scope=${{ matrix.platform }}`——按平台分 scope，与 go cache 的分片 key 同思路。

## 三、"视觉/感觉类验证"的通用化

测试 skill 通常不管"改完长什么样"。magpie 的做法提示一个通用模式：

| 场景 | 证据手段 |
|---|---|
| UI 改动 | PR 级截图/录屏（真实应用，固定区块，CI 自动） |
| CLI 改动 | `-v`/输出快照进 golden（既有） |
| 构建产物 | 镜像/二进制级冒烟（启动+健康端点+错误路径+依赖齐全） |
| 性能类 | allocation/内存条带（incident-patterns.md 七） |

**共同原则**：把"看起来对"变成"CI 挂着的证据"；**fork 来源的改动隔离在不可写、可读低价值密钥的 job 里**（ui-preview 三层模型）。