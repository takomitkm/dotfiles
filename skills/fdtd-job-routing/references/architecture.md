# 架构设计：设备指纹、基准数据、退出码

本文档记录 `fdtd-job-routing` 的判据体系设计。改判据逻辑前先读这里。

## 1. 为什么需要设备指纹

判据数字（`CORES`、`LOCAL_MCUPS`、`SCHOOL_MCUPS_PER_CORE`、盈亏线）来自**特定机器的实测**。换设备、升级 Lumerical、换 GPU 驱动后，这些数字会失真——旧数字会**静默给出错误判决**（不报错，只是判错）。所以判据必须绑定设备标识符，每次运行先比对，不匹配就拒绝用旧数字。

## 2. 设备指纹（device_id）格式

`device_id` 是 `key=value|key=value|...` 字符串，key 固定，值来自探测。比对时**逐 key 比对（忽略顺序）**，任一 key 变化即视为设备变更。

### 本机（`local`）

| key | 来源 | 含义 |
|---|---|---|
| `gpu` | `nvidia-smi --query-gpu=name`（WSL 内） | GPU 型号 |
| `cpu` | `/proc/cpuinfo` model name（WSL 内） | CPU 型号 |
| `cores` | `nproc`（WSL 内） | 逻辑核数 |
| `driver` | `nvidia-smi --query-gpu=driver_version` | GPU 驱动版本 |

探测函数：`scripts/device_probe.sh` → `probe_local_fingerprint()`。

### 校机（`school`）

| key | 来源 | 含义 |
|---|---|---|
| `cpu` | `Get-CimInstance Win32_Processor` | CPU 型号 |
| `cores` | `[Environment]::ProcessorCount` | vCPU 数 |
| `mem_gb` | `Win32_ComputerSystem.TotalPhysicalMemory` | 内存 GB |
| `gpu` | `Win32_VideoController`（排除 Basic Display Adapter） | GPU；无独显记 `none` |
| `lum` | `fdtd-solutions.exe` ProductVersion | Lumerical 版本号 |

探测函数：`probe_school_fingerprint()`，三条通路自动回退（本机直连 → 102 中介 → 校园网 102 中转），校机不可达时返回空字符串。

## 3. 基准文件 schema（`assets/benchmarks.json`）

判据数据的唯一来源。结构：

```json
{
  "schema_version": 1,
  "measured_at": "2026-11-10",
  "local": {
    "device_id": "gpu=...|cpu=...|cores=...|driver=...",
    "mcups": 762,
    "mcups_span": [761.1, 762.4],
    "precision": "float32",
    "source": "..."
  },
  "school": {
    "device_id": "cpu=...|cores=...|mem_gb=...|gpu=...|lum=...",
    "cores": 24,
    "mcups_per_core": 51,
    "mcups": 1220,
    "precision": "double",
    "source": "..."
  },
  "derived": {
    "breakeven_free_cores": 15,
    "local_mcups_reference": 762,
    "school_mcups_per_core": 51,
    "school_cores": 24
  }
}
```

**`derived` 字段**是脚本实际用的判据常量（`check-school-load.sh` 读 `school.cores`、`local.mcups`、`school.mcups_per_core`）。改判据就改这里，不要在脚本里写死。

`measured_at` 记录实测日期，用于判断基准新鲜度。

## 4. 退出码设计（`check-school-load.sh`）

| 退出码 | 含义 | 处置 |
|---|---|---|
| `0` | 校机可用（school-ok / tie） | 正常跑 |
| `1` | 校机被占（use-local） | 转本机 |
| `2` | 三条通路都不通 / 拿不到负载 | 按校机不可用处理 |
| `3` | 基准失效 / 设备变更 / 基准缺失 | **先跑 `benchmark-refresh.sh` 重测** |

退出码 `3` 是防静默错误判决的关键：设备不匹配时**拒绝判负载**，强制重测。

## 5. 盈亏线计算

盈亏线 ≈ **15 个空闲核**，推导：本机 762 MCUPS ÷ 校机 51 MCUPS/核 ≈ 14.9。

负载探测用整机 `LoadPercentage`，换算：`空闲核 = 24 × (100 - 负载%) / 100`。

判据（负载探测之后）：

| 空闲核 | 等效吞吐 | 结论 |
|---|---|---|
| ≥18（负载 <25%） | ≥920 MCUPS | 校机，正常跑 |
| 15–18（25–40%） | 760–920 | 校机，大算例设 `Processes=12` |
| 12–15（40–50%） | 610–760 | 打平，倾向校机 |
| ≤12（>50%） | ≤610 | 转本机 |

**已知局限**：`LoadPercentage` 是瞬时整机值，一次采样就下判决；不做多次采样取平均。校机负载波动大时可能误判。

## 6. 设计原则

- **判据与执行分离**：决策逻辑写成可消费的脚本（退出码），人只读结论。
- **数字有出处**：盈亏线来自对拍基准，不拍脑袋。
- **设备绑定**：任何判据数字都必须绑定设备标识符，否则失效。
- **拒绝静默错误**：设备变更时退出码 3，不用旧数字硬判。
