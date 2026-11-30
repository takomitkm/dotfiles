# -*- coding: utf-8 -*-
"""小任务冒烟测试：2 um 立方 + 偶极子 + 功率监视器，验证 env/run/结果链路。

用途：装完环境、或怀疑链路坏了时跑一遍，30 秒内出结果。
"""
import os
import sys
import time

API = r"C:\Program Files\Lumerical\v241\api\python"
sys.path.insert(0, API)
try:
    os.add_dll_directory(API)
except AttributeError:
    pass

import lumapi  # noqa: E402

t_open0 = time.perf_counter()
f = lumapi.FDTD(hide=True)
print(f"OPEN_SECONDS {time.perf_counter() - t_open0:.2f}", flush=True)
print("VERSION", f.version(), flush=True)

f.switchtolayout()
f.addfdtd(x=0, y=0, z=0, x_span=2e-6, y_span=2e-6, z_span=2e-6)
f.set("mesh accuracy", 1)
f.set("simulation time", 100e-15)
f.set("background material", "<Object defined dielectric>")
f.set("index", 1.4444)

f.addrect(name="si", x=0, y=0, z=0, x_span=1e-6, y_span=0.5e-6, z_span=0.22e-6)
f.set("material", "<Object defined dielectric>")
f.set("index", 3.4641)

f.adddipole(x=0, y=0, z=0.3e-6)
f.addpower(name="mon_top", monitor_type="2D Z-normal", x=0, y=0, z=0.8e-6, x_span=1.5e-6, y_span=1.5e-6)

# run() 前必须 save，否则弹隐藏 Save as 对话框卡死
PROJ = r"${SCHOOL_WORKDIR}\fdtd-bench\smoke.fsp"
f.save(PROJ)
print("SAVED", PROJ, flush=True)

t0 = time.perf_counter()
f.run()
print(f"RUN_SECONDS {time.perf_counter() - t0:.2f}", flush=True)

try:
    res = f.getresult("mon_top", "T")
    print("T_mon_top", float(res["T"][0]), flush=True)
except Exception as e:  # noqa: BLE001
    print("TFAIL", str(e)[:150], flush=True)

f.close()
print("DONE", flush=True)
