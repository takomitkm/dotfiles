# 发布与派生 CI：测试之外的工程门禁

来源：magpie-community/plugins 的四条 workflow（bumped / pr / publish / tagged，2026-12-04 通读，本地克隆在 agentwork/plugins-fork）。这些是**CI 工程门禁**——验证"改动能不能到用户手里"，与测试正确性正交，但同一个 PR 分支一起跑。

## 一、发布卫生不变量（改了发布的文件就必须升版本）

**机制**（`scripts/bumped.mjs`，PR 与 push main 都跑）：包内**发布的文件**相对 base 变了而 package.json 版本没变 → CI 红。

**为什么必须有**：一个版本只打包一次——dist 分支保留它的首个 tarball、npm 拒绝二次发布、用户更新只比版本号。于是"在已发布的版本号下挂的改动"永远到不了持有该版本的人；新建安装的人拿新号装旧代码（plugins#1131：astudio 0.2.2 的模型填充零改动发布，谁都没收到）。

边界约定（值得抄）：
- **README 不算**（dist 的 index.json 每次运行重写，README 次生）；
- **不发布的文件（测试）不算**（`files` 字段定打包面）；
- 判定按 npm 实际打包面，与"改了什么"分开记账。

**通用化**：任何"版本号=交付物身份"的系统（npm tarball、镜像 tag、APK versionCode、发布产物 hash）都应有同型门禁：**交付面文件变更 ⟹ 身份号变更**。没有发布系统则不适用（个人仓库直推可豁免，显式豁免写进 README）。

## 二、CI 失败分级：拦发布的 vs 只警告的

一次发布链路里有**元数据**和**产物**两类失败，分级要成文：

- 元数据失败（如 changes.json 构建失败）→ `::warning::`，**保留上一份后仍打包**（magpie 原话："A failure here leaves the last changes.json and still packs"）；
- 产物失败（打包/提交/push 失败）→ 红，挡住发布。

原则：**能继续降级发布的降级，不能的挡住**；每级失败用 workflow annotation 说明原因，不静默吞。每条降级的失败必须能被发现（警告计入发布 checklist 人工复核）。

## 三、派生产物分支：CI 维护的 dist 分支

magpie plugins 用 publish 模式：任何合并即对 dist 分支生效（新插件无需owner操作），npm 是并行通道（trusted publishing OIDC + 首版 NPM_TOKEN 兜底）。

值得抄的三个细节：

1. **幂等提交**：`git diff --cached --quiet` → "dist is current"，否则才 commit+push。重复运行不产生空提交。
2. **串行化**：`concurrency: publish` / `dist-branch`——两个发布并发推进会互相覆盖分支。
3. **worktree 而非 clone 一份再推**：`git worktree add -B dist $RUNNER_TEMP/dist FETCH_HEAD`，从 dist 分支当前态增量打包，天然处理"dist 落后于 main"的情形。

## 四、消费者加载门禁：仓库级"每个工件按真实消费者路径加载"

`scripts/check.mjs` 不跑业务测试，而是**以宿主（OpenCode/magpie）的加载方式逐个加载每个包**，断言返回形状：导出面是否符合 OpenCode 1.x（每个导出是插件函数）或 2.x（default `{id, setup}`）、auth 钩子是否有 provider/loader/methods；每个包给独立 scratch 目录（插件写状态不留 checkout，#1100）。

与 writing-tests 的消费者工程四相（leveldb #1387）的区别：四相是**改动争议面的针对性验证**（改构建开关时做一次）；check.mjs 是**每次 CI 全量工件的形状冒烟**——没有针对性改动也跑，因为"包能加载"是消费的前提条件。适用面：库/插件/产物被宿主动态加载的项目。

## 五、测试环境隔离：一次性环境是 CI 的义务

magpie 的测试命令是 `HOME=$(mktemp -d) bun test`，且注释写明**测试自身也拒绝真实 home**（"no real sign-in is ever read"）——纵深防御两层：CI 保证给一次性环境；测试单跑时自己也拒绝读真实数据。

成文要求：任何会写盘/读用户态的测试，CI 里必须：(a) 注入一次性目录（HOME/USERPROFILE/APPDATA/LOCALAPPDATA）；(b) 测试代码里有拒绝真实路径的显式检查（读不到就红，不降级成"用真实的试试"）。本机验证时 yetone 用 temp HOME/USERPROFILE/APPDATA/LOCALAPPDATA 四件套跑通，说明没有特殊依赖。

## 六、PR 信息通知：CI 输出的"告知"通道

`new-to-npm.sh` 在 PR 上扫"包不在 npm"，输出 `::notice`，合并**不等待**（magpie 从 dist 装，npm 首版由 owner 补）。这类 CI 输出不是测试判据，是**评审信息**：让 reviewer 知道"这次合并带来一个 npm 尚不存在的新名字"。

通用化：CI 除了红/绿，还有 annotation 通知通道（`::notice::`/`::warning::`，GHA 上渲染成检查页注释），用来传递"不影响合并但 reviewer 该知道"的状态（新依赖、新发布目标、新外部服务依赖）。规则：**告知类失败显式声明不挡合并**；被忽略的告知类输出等于没有。

## 七、定时聚合快照：scheduled aggregation

`tagged.yml` 每 30 分钟（cron `7,37 * * * *`）聚合全生态标记（所有 tag 了 magpie-plugin 的仓库）写出 tagged.json + 各 README 到 dist 分支，供 magpie 桌面端经镜像读取——**让读不到 GitHub（断网/限流）的客户端也有列表**。

与定时 fuzz/soak 的区别：那些是耐久性验证，这是**派生数据快照**——把外部状态定期收敛成稳定工件。适用面：任何客户端/发布页需要"某个外部集合的稳定视图"（插件清单、镜像目录、依赖树、安全 advisories）。同幂等提交模式（无 diff 不提交）。

## 八、CI 脚本的历史依赖

`bumped.mjs` 比较 base..head 的文件变更、`changes.mjs` 读全量 bump 日志——这些脚本**必须 `fetch-depth: 0`**（或按需 fetch 引用）。浅检出（SHA 深度 1）上跑它们不会报错，只会**静默得出错误结论**（bump 检测全体失窃）。成文要求：CI 脚本消费 git 历史（diff/log/annotate）时，workflow 必须显式 fetch 全史，仓库文档写明这一耦合。

## 九、GHA 机制速查增量

| 机制 | 用途 |
|---|---|
| `bumped.mjs` 型门禁 | 发布卫生不变量（交付面变更⟹版本变更） |
| `concurrency: <name>` | 派生分支/发布串行化，防并发覆盖 |
| `on: push: paths: [...]` | 只在输入变化时跑（publish 仅 package.json 变更触发） |
| `fetch-depth: 0` | 消费 git 历史的脚本的前提 |
| `::notice::` / `::warning::` | PR 告知通道（不挡合并但必须被发现） |
| cron 聚合 | 定时派生快照（区别于定时 fuzz/soak） |
| `git diff --cached --quiet` 模式 | 幂等提交（重跑无空提交） |

## 十、局限

- 发布卫生门禁的前提是"版本号=交付物身份"；无版本化交付的项目不适用（显式豁免，别让门禁变噪音）。
- check.mjs 型形状冒烟只验"能按约定加载"，不验行为正确性——它覆盖不了"加载失败"这一整类事故，替代不了行为测试，反之亦然。
- dist 型派生分支是管理复杂度换"合并即生效"；没有分发需求不必引入。
- 定时快照有滞后性：快照内的"最新"是 30 分钟前的，读它的客户端要容忍陈旧（magpie 正是为此走 usemagpie.ai 镜像缓存）。