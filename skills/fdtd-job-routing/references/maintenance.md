# 维护 SOP：更新基准、备份、同步副本

本文档记录改完 skill 后必须做的维护动作。改任何东西后按此流程走一遍。

## 1. 更新基准（换设备 / 升级 / 换驱动后）

**触发条件**：换 GPU、换机器、升级 Lumerical、换驱动、`check-school-load.sh` 退出码 3。

**SOP**：

```bash
bash ~/.zcode/skills/fdtd-job-routing/scripts/benchmark-refresh.sh
```

脚本做四件事：

1. 探测当前本机 + 校机设备指纹（真实标识符）；
2. 跑两边的基准脚本拿新 MCUPS；
3. **询问用户确认**后才写文件；
4. 旧基准自动备份成 `assets/benchmarks.json.bak-<时间戳>`。

**选项**：

- `--local-only` — 只重测本机（校机不可达时用）
- `--school-only` — 只重测校机
- `--dry-run` — 只探测+报告，**不备份、不写文件**

**本机基准**：脚本直接用 WSL `~/fdtdx-bench/directional_coupler.py`（那里有配套 `coupler.gds`），不跑 skill 里的 `fdtdx_coupler_bench.py` 副本（副本不含 gds）。

**校机基准**：需交互桌面会话 + `/IT` 计划任务（见 `SKILL.md` §4 和 `references/school-lumerical.md`）。`benchmark-refresh.sh` 当前只探测校机指纹并提示，校机实测的 MCUPS 需手工或 `--school-only` 完整版跑完填入。

## 2. 备份

- **更新基准前**：`benchmark-refresh.sh` 自动备份 `assets/benchmarks.json.bak-<时间戳>`，保留手动/脚本更新的前后版本。
- **手动改基准前**：先 `cp assets/benchmarks.json assets/benchmarks.json.bak-<时间戳>`，改完回读校验。
- **备份不要长期堆积**：确认基准有效后，可清理旧 `.bak-*`（用回收站，不硬删）。

## 3. 同步副本

改完 live skill（`~/.zcode/skills/fdtd-job-routing/`）后，**必须同步两处**，否则别的机器跑 `fdtd-env-init` 会装到旧版：

### 3.1 env-init 内置副本（官方检查器）

```bash
bash ~/.zcode/skills/fdtd-job-routing/scripts/sync_check.sh          # 先看差在哪
bash ~/.zcode/skills/fdtd-job-routing/scripts/sync_check.sh --sync   # 一致化
```

目标：`~/.zcode/skills/fdtd-env-init/assets/fdtd-job-routing/`。`--sync` 会先 `rm -rf` 再 `cp -r`，并清理 `__pycache__`。

### 3.2 资料副本（独立文档存档）

`S:\work\project\资料\skills\fdtd-job-routing\` 是独立保存的副本，`sync_check.sh` **不覆盖它**。手动同步改过的文件：

```bash
LIVE="$HOME/.zcode/skills/fdtd-job-routing"
COPY="S:/work/project/资料/skills/fdtd-job-routing"
# 逐个 cp 改动过的文件（新增的也要拷）
cp "$LIVE/SKILL.md" "$COPY/SKILL.md"
cp "$LIVE/assets/benchmarks.json" "$COPY/assets/benchmarks.json"   # assets 也要建
# ... 其余改动文件
```

**同步后必须复检**：`diff -rq "$LIVE" "$COPY"` 确认核心文件一致，不报"已同步"。

## 4. 校验清单（改完必跑）

| 检查 | 命令 |
|---|---|
| bash 语法 | `bash -n scripts/check-school-load.sh`、`bash -n scripts/benchmark-refresh.sh`、`bash -n scripts/device_probe.sh` |
| JSON 可解析 | `python -c "import json; json.load(open('assets/benchmarks.json'))"` |
| 设备匹配正常路径 | `bash scripts/check-school-load.sh` → 设备匹配时应退 0/1/2，**不是 3** |
| 设备变更触发 | 临时改 `device_id` 模拟 → 应退 3 + 提示重测（测完恢复） |
| 基准缺失触发 | 临时移走 `benchmarks.json` → 应退 3（测完恢复） |
| dry-run 不写文件 | `bash scripts/benchmark-refresh.sh --dry-run` → 跑后校验 `measured_at` 未变 |
| 同步复检 | `bash scripts/sync_check.sh` → `OK 两份一致` |

## 5. 维护原则

- **改判据改 `benchmarks.json`，不改脚本里的常量**（脚本里的常量是回退值，不应依赖）。
- **任何对外写操作前先备份**，改完回读校验。
- **同步必须复检**，空结果 ≠ 已同步。
- **实验数据（MCUPS 具体值）不进通用文档**，留在 `assets/benchmarks.json`；经验/规则进 references。
