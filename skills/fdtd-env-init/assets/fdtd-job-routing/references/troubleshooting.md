# 故障排查

`check-school-load.sh` / `benchmark-refresh.sh` 出问题时的排查顺序。每条结论标注证据等级：**Confirmed**（有证据证实）/ **Likely**（合理推断，未完全证实）/ **Unknown**（无法归因）。

## 证据等级纪律

归因故障原因时必须标注证据等级。**不要把未证实的假设写成结论**。区分：

- Confirmed：有完整输出 / 复现实验 / 日志支撑；
- Likely：有部分证据指向，但缺少直接证据；
- Unknown：证据不足以归因。

## 1. 退出码 3（基准失效 / 设备变更）

**现象**：脚本报"设备变更：X 与基准记录不符"或"benchmarks.json 缺失"。

**这是预期行为，不是故障**。换设备 / 升级 / 换驱动后必触发。

**处置**：跑 `bash scripts/benchmark-refresh.sh` 重测基准，按提示更新 `assets/benchmarks.json`。

**证据等级**：Confirmed（脚本设计即如此）。

## 2. 校机三条通路都不通（退出码 2）

**现象**：`连接：三条通路都不通（试过：本机直连 102中介 校园网102中转）`。

**原因**（按可能性排序）：

| 可能原因 | 证据等级 | 排查 |
|---|---|---|
| 不在校园网 / 不在家庭局域网 | Likely | 检查本机网络位置 |
| 校机反向隧道（`guest -R 13401`）没挂 | Likely | 确认校机侧隧道进程存活 |
| 校机关机 / 休眠 / 网络断 | Likely | 从其他设备 ping 校机 |
| SSH 密钥 / 配置变了 | Likely | `ssh -v school-guest` 看握手 |

**处置**：**不要在原地重试**，按兜底顺序转本机（介质类 fdtdx / 金属色散 Meep），或先修隧道。

**已知局限**：脚本只探测 TCP 连通性 + 负载，**不检测桌面会话状态**。交互会话被注销时 `/IT` 任务起不来，脚本测不出来（见 `SKILL.md` §2 Q3）。

## 3. 本机基准跑失败 / 超时

**现象**：`benchmark-refresh.sh` 报 `MCUPS = <失败>`，或后台任务被迁移后退出码异常（如 `0x40010004`）。

**排查顺序**（逐步缩小，不要一次下结论）：

1. **先确认 GPU 可见**：`wsl.exe bash -lc 'python -c "import jax; print(jax.devices())"'` → 必须打印 `[CudaDevice(id=0)]`。只有 CPU 设备说明装成了纯 CPU 版 jax。
2. **单次跑 vs 多次跑**：先跑 `--reps 1`，再试 `--reps 3`。**单次成功、多次失败**常与运行时长 / 资源有关。
3. **降低负载**：`XLA_PYTHON_CLIENT_MEM_FRACTION` 从 0.75 往下调（如 0.5），排除显存不足。
4. **看完整输出**：不要只看退出码，`2>&1 | tail -30` 看真实错误（OOM / CUDA 错误 / 编译错误）。
5. **比对前台 / 后台**：前台跑通、后台失败，可能是执行环境差异（后台任务被迁移、资源被抢）。

**已知案例（2026-11-25）**：

- **现象**：`benchmark-refresh.sh --dry-run` 跑 `--reps 3`，前台执行超过 300s 被移到后台，后台任务退出码 `0x40010004`。
- **Confirmed**：
  - 单次基准（`--reps 1`）**可以成功**，输出 `MCUPS=759.1`、`T(det_thru)=0.2513`、`T(det_cross)=0.7178`，与基准 762 吻合；
  - 输出提取逻辑（`grep -o 'MCUPS=[0-9.]*'`）**可以正常匹配**该输出；
  - GPU 可见（`[CudaDevice(id=0)]`）。
- **Likely**：多 reps 的长时间执行在后台环境失败，与执行时长 / 后台资源有关。
- **Unknown**：退出码 `0x40010004` 的**确切原因**未证实。该值可能对应多种情况（CUDA 运行时错误、进程被终止等），**不能仅凭数值就归因于 CUDA OOM 或资源竞争**。要确认需结合完整 stderr、进程退出方式和运行时版本。

**教训**：**不要把后台超时直接判定为脚本 bug**。先按上面顺序隔离失败阶段，再归因。

## 4. 设备指纹探测失败

**现象**：`benchmark-refresh.sh` 报"本机 : <探测失败>"或"校机 : <校机不可达>"。

**本机**：

- **Confirmed**：`device_probe.sh` 的本机探测依赖 `wsl.exe`。无 WSL 或 WSL 里没装 `nvidia-smi` 时探测失败。
- **排查**：`wsl.exe bash -lc 'which nvidia-smi; nvidia-smi -L'`。

**校机**：

- **Unknown**：校机不可达时指纹探测必然失败，**这不是脚本 bug**。等校机恢复后重跑即可。
- **注意**：校机 `device_id` 里 `cpu=` 字段在不可达时是 `unknown`。如果基准里校机 `cpu` 也是空/unknown，**CPU 型号变化不会被检出**——主要靠 cores/mem/gpu/lum 四个 key。校机恢复后建议跑一次 `--school-only` 补全真实 CPU 型号。

## 5. 判据数字读不到（python 报错）

**现象**：`check-school-load.sh` 报"找不到 python"或 `read_bench` 返回空。

**原因**：

- **Confirmed**：脚本用 python 解析 `benchmarks.json`。无 python 时无法读取。
- **Confirmed**：python 不认 MSYS 路径（`/c/Users/...`）。脚本已用 `cygpath -w` 或手动转换处理；若仍报错，检查 `BENCH_WIN` 转换逻辑。

**处置**：`PYTHON_BIN` 环境变量指定 python 路径；或确认 `cygpath` 可用。

## 6. 负载探测误判

**现象**：校机明明空闲，脚本判 `use-local`；或校机被占，脚本判 `school-ok`。

**已知局限（设计内，非 bug）**：

- `LoadPercentage` 是**瞬时整机值**，一次采样就下判决，不做多次采样取平均。负载波动大时可能误判。
- `LoadPercentage` 是整机 CPU 平均，**不区分是不是 Lumerical 占的**。脚本捞了 `fdtd|engine|mpiexec` 进程 PID，但**判决逻辑只用负载百分比，没把 PID 用进去**。
- "看到 fdtd 进程但负载很低"是**空闲会话**，不占算力——这点要靠人读输出理解，脚本本身不区分。

**处置**：对判决存疑时，手动 `ssh` 到校机 `Get-CimInstance Win32_Processor` 复测，或用 `concurrency_bench.py` 实测。

## 7. 排查总原则

1. **先定位失败阶段**，不要一次归因。
2. **独立复现**该阶段，减少参数（`--reps 1`、降内存分片）。
3. **比对前台 / 后台执行**，看是否环境差异。
4. **独立验证输出解析**（如 grep 提取逻辑）。
5. **只有证据支撑时才归因**，标注 Confirmed / Likely / Unknown。
6. **保留完整诊断输出**（stderr、退出码、日志），不要只看退出码。
