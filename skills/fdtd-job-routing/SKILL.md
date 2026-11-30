---
name: fdtd-job-routing
description: 决定光子/FDTD 仿真任务跑在本机（RTX 4060 + fdtdx）还是校机（Win11-HV1 24 vCPU + Lumerical v241）——先按任务类型定归属，路由到校机的任务**每次自动探测校机负载**（不必等用户说有人在用）再分流，并给出两边的启动配方、无头运行口径和已知坑。判据数字带设备标识符，换设备自动触发重测。Use whenever the task involves running FDTD / 光子器件仿真 / 电磁仿真 / 逆设计 / 参数扫描, or names Lumerical、lumapi、fdtdx、FDTD Solutions、Tidy3D 替代, or asks 这个活在本机还是校机跑 / 校机能不能跑 / 帮我跑个仿真.
---

# FDTD 任务路由与执行

一句话规则：**同性能默认校机；校机做不了或被人占满才用本机。**

判断顺序固定：**先看任务类型（§1）→ 判定该跑校机的，再探校机负载（§2）→ 按对应配方执行（§3/§4）**。负载探测每次都做，只是排在任务类型之后——校机做不了的任务（如场强度 FOM 逆设计）根本不用探。

## 分流流程图

```
                        ┌──────────────────────────┐
                        │      仿真任务进来         │
                        └────────────┬─────────────┘
                                     ▼
              ┌────────────────────────────────────────┐
              │ Q0  这活真需要 FDTD 吗？                 │
              │  周期光栅/超表面谱 ──► RCWA             │
              │  均匀波导模式 ──────► FDE              │
              │  长弯曲波导/谐振谱 ─► EME              │
              └──────┬────────────────────────┬────────┘
                 需要 │                        │ 不需要
                     ▼                        ▼
                  （继续）          换算法（torcwa / S4 / MPB），完
                     │
                     ▼
    ┌────────────────────────────────────────────────────┐
    │ Q1  任务类型（§1，先判这个）                          │
    ├────────────────────────────────────────────────────┤
    │ 场强度 FOM 逆设计（超表面聚焦/CIS）───► 本机         │
    │ 自定义可微管线 / JAX 生态耦合 ───────► 本机         │
    │ 教学·调试脚本 ─────────────────────► 本机（可迁校机）│
    │ 交叉验证 ──────────────────────────► 本机           │
    │                                                    │
    │ 端口类逆设计 / 单次正仿 / 参数扫描 /                 │──► 校机候选
    │ 大算例(≥5×10⁷格) / 金属·色散·非线性 /               │
    │ 多物理耦合 / RCWA·EME·INTERCONNECT / 交付验证        │
    └────────────────────────┬───────────────────────────┘
                             │ 校机候选（本机支线见 §3）
                             ▼
    ┌────────────────────────────────────────────────────┐
    │ Q2  跑 check-school-load.sh（每次都跑，不等你说）     │
    ├────────────────────────────────────────────────────┤
    │ exit 3  基准失效/设备变更 ─────► 先跑 benchmark-refresh.sh 重测 │
    │ exit 2  探测失败 ─────────────► 校机不可用          │
    │ ≤12 空闲核(负载>50%) ─────────► 转本机              │
    │ 12–15 (40–50%) ──────────────► 打平，便利性选        │
    │ 15–18 (25–40%) ──────────────► 校机 + Processes=12   │
    │ ≥18 (<25%) ──────────────────► 校机，常态跑          │
    └────────────────────────┬───────────────────────────┘
                             │ 判定：校机
                             ▼
    ┌────────────────────────────────────────────────────┐
    │ Q3  一票否决（脚本测不出来的）                        │
    │  对方注销了交互桌面会话 ──► /IT 任务起不来 → 本机     │
    │  对方正用 GUI 建模 ──────► 弹窗互相干扰 → 本机        │
    └────────────────────────┬───────────────────────────┘
                             ▼
    ┌────────────────────────────────────────────────────┐
    │ Q4  执行（§4）                                       │
    │  fdtd.save("绝对路径.fsp")   ← 少了这句必卡          │
    │  → .bat 转 CRLF → schtasks /IT 触发                 │
    │  → 轮询输出 → 收尾 /delete 任务                     │
    └────────────────────────┬───────────────────────────┘
                             ▼
    ┌────────────────────────────────────────────────────┐
    │ Q5  长任务 >30 min：开跑后复测一次负载                │
    │  掉到 <12 核 → 报告影响，由用户决定继续 or 迁本机     │
    └────────────────────────┬───────────────────────────┘
                             ▼
              交付自检：透射率量级 / 网格收敛 / 对拍先对齐材料
```

本机支线：Q1 直判本机、或 Q2/Q3 分流过来，走 §3；校机不可用时的兜底顺序是 **介质类 → 本机 fdtdx；金属/色散 → 本机 Meep**；都不行再等校机。

## 0. 判据基准（摘要）

判据数字（`CORES`、`LOCAL_MCUPS`、`SCHOOL_MCUPS_PER_CORE`、盈亏线）**不在脚本里写死**，从 `assets/benchmarks.json` 读，且**绑定设备标识符（device_id）**。

- **盈亏线 ≈ 15 个空闲核** = 本机 762 MCUPS ÷ 校机 51 MCUPS/核。
- **设备变更即失效**：换 GPU / 换机器 / 升级 Lumerical / 换驱动后，`check-school-load.sh` 会退出码 `3` 提示重测，**拒绝用旧数字静默判错**。
- 完整 schema、device_id 格式、实测数据出处见 `references/architecture.md`；权威数据在 `assets/benchmarks.json`。
- 更新基准、备份、同步副本的 SOP 见 `references/maintenance.md`。

## 1. 默认归属

### 默认校机

| 任务 | 依据 |
|---|---|
| 单次正向仿真、参数扫描、批量跑点 | 快 1.3–1.6 倍 |
| 大算例（≳5×10⁷ 格，或显存装不下） | 125 GB 内存 vs 8 GB 显存 |
| 金属、色散、非线性、各向异性材料 | fdtdx 材料面窄，无共形/亚像素网格 |
| CHARGE/HEAT/DGTD 多物理耦合 | 开源无对应物 |
| RCWA / EME / INTERCONNECT / CML Compiler | 同套件内 |
| **端口透传类逆设计**（弯曲波导、耦合器效率） | v241 lumopt 能做（shape/levelset/topology），且机器更快 |
| 论文交付、最终验证、出图 | 工业背书 |

### 默认本机

| 任务 | 依据 |
|---|---|
| **场强度 FOM 逆设计**（超表面聚焦、CIS 像元、局部场增强） | v241 的 lumopt **没有**这类 FOM（2024 R2 才加），不是快慢问题 |
| **自定义可微管线**（拓扑滤波接神经网络、自定义参数化、JAX 生态耦合） | lumopt 闭源、参数化类型固定 |
| 教学/概念验证/调试脚本 | 分钟级反馈，无需排队和 `/IT` 仪式 |
| 校机不可达（离校、维护、隧道断、桌面会话注销） | 介质类任务兜底 |
| 与 Lumerical 结果交叉验证 | 独立实现，给结论加一道保险 |

### 都不该用 FDTD 的

周期光栅/超表面谱 → RCWA（开源 torcwa/S4，CPU 秒级）；均匀波导模式 → FDE；长弯曲波导/谐振谱 → EME。这类先换算法，别比机器。

## 2. 校机负载探测（判定为"该跑校机"之后，每次执行）

**第 1 节判定为校机的任务，开跑前一律先探，不需要用户提醒"校机有人用"——直接探。** 用户 2026-11-10 明确要求：不要等他显式说有人在用。

```bash
bash ~/.zcode/skills/fdtd-job-routing/scripts/check-school-load.sh
```

输出形如：

```
校机负载: 37%  |  空闲核 ≈ 15/24  |  预估 765 MCUPS  |  vs 本机 762 → 1.00x
校机上的 fdtd/engine 进程 PID: 38280 42456
VERDICT: tie         （打平；按便利性选，倾向校机避免搬运）
```

退出码：`0` = 校机可用（school-ok / tie）、`1` = 转本机（use-local）、`2` = 探测失败（按不可用处理）、`3` = 基准失效 / 设备变更（**先跑 `benchmark-refresh.sh` 重测**）。

判据（盈亏平衡 ≈ 15 个空闲核）：

| 校机可用核 | 等效吞吐 | 结论 |
|---|---|---|
| ≥18（负载 <25%） | ≥920 MCUPS | 校机，正常跑 |
| 15–18（负载 25–40%） | 760–920 | 校机，但大算例设 `Processes=12` 让路 |
| 12–15（负载 40–50%） | 610–760 | 打平，按便利性选（倾向校机，免得搬运） |
| ≤12（负载 >50%） | ≤610 | **转本机** |

探测之外的补充判断：

- 脚本只测 CPU/进程。**桌面会话状态测不出来**：若对方注销了交互会话，`/IT` 任务起不来——这时报"校机不可用"改用本机，或先用第 4 节的探测法确认会话存在。
- 脚本看到 `fdtd-solutions` 进程但负载很低（如 38280/42456 这类常态残留）→ 那只是空闲会话，不占算力，不用当成"有人用"。
- **长任务（>30 分钟）开跑后再复测一次**：中途对方插入会拖慢，复测发现掉到 12 核以下就把结论和影响告知用户，由他决定继续还是迁本机（不要擅自中断）。
- 校机不可用时的兜底顺序：本机 fdtdx（介质类）→ 本机 Meep（金属/色散）→ 等校机。

## 3. 本机配方（fdtdx / RTX 4060）

Windows 原生跑不了 JAX-CUDA，**一律在 WSL2 Ubuntu 里跑**（26.04，Python 3.14，驱动 621.01 直通）。

```bash
wsl.exe bash -lc '. ~/venvs/fdtdx/bin/activate && cd ~/fdtdx-bench && XLA_PYTHON_CLIENT_MEM_FRACTION=0.75 python directional_coupler.py --reps 3'
```

- 环境：`~/venvs/fdtdx`（jax[cuda13] + fdtdx 0.6.3 + gdstk）。重建见 `references/local-fdtdx.md`。
- 显存预算：≈140 B/格（forward）→ 8 GB 卡舒适区 2–5×10⁷ 格；先设 `MEM_FRACTION=0.75`，OOM 再降。
- 换 Windows 上的文件走 `/mnt/s/...`，别在 `/mnt` 里建 venv（I/O 慢）。
- 小算例 JIT 编译只要 1–2 s，不必为编译开销做任何特殊处理。

## 4. 校机配方（Lumerical v241 headless）

**三条硬规则，缺一就卡死**（每个都是本会话实测踩出来的）：

1. `run()` 之前必须 `fdtd.save(绝对路径.fsp)` —— 未命名工程会弹一个**隐藏的 "Save as" 对话框**，进程 CPU 冻结、无报错、无限等待。
2. 必须在**交互桌面会话**里跑：SSH 非交互会话里 lumapi 能开会话、能改模型，但引擎子进程起不来。用一次性计划任务 `/IT` 投递。
3. `.bat` 必须 CRLF（`sed -i 's/$/\r/'`），否则 cmd 解析错位。

三步执行：

```bash
# ① 传文件（stdin 管道，别用 heredoc 里嵌 cat >）
ssh -T school-guest '${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -c "cat > ${SCHOOL_WORKDIR}/fdtd-bench/job.py"' < job.py

# ② 建任务并触发
ssh -T school-guest '${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s' <<'REMOTE'
cd ${SCHOOL_WORKDIR}/fdtd-bench && sed -i 's/$/\r/' run-job.bat
powershell -NoProfile -Command "schtasks /create /tn FdtdJob /tr '${SCHOOL_WORKDIR}\fdtd-bench\run-job.bat' /sc once /st 23:59 /it /f"
powershell -NoProfile -Command "schtasks /run /tn FdtdJob"
REMOTE

# ③ 轮询输出 + 收尾删任务
ssh -T school-guest '${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s' <<'REMOTE'
tail -c 600 ${SCHOOL_WORKDIR}/fdtd-bench/out.txt
powershell -NoProfile -Command "schtasks /delete /tn FdtdJob /f"
REMOTE
```

关键路径：

| 项 | 值 |
|---|---|
| 连接 | **三条路自动回退**（脚本已内置，顺序见下）；不要写死一条 |
| ① 本机直连 | `school-guest` → 本机 `127.0.0.1:13401`（校机反向隧道挂到本机，路由器 18022） |
| ② 102 中介 | `school-guest-pc2` → ProxyJump `deb-h61` = <lan-proxy-ip>（家庭局域网，路由器 18222） |
| ③ 校园网中转 | `ssh -J pc2-campus -p 13401 -i ${SCHOOL_SSH_KEY} <school-user>@127.0.0.1`（<campus-ip>:18322 上的 102，再跳 13401） |
| 遥控 shell | `${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s`（命令走 stdin；对端默认 shell 是 cmd，不是 bash） |
| 产品本体 | `C:\Program Files\Lumerical\v241\bin\fdtd-solutions.exe`（`ANSYS Inc\ANSYS Optics\v241` 只有 Launcher） |
| Python API | `C:\Program Files\Lumerical\v241\api\python`（加到 `sys.path` + `os.add_dll_directory`） |
| 可用 Python | `${SCHOOL_WORKDIR}\miniconda3\envs\lumerical-lab\python.exe` |
| 求解日志 | `bench_p0.log`，末尾有 `total FDTD solver speed on N processes: X Mnodes/s` |
| License | 本地服务 `1055@localhost`，各 feature 100 seat，不用抢 |

细节（属性名、验证脚本、排障顺序）见 `references/school-lumerical.md`。

## 5. 已知坑清单

| # | 坑 | 表现 | 处置 |
|---|---|---|---|
| 1 | 未保存工程跑 run() | 进程 CPU 冻结在 ~1.5 s，无日志无报错 | `fdtd.save()` 先行；用 `MainWindowTitle` 抓 "Save as ..." 确认 |
| 2 | SSH 会话跑 run() | 同上，无引擎子进程 | `/IT` 计划任务投交互桌面 |
| 3 | `wmic` 在 Win11 26200 已移除 | `wmic: command not found` | 一律用 `Get-CimInstance` |
| 4 | heredoc 里写 `cat > file` | 后续行被吃掉，文件是垃圾且命令不执行 | 传文件用独立 `ssh ... cat > f < local` |
| 5 | `.bat` 写成 LF | cmd 错位解析 | `sed -i 's/$/\r/'` |
| 6 | `nohup ... &` 在校机 | ssh 退出即回收子进程 | 长任务用本地后台 ssh 挂住，或 `/IT` 任务 |
| 7 | `set('name',...)` 改对象名 | `requested property 'name' is inactive` | 改用 `addXXX(name=...)`；查询用默认名 |
| 8 | 单频监视器设 `wavelength start/stop` | 属性不存在 | 宽带监视器才有，单频忽略即可 |
| 9 | 计划任务残留 | 占桌面、下次 `/create` 冲突 | 每次跑完 `/delete /tn` |
| 10 | 直接对比两边墙钟 | 网格差 39 倍（自动网格在均质方向只给 609 nm） | 比 MCUPS（格×步/秒），或加 mesh override 强制同网格 |
| 11 | 只认一条连接路 | 隧道断了就以为校机不可用 | 三条路自动回退（本机直连 → 102 中介 → 校园网 102 中转），见 §4 与 `check-school-load.sh` |
| 12 | 把命令当 bash 传给对端 | 对端默认 shell 是 cmd，`echo a; hostname` 会被当成一个字符串打印 | 一律 `bash.exe --login -s` + stdin heredoc |

## 6. 交付前自检

- 透射率/反射率量级合理（直波导 ≈0.7–0.9，且 T+R ≤ 1）。
- 网格收敛：细化一倍网格，关键结果变化 <几个百分点再报数。
- 两边对拍时先对齐材料色散与网格，再谈数值差异。

## 7. 磁盘卫生（每次跑完顺手看）

体积来源：`.fsp` 是工程文件（结构/材料/监视器定义/网格设置，通常几 MB）；**大头是监视器数据**——DFT 监视器存频域场，体积 ≈ 面元数 × 频点数 × 6 个场分量 × 复数；一个 3D 全场监视器加几个频点就能到 GB 级。所以建模时优先「只输出需要的场分量/降采样」，不要无脑全场。

**工作区 2026-11-10 已从校机 C 盘迁到 D 盘**（C 盘只剩 ~17 GB，D 盘空 1.5 TB）；迁移后 smoke 复跑通过（open 4.8 s / run 5.9 s / T=0.1009，与迁移前一致）。

| 位置 | 用途 | 上限 | 超了怎么办 |
|---|---|---|---|
| 校机 `${SCHOOL_WORKDIR}\fdtd-bench` | 工作区：正在跑 / 最近 10 次 | **5 GB** | 旧的连同 `_p0.log` 移到 `${SCHOOL_WORKDIR}\fdtd-archive` |
| 校机 `${SCHOOL_WORKDIR}\fdtd-archive` | 归档 | 不设限 | 按课题/日期分子目录 |
| WSL `~/fdtdx-bench` | 本机基准与结果 | 2 GB | 删 `results/` 旧目录 |
| 本机 `${LOCAL_BENCH_ROOT}` | 中转副本（脚本 + results.json） | 200 MB | 直接删，能重跑 |

```bash
bash ~/.zcode/skills/fdtd-job-routing/scripts/disk-hygiene.sh           # 只报告
bash ~/.zcode/skills/fdtd-job-routing/scripts/disk-hygiene.sh --prune   # 保留最近 10 次、归档余量、删 30 天前日志
```

## 8. 多人共用校机（同门/同学同时用同一台）

**能共用，但必须显式分核**，否则互相拖累到比排队还慢。

| 场景 | 每任务 run | 两任务总墙钟 |
|---|---|---|
| 单人独占（24 进程） | **99.1 s** | 99 s |
| 两人各 24 进程（48 ranks / 24 核，超订 2×） | **355 s** | **359 s**（比串行 198 s 还差 1.8×） |
| 两人各 12 进程（24 ranks / 24 核） | **158 s** | **163 s**（比串行更快） |

实测条件：4 µm 立方、mesh accuracy 2、200 fs、24 vCPU 校机（2026-11-10）。

要点：

- **License 不是瓶颈**：`lumerical_solve` 等 feature 各 100 seat，多人同时 checkout 不排队。
- **会话可以并存**：多个 `fdtd-solutions` 进程同时开没问题（实测同时 4 个）。
- **`capacity` 默认 1 但不拦会话级 run**：`run()` 由每个 lumapi 会话直接起自己的引擎，不走作业队列——所以不做约定时，两个人会各开 24 进程硬超订。
- **分核写法**（v241 只能走 setresource，注意是 4 个参数）：

  ```python
  fdtd.setresource("FDTD", 1, "processes", "12")   # 1 = 资源行号
  fdtd.setresource("FDTD", 1, "capacity", "1")     # 单任务并行度/队列容量
  # 查：fdtd.getresource("FDTD", 1, "processes")
  ```

  N 个人共用就设 `24 // N`。MCP 的 `lumerical_set_processes` 在 v241 上会坏（回退成 `setresource("number of parallel processes", 6)` → `Invalid solver specified`），别用它，直接用 `lumerical_eval` 发上面这句。

- **跑完恢复**：`setresource("FDTD",1,"processes","24")`，否则你的 12 进程设置会一直生效，单人跑时白白浪费一半核。
- **内存是第二个瓶颈**：125 GB 是共享的，两个大算例各自要几十 GB 时可能 OOM；开跑前看引擎日志的 `host available memory`。
- **桌面会话只有一个**：`/IT` 任务都落在同一个交互桌面，两人同时跑会互相弹窗；用 headless（`hide=True`）+ 各用各的目录，别开 GUI。
- 长任务开跑后用第 2 节的探测脚本复测：**别人插进来时你的有效核数会掉**，据此决定要不要让路。

## Agent 执行与验证规范

本节是改脚本/配置时的强制行为。**Skill 存怎么做、为什么、失败怎么办；实验记录存做过什么、得到什么、还没验证什么。** 不要把过程性自言自语、重复命令输出、单次实验数值塞进本 Skill。

### 0. 重大操作必须先经人类确认

以下操作属于**重大操作，执行前必须明确询问人类并取得确认**，不得自行判断"用户说过帮我做这件事"就等于批准：

| 操作 | 为什么需要确认 |
|---|---|
| **安装 fdtdx / 重建 WSL venv / 装依赖** | 改变本机环境，耗时且影响后续所有基准 |
| **跑本机 fdtdx 性能基准** | 分钟级 GPU 占用，影响用户当前机器使用 |
| **跑校机 Lumerical 性能基准** | 占 24 vCPU + 交互桌面，可能干扰同门/同学 |
| **本机 ↔ 校机性能对比 / 更新基准** | 上面两项的组合，且写入判据影响后续所有路由 |
| **更新 `assets/benchmarks.json`（rewrite）** | 改判据，全系统路由都依赖它 |
| **推 GitHub / 对外发布** | 外部写操作，不可撤回或缓存 |

规则：

- 问的时候**一句话点出**：要做什么、在哪台机器、预计耗时/影响、需要人类确认；
- 得到明确"可以/继续"之前，**只做只读调查和准备，不执行**；
- 审批只对当次操作有效，下次同类操作仍需重新确认；
- `--dry-run` 和只读探测不算重大操作，但探测本身若会占用校机/本机算力，也要先问。

### 1. 区分执行失败

- **不得在未检查实际输出的情况下，把后台任务超时判定为应用或脚本失败。**
- 区分：超时、进程终止、资源耗尽、运行时错误、断言失败。
- 记录真实退出码，保留完整诊断输出（stderr、日志），不要只看退出码。

### 2. 隔离失败

多阶段操作失败时：

1. 定位失败阶段；
2. 独立复现该阶段；
3. 适当降低负载参数（如 `--reps 1`、降内存分片）；
4. 比对前台 / 后台执行；
5. 独立验证输出解析（如 grep 提取逻辑）；
6. **只有证据支撑时才归因**。

**不得把未经证实的假设写成既定根因。**

### 3. 证据等级

归因故障原因时必须标注：

- **Confirmed**（有证据证实）
- **Likely**（合理推断，未完全证实）
- **Unknown**（证据不足以归因）

尤其异常退出码（如 `0x40010004`），不能仅凭数值就归因到具体原因（CUDA OOM、资源竞争等）——需结合完整 stderr、进程退出方式、运行时版本确认。

### 4. 验证要求

改脚本或配置后必须跑：

- 语法检查（`bash -n`、JSON 解析）；
- 正常路径与失败退出码（设备匹配、设备变更、基准缺失）；
- dry-run 行为（不写文件）；
- 同步目标复检。

### 5. 基于证据的完成声明

明确区分：

- **已实现**（代码落地）
- **语法已验证**
- **单测通过**
- **集成测试通过**
- **硬件实测通过**
- **未验证**

**单次隔离基准成功，不等于完整刷新流程可用。**

### 6. 同步

改完 live Skill 后：

1. 同步指定 assets；
2. 跑官方同步检查器（`sync_check.sh`）；
3. 复检独立文档副本（资料副本）；
4. 报告任何不可达目标或未完成同步。

**不得在未复检的情况下报告同步完成。**

## 附件

**脚本**：

- `scripts/check-school-load.sh` — **每次跑仿真前先跑它**：三通路自动回退探测校机负载并打印分流判决（退出码 0/1/2；`3` = 基准失效/设备变更，先跑 `benchmark-refresh.sh`）。判据数字从 `assets/benchmarks.json` 读。
- `scripts/benchmark-refresh.sh` — **设备变更后重测基准**：探测当前设备指纹 → 跑两边基准脚本 → 询问确认 → 更新 `assets/benchmarks.json`（旧值自动备份 `*.bak-*`）。`--dry-run` 只报告不写。
- `scripts/device_probe.sh` — 设备指纹探测（本机 GPU/CPU/核数/驱动 + 校机 CPU/核数/内存/GPU/Lumerical 版本），`check-school-load.sh` 与 `benchmark-refresh.sh` 共用。
- `scripts/sync_check.sh` — 校验本 skill 与 `fdtd-env-init/assets/` 里的副本是否一致（`--sync` 自动修）。
- `scripts/concurrency_bench.py` — 多人共用实测脚本（并发 N 个 lumapi 会话跑同一模型，报每个任务的墙钟；`py concurrency_bench.py 2 12`）。
- `scripts/smoke_test.py` — 小任务冒烟：2 µm 立方 + 偶极子，30 秒内验证 session/run/结果链路（实测 open 3.3 s、run 5.0 s、T=0.10）。
- `scripts/disk-hygiene.sh` — 三处落盘占用报告；`--prune` 按上限归档/清理。
- `scripts/probe_defaults.py` — 探测 Lumerical 默认设置（mesh accuracy、PML 层数、背景材料等），换版本后先跑它。
- `scripts/fdtdx_coupler_bench.py` — fdtdx 官方基准（来自 ymahlau/fdtdx `performance/`，需同目录 `coupler.gds`）。
- `scripts/lumapi_bench.py` — 本会话写的 Lumerical 对拍脚本（自动 save、计时、透射率）。
- `scripts/coupler-lsf-bench.lsf` — 纯 .lsf 版基准（批处理路线用）。
- `scripts/run-lumapi-bench.bat` — `/IT` 计划任务的 CRLF 包装模板。

**数据**：

- `assets/benchmarks.json` — **判据基准，带 device_id**：`local.mcups`、`school.cores`、`school.mcups_per_core`、盈亏线。设备变更后由 `benchmark-refresh.sh` 更新。

**参考**：

- `references/architecture.md` — 设备指纹、基准 schema、退出码设计、盈亏线推导。
- `references/maintenance.md` — 更新基准、备份、同步副本的 SOP 与校验清单。
- `references/troubleshooting.md` — 超时、GPU OOM、后台任务失败等故障排查（带 Confirmed/Likely/Unknown 证据等级）。
- `references/local-fdtdx.md` — 本机 WSL 环境重建步骤。
- `references/school-lumerical.md` — 校机排障顺序与已验证脚本细节。

## 维护约定

**改完本 skill 必须同步内置副本**，否则别的机器跑 `fdtd-env-init` 装到的是旧版：

```bash
bash ~/.zcode/skills/fdtd-job-routing/scripts/sync_check.sh          # 先看差在哪
bash ~/.zcode/skills/fdtd-job-routing/scripts/sync_check.sh --sync   # 一致化
```

副本位置：`~/.zcode/skills/fdtd-env-init/assets/fdtd-job-routing/`。

**基准文件维护**：`assets/benchmarks.json` 是判据数字的唯一来源。换设备、升级 Lumerical、换 GPU 驱动后，`check-school-load.sh` 会自动检测并退出码 `3` 提示重测——此时跑 `bash ~/.zcode/skills/fdtd-job-routing/scripts/benchmark-refresh.sh`（会先备份旧基准再更新）。同步到 `fdtd-env-init/assets` 时要一起拷 `assets/benchmarks.json`。完整 SOP 见 `references/maintenance.md`。
