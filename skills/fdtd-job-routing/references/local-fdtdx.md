# 本机 fdtdx 环境（WSL2 + RTX 4060）

实测环境：Ubuntu 26.04 LTS on WSL2（Python 3.14.4），Windows 驱动 621.01，WSL 内 `nvidia-smi` 可见 RTX 4060 Laptop 8 GB。

## 重建步骤

```bash
# ① 26.04 的 venv 缺 ensurepip，必须先装这个包（否则 create 失败，报 ensurepip is not available）
wsl.exe -u root bash -c "apt install -y python3.14-venv"

# ② 建环境（装在 WSL 本地盘，别放 /mnt/s）
wsl.exe bash -lc 'python3 -m venv ~/venvs/fdtdx'

# ③ 装依赖（清华镜像；jax[cuda13] 自带 CUDA 运行库，不需要装 CUDA Toolkit）
wsl.exe bash -lc '. ~/venvs/fdtdx/bin/activate && \
  pip install -U pip -q -i https://pypi.tuna.tsinghua.edu.cn/simple && \
  pip install -U "jax[cuda13]" fdtdx gdstk -q -i https://pypi.tuna.tsinghua.edu.cn/simple'

# ④ 验证：必须打印 [CudaDevice(id=0)]
wsl.exe bash -lc '~/.venvs/fdtdx/bin/python -c "import jax; print(jax.devices())"'
```

装完版本（2026-11-10）：fdtdx 0.6.3、jax/jaxlib 0.12.0.1、Python 3.14.4。

## 跑基准

```bash
wsl.exe bash -lc '. ~/venvs/fdtdx/bin/activate && cd ~/fdtdx-bench && \
  XLA_PYTHON_CLIENT_MEM_FRACTION=0.75 python directional_coupler.py --reps 3 --memory'
```

输出：`grid=() steps=() compile=()s`、`run_best`、`MCUPS`、`T(det_thru)/T(det_cross)`、`peak_mem`。

### 实测结果（2026-11-10，两次独立运行）

| 项 | 值 |
|---|---|
| 网格 | 948×145×65 = 893 万格（44.5 nm 在 Si 内，107 nm 在 SiO₂） |
| 时间步 | 11578 |
| 单次求解 | **135.91 s / 135.70 s**（135.7 ± 0.15） |
| 吞吐 | **761.1 / 762.4 MCUPS** |
| JIT 编译 | 1.75 s（计入也不算事） |
| 峰值显存 | 1.23 GB（静态 344 MB） |
| 物理校验 | T_thru 0.2513、T_cross 0.7178，和 0.969 |

结果文件：WSL `~/fdtdx-bench/results/<时间戳>_nvidia_geforce_rtx_4060_laptop_gpu/results.json`（含 `env` 段：jax/jaxlib 版本、CPU 型号、设备内存）；Windows 副本 `${LOCAL_BENCH_ROOT}\local-4060-results.json`。

**出处**：脚本来自 fdtdx 仓库 `performance/directional_coupler.py`（ymahlau/fdtdx），算例对应论文 arXiv 2412.12360 的 SOI 定向耦合器（几何出自该论文 Ref.[14]），`coupler.gds` 是同仓库附件。skill 内副本 `scripts/fdtdx_coupler_bench.py` 不含 gds，用前从仓库下载。

## 资源口径

- 精度：**JAX 默认 float32**（`jax_enable_x64 = False`，实测）。要 double 得显式开 x64，GPU 上通常会慢 2 倍以上；与 Lumerical v241（默认 double）对拍时先确认两边精度口径。
- 显存 ≈140 B/格（forward-only，实测 893 万格吃 1.23 GB）→ 8 GB 卡舒适区 2–5×10⁷ 格。
- `XLA_PYTHON_CLIENT_MEM_FRACTION=0.75` 给笔记本内屏渲染留余量；OOM 就往下调。
- 多卡/多机不在本机范围（只有一张卡）；论文里 "10× vs Meep" 是 H100 的数据，别外推到 4060。
- JAX 的 CPU 后端单机多核、无跨节点 MPI；**没 GPU 就别在本机跑 fdtdx**，用 Meep 或校机。

## 常见失败

| 症状 | 原因 | 处置 |
|---|---|---|
| `virtual environment was not created successfully ... ensurepip` | 缺 `python3.14-venv` | `wsl.exe -u root bash -c "apt install -y python3.14-venv"` |
| `jax.devices()` 只有 `[CpuDevice(id=0)]` | 装成纯 CPU 版 jax | 重装 `jax[cuda13]`，确认 WSL 内 `nvidia-smi` 可见卡 |
| CUDA OOM | 网格过大 / 分数太高 | 降 `MEM_FRACTION` 或降 `--cells-per-lambda` |
| 下载卡住 | PyPI 直连慢 | 换清华镜像参数 |
