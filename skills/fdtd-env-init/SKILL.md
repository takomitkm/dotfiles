---
name: fdtd-env-init
description: 在当前所在的任意客户端里把 FDTD 工作环境装齐并自检——注册两个 HTTP MCP（lumerical-lab 仿真 / lumerical-knowledge-mcp 检索）、装分流 skill fdtd-job-routing、探测本机 fdtdx 与校机通路。不预设客户端、不预设脚本语言：先探测宿主（ZCode / Claude Code / Cursor / VS Code / Codex / 纯聊天界面…），再按它的配置约定动手，用宿主已有的工具完成。Use whenever the user says 初始化 FDTD 环境 / 新机器上手 / 装 lumerical 的 mcp / lumerical 工具不可用 / 换个客户端再装一遍 / 这台机器能不能跑仿真.
---

# FDTD 环境初始化（自带宿主探测）

目标状态只有三条，具体怎么做到取决于你在哪个客户端里：

1. 宿主能调 `lumerical-lab` 和 `lumerical-knowledge-mcp` 两个 MCP；
2. 分流 skill `fdtd-job-routing` 已就位（本 skill 的 `assets/` 里有副本）；
3. 本机 fdtdx 与校机通路可用（真要用仿真时才有意义）。

## 第 0 步：先探测宿主，别猜

按顺序做三件事，每件都用你**现在就能用的工具**：

1. **看自己手上有哪些工具**。如果工具列表里已经有 `lumerical_*` / `search_lumerical_docs` 之类，说明这个客户端**已经注册过**——直接跳到第 2 步验活，别重复写配置。
2. **看用户主目录里的品牌目录**：`ls ~` 或 `ls $HOME`，找 `.zcode`、`.claude`、`.cursor`、`.codeium`、`.codex`、`.config` 这类。命中的那个就是你所在客户端的配置根。多个并存时，优先看哪个目录里有**最近被修改**的配置（`ls -lt`），或者直接问用户"你现在用的是哪个客户端"。
3. **找已有的 MCP 条目当模板**：`grep -rl mcpServers ~/.<brand>` 或 `grep -rl "mcp" ~/.<brand>/*.json ~/.<brand>/*.toml`。**找到已有条目就照它的形状写**——键名（`mcpServers` vs `mcp.servers` vs `[mcp_servers.x]`）、字段（`type`/`url`/`command`）、缩进，全部模仿。这比任何"标准路径"表都可靠。

确认不了宿主（比如只有一个对话框、没有文件系统权限）→ 别硬装，把两个 URL 和验活结果交给用户，让他手工填进客户端设置。

## 第 1 步：注册两个 MCP（幂等）

要装的东西固定：

```json
{
  "lumerical-lab": { "type": "http", "url": "http://<campus-ip>:18765/mcp" },
  "lumerical-knowledge-mcp": { "type": "http", "url": "http://<campus-ip>:8901/mcp" }
}
```

规则：

- **先备份**再写（`config.json.bak-<时间戳>`），改完**回读**确认 JSON 合法。
- **只合并、不覆盖**：已有 `calc`、`context7` 之类条目一根手指都别碰。
- 已存在且完全一致 → 什么都不做，报"已存在"。
- 已存在但 url/type 不同 → 说明差异再改（可能是旧端口）。
- 幂等：重复跑应当只输出"已存在"。

## 第 2 步：验活（协议层，不是看配置文件）

配置文件写对 ≠ 服务活着。用宿主现有能力做一次 **JSON-RPC initialize 握手**，判据是返回里有 `serverInfo`：

```bash
curl -s -m 12 -X POST http://<campus-ip>:18765/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}'
```

期望（2026-11-10 实测）：

- `lumerical-lab` → `"serverInfo":{"name":"lumerical-lab","version":"1.30.0"}`，`instructions` 里写明"Lumerical v241 / 两阶段工作流"
- `lumerical-knowledge-mcp` → `"serverInfo":{"name":"lumerical-rag","version":"1.30.0"}`（**注意**：服务的 `serverInfo.name` 仍叫 lumerical-rag，客户端里注册的名字是 lumerical-knowledge-mcp，两者不是一回事，判活以 serverInfo 为准）

**更好的验活**：如果宿主已经有 `mcp__lumerical-lab__*` 工具，直接调用一个只读工具（如会话/状态类），成功即证明整条链路（网络 + 服务 + 客户端注册）都通——比 curl 更真实。没有 HTTP 工具时也可用 `python -c` / `node -e` / 任何能发 POST 的东西。

失败对照：

| 现象 | 原因 | 处置 |
|---|---|---|
| 连不上 / 超时 | 不在校园网，`<campus-ip>` 不可达；或对方服务没起 | 接校园网、或走 PC2；确认 18765/8901 在监听 |
| `HTTP 404` | url 少了 `/mcp` | 用完整 url |
| 有响应但无 `serverInfo` | 协议版本不匹配，或不是 MCP 端点 | 看响应体，核对路径 |
| 配置写好了但工具不出现 | 多数客户端**只在启动时读 MCP 配置** | 重启/重连客户端，再验活 |

## 第 3 步：装分流 skill

- 宿主支持 skill/规则目录（ZCode `~/.zcode/skills/`、Claude Code `~/.claude/skills/`、其他品牌同理）→ 把本 skill 的 `assets/fdtd-job-routing/` **整目录**拷进去；目标已存在就比对文件数，不覆盖用户改过的版本（先问）。
- 宿主只有项目级规则（如 `.cursor/rules`、`AGENTS.md`、`.github/copilot-instructions.md`）→ 把 `assets/fdtd-job-routing/SKILL.md` 的核心内容摘成一段规则写进去，并保留 references 的路径引用。
- 宿主根本没有持久化位置 → 把 `assets/fdtd-job-routing/` 拷到用户指定的目录，告诉他下次让 agent 读。

装完核对：目录里有 `SKILL.md` + `references/`（2 篇）+ `scripts/`（11 个，含 `sync_check.sh`），共 14 个文件。

### 第 3.5 步：副本一致性（必做）

本 skill 的 `assets/fdtd-job-routing/` 是分流 skill 的**拷贝**，会和活的版本漂移。装完立刻验一次：

```bash
bash ~/.zcode/skills/fdtd-job-routing/scripts/sync_check.sh
```

- `OK  两份一致（N 个文件）` → 通过。
- `!! 不一致` + 差异清单 → 内置副本落后（或新机器装到了旧版）。**先问用户**再修：
  `bash .../sync_check.sh --sync`（先 `rm -rf` 再 `cp -r`，避开 `cp -r` 嵌套成 `assets/x/x` 的老坑）。
- 这一步的意义：不做的话，别的机器跑初始化会静默装到旧版 skill，你在这台机上的改进带不过去。

## 第 4 步：环境自检（可选，但要跑仿真就必做）

用 `fdtd-job-routing/scripts/` 里的现成东西，**能跑就跑到哪步**：

- `check-school-load.sh` —— 校机三通路 + 负载判决（需要 bash + ssh）
- `smoke_test.py` —— 校机 Lumerical 小任务验链路（需要 Windows + Python + 计划任务，见 routing skill 第 4 节）
- WSL 里 `jax.devices()` —— 本机 fdtdx 是否认到 RTX 4060

宿主缺 bash / 缺 python / 不是 Windows → **跳过并明说"这一步在本宿主不可用"**，不要伪造结果。

## 汇报格式

收尾给一张表，每行都要有**证据**（不是"应该可以"）：

| 项 | 状态 | 证据 |
|---|---|---|
| lumerical-lab MCP | OK/FAIL | `serverInfo v1.30.0` 或错误原文 |
| lumerical-knowledge-mcp MCP | OK/FAIL | 同上 |
| 分流 skill | 已装/已存在/跳过 | 文件数 12 / 目标路径 |
| 本机 fdtdx | OK/未就绪 | `NVIDIA GeForce RTX 4060 Laptop GPU` |
| 校机通路 | OK/被占/不通 | `通路：本机直连，负载 1%，school-ok` |

最后一行固定提醒：**MCP 是启动时读的，新增/更新后要重连客户端**；装完的下一步一律按 `fdtd-job-routing` 的流程走（先判任务类型 → 探负载 → 配方 → 坑清单）。

## 客户端配置位置（参考，**以第 0 步现场探测为准**）

| 客户端 | MCP 配置 | skill 目录 |
|---|---|---|
| ZCode | `~/.zcode/cli/config.json` → `mcp.servers` | `~/.zcode/skills/`（或 `~/.agents/skills/`） |
| Claude Code | 项目 `.mcp.json` 或 `~/.claude.json` → `mcpServers` | `~/.claude/skills/` |
| Cursor | `~/.cursor/mcp.json` 或项目 `.cursor/mcp.json` | 项目 `.cursor/rules` |
| Windsurf | `~/.codeium/windsurf/mcp_config.json` | 项目规则 |
| VS Code (Copilot) | 项目 `.vscode/mcp.json` | 项目 `.github/copilot-instructions.md` |
| Codex CLI | `~/.codex/config.toml` → `[mcp_servers.<name>]` | 项目 `AGENTS.md` |

这张表**只用来缩小搜索范围**。写配置前一定先用第 0 步第 3 条验证真实形状——各客户端的键名和嵌套经常变，抄错位置等于没装。

## 注意

- 不要为了"看起来装好了"去伪造握手结果；连不上就写连不上。
- 两个端点都是校园网地址，在家连不通是正常状态，报清楚即可。
- `assets/fdtd-job-routing/` 是分流 skill 的快照；分流 skill 更新后要同步这份副本（覆盖前先问用户）。
