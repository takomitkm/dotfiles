# 校机 Lumerical v241：排障顺序与已验证细节

主机 `Win11-HV1`（Hyper-V 虚机，宿主才是 96 核 EPYC）：**24 vCPU @2.4 GHz、125 GB 内存、无独立 GPU**。装的是 Lumerical **v241（2024 R1，版本号 8.31.3633）**。

## 连接与遥控

**三条到校机（Win11-HV1）的通路，全部在本机 `~/.ssh/config` 里有别名，按顺序自动回退。** 2026-11-10 三条同时实测可用。

| # | 通路 | 别名 / 命令 | 前置条件 |
|---|---|---|---|
| ① | 本机直连 | `ssh school-guest`（= `school-guest-lan`）→ 本机 `127.0.0.1:13401` | 校机反向隧道挂到本机：`guest -R 13401` → 路由器 18022 → <lan-host-ip>:22 |
| ② | 102 中介 | `ssh school-guest-pc2` → `ProxyJump deb-h61`（<lan-proxy-ip>，Debian）→ 该校 127.0.0.1:13401 | 本机在家庭局域网：`guest -R 13401` → 路由器 18222 → <lan-proxy-ip>:22022 |
| ③ | 校园网 102 中转 | `ssh -J pc2-campus -p 13401 -i ${SCHOOL_SSH_KEY} -o IdentitiesOnly=yes <school-user>@127.0.0.1` | 本机在校园网（10.x）可达 `<campus-ip>:18322`；`pc2-campus` 只是到 102 的 shell 通路，到校机要再跳它的 13401 |

要点：

- ①② 绑定的是**不同机器**的 13401（本机 vs PC2），互不冲突，可以同时活。
- ③ 里 `pc2-campus` 只提供跳板给 102，`-p 13401` 和 `<school-user>@127.0.0.1` 是对**校机**说的（端口转发之后的语义）。
- 三条都走不通 → 校机不可用，按"转本机"处理，别在原地重试。
- `schtasks`/探测这类一次性命令在 `check-school-load.sh` 里已内置自动选路，手写脚本时照抄那张表即可。

- 桌面包装脚本：`~/Desktop/school-ssh.bat`（只走 ①，断了自动退 ②）。
- 执行命令的固定姿势（命令走 stdin，避开 cmd/ssh 引号嵌套；**对端默认 shell 是 cmd，所以必须显式调 bash**）：

```bash
ssh -T school-guest '${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s' <<'REMOTE'
...
REMOTE
```

- 传文件（stdin 直灌，**不要**在 heredoc 里写 `cat > x`，会把后续行吃掉）：

```bash
ssh -T school-guest '${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -c "cat > ${SCHOOL_WORKDIR}/fdtd-bench/x.py"' < x.py
```

- ssh 退出会回收子进程 → 长任务不能 `nohup ... &`；用本地后台 ssh 挂住，或 `/IT` 计划任务。

## 路径

| 项 | 路径 |
|---|---|
| 产品本体 | `C:\Program Files\Lumerical\v241\`（`bin/`、`api/python/`、`python-3.9.9-embed-amd64/`） |
| Launcher | `C:\Program Files\ANSYS Inc\ANSYS Optics\v241\Launcher\bin\launcher.exe`（**只有 Launcher，没有引擎**） |
| Ansys licensing client | `C:\Program Files\ANSYS Inc\v241\`（仅 `licensingclient`、`builddate.txt` 等） |
| 可用 Python | `${SCHOOL_WORKDIR}\miniconda3\envs\lumerical-lab\python.exe` |
| 既有的 lumapi 实验室 | `${SCHOOL_WORKDIR}\lumerical-lab\`（e2e_school_test.py、fdtd_smoke_test.py、mcp_server） |
| 基准工作目录 | `${SCHOOL_WORKDIR}\fdtd-bench\` |

`${SCHOOL_WORKDIR}\lumerical-lab` 里的既有测试只做到 **dry-run**（开会话 + 建对象 + 关会话），从未真正跑过仿真——所以"能开会话"不等于"能跑仿真"。

## 三个必踩的坑

### 坑 1：未命名工程 → 隐藏 "Save as" 对话框

现象：进程存在，CPU 冻结在 ~1.5 s 不再增长，bench 输出停在 setup 之后，没有报错。
定位：

```bash
powershell -NoProfile -Command 'Get-Process fdtd-solutions | Select-Object Id,CPU,MainWindowTitle'
# MainWindowTitle 会显示 "Save as ..."
```

修法：`run()` 之前 `fdtd.save(r"C:\...\job.fsp")`（绝对路径）。

### 坑 2：SSH 会话里引擎起不来

即使修好坑 1，从 SSH（非交互服务会话）起的 `-server -hide` 会话仍然跑不了：`run()` 不返回、没有引擎子进程（正常会出现 `fdtd-engine-msmpi.exe`）、`Get-CimInstance Win32_Processor` 负载≈0。
修法：一次性计划任务投到**交互桌面会话**：

```bash
powershell -NoProfile -Command "schtasks /create /tn FdtdJob /tr '${SCHOOL_WORKDIR}\fdtd-bench\run-job.bat' /sc once /st 23:59 /it /f"
powershell -NoProfile -Command "schtasks /run /tn FdtdJob"
powershell -NoProfile -Command "schtasks /delete /tn FdtdJob /f"
```

`.bat` 必须 CRLF；跑完必须删任务。批处理路线（`fdtd-solutions.exe -b -run=x.lsf`）同样受坑 1、坑 2 约束。

### 坑 3：Windows 上已无 `wmic`

`Win11 26200` 起 `wmic: command not found`。硬件/进程一律用 `Get-CimInstance` / `Get-Process`。

## 求解日志怎么读

`bench_p0.log`（与本会话同名 `.fsp` 同目录）里：

```
Simulation size in gridpoints: 81 x 88 x 106
Completed 11455 iterations, or 9.699726e-13s of Simulation Time
Overall wall time measurements in seconds: 171.951
    time to run FDTD simulation: 170.314
    FDTD solver speed on process 0: 50.8 Mnodes/s
    total FDTD solver speed on 24 processes: 1219.63 Mnodes/s
```

MCUPS = 各进程合计 Mnodes/s，可直接与 fdtdx 的 `MCUPS` 对比。

## 实测记录（2026-11-10，与 fdtdx 同域同参数）

口径：域 42×7×4 µm、970 fs、Si 条 ε=12（n=3.4641）、背景 n=1.4444、单频 TE 模式源、两端 2D X-normal 监视器、24 进程。

| 运行 | 网格 | 时间步 | 求解 / 总墙钟 | 吞吐 | T(输出端) |
|---|---|---|---|---|---|
| 自动网格（bench_lumapi.py） | 69×54×61 = 22.7 万 | 11490 | 65.5 s / 66.8 s | 39.87 M/s×24 = **957 MCUPS** | 0.793 |
| mesh override 44.5 nm（bench_lumapi2.py） | 81×88×106 = 75.6 万 | 11455 | 170.3 s / 172.0 s | 50.8 M/s×24 = **1220 MCUPS** | 0.685 |

- 自动网格那次 x 方向只给 609 nm（均质方向不细化），所以格数比 fdtdx 的 893 万小 39 倍——**别拿墙钟直接横比**，比 MCUPS。
- 结果落盘：`${SCHOOL_WORKDIR}\fdtd-bench\`（`bench.fsp` / `bench2.fsp`、`bench_p0.log` / `bench2_p0.log`、`bench*-sched-out.txt`）。
- 脚本：`scripts/lumapi_bench.py`（对应 bench2）、`scripts/coupler-lsf-bench.lsf`（纯 .lsf 版，批处理路线）。
- 这是**自建镜像基准**，不是 Lumerical 官方 benchmark；官方从未公布 v241 在 24 vCPU 上的数字。

## 精度与默认设置（2026-11-10 用 probe_defaults.py 实测）

| 项 | v241 默认值 | 备注 |
|---|---|---|
| 精度 | **double**（`bench2.fsp` 中 `useSinglePrecision = 0`；`set("use single precision")` 报属性不存在，v241 已移出脚本面） | 与 fdtdx 的 float32 不同；横比时记住校机是在双精度下更快 |
| mesh accuracy | 2.0 | 10 cells/λ 量级；'mesh type' = auto non-uniform |
| PML 层数 | **8**（PML，四面默认） | 我们的 fdtdx 基准用 12 层，横比时注意 |
| simulation time | 1e-12 | 默认 1 ps |
| auto shutoff | min 1e-5，开启 | 基准里显式关掉才跑满步数 |
| 背景材料 | `<Object defined dielectric>`（n=1.4444） | 不写死 SiO2 色散 |
| divergence checking | 开 | |
| `highPrecisionDFT`（fsp 字段） | 1（开） | DFT 监视器用高精度累积 |

## 冒烟测试（30 秒链路验证）

`scripts/smoke_test.py`：2 µm 立方 + 偶极子 + z-normal 功率监视器，`mesh accuracy=1`、100 fs。
2026-11-10 实测：`OPEN_SECONDS 3.30`、`RUN_SECONDS 4.98`、`T_mon_top 0.1009`。装完环境、升级后、或怀疑链路坏了先跑它。

## 已验证的 API 口径（v241）

- 建对象：`addfdtd(x=,y=,z=,x_span=,y_span=,z_span=)`、`addrect(name=,...)`、`addmode(..., injection_axis="x")`、`addpower(name=, monitor_type="2D X-normal", ...)`、`addmesh(...)`。
- 改属性（作用于当前选中对象）：`set("mesh accuracy",2)`、`set("simulation time",970e-15)`、`set("auto shutoff min",0)`、`set("background material","<Object defined dielectric>")` + `set("index",1.4444)`（对象同理设 `material` + `index`）。
- 网格覆盖：`set("override x mesh",1)` 且 `set("dx",44.5e-9)`（y/z 同理）。注意：即便设了，自动网格在均质方向仍可能给粗网格，最终以 `_p0.log` 的 `Simulation size in gridpoints` 为准。
- 不能改：`set("name", ...)`（报 `inactive`）→ 名字在 `addXXX(name=)` 里给。
- 单频监视器没有 `wavelength start/stop` 属性（宽带监视器才有）。
- `eval("?expr;")` 在 lumapi 里返回 `Failed to evaluate code`；取变量用 `eval("a=...;")` + `getv("a")`。
- 结果：`getresult(mon, "T")` → `{"T": array}`；`getresult("sim","mesh")` 不存在。

## License

`ANSYSLMD_LICENSE_FILE=1055@localhost`，本地 lmgrd + ansyslmd 服务。`lum_fdtd_gui`、`lumerical_solve`、`lumerical_gui` 等 feature 各 100 seat —— **不会因为并发而排队**。真正会卡的只有 CPU、内存和"交互桌面会话"。

## 排障顺序（下次直接照抄）

1. `Get-Process fdtd-solutions | Select Id,CPU,MainWindowTitle` —— 有 "Save as" 就是坑 1。
2. CPU 冻结且无 `fdtd-engine-msmpi.exe` → 坑 2，改用 `/IT` 任务。
3. 有引擎但慢 → 看 `Get-CimInstance Win32_Processor` 负载，判断是不是被人占了核。
4. 报属性错误 → 对照上面"已验证的 API 口径"。
5. 一切正常但结果怪 → 查 `_p0.log` 的 `Simulation size in gridpoints`，多半是网格和预期差很远。
