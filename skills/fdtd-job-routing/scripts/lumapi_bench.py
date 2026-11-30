# -*- coding: utf-8 -*-
"""Lumerical v241 throughput benchmark, v2: uniform 44.5 nm mesh via mesh override.

Matches the fdtdx grid (44.5 nm in Si, same domain/time) so cell-update
throughput (MCUPS) is comparable apples-to-apples.
"""
import glob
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

print("IMPORT_OK", lumapi.__file__, flush=True)
fdtd = lumapi.FDTD(hide=True)
print("VERSION", fdtd.version(), flush=True)


def sset(k, v, tag=""):
    try:
        fdtd.set(k, v)
        return True
    except Exception as e:  # noqa: BLE001
        print(f"SETFAIL {tag}{k}={v!r}: {e}", flush=True)
        return False


fdtd.switchtolayout()
fdtd.addfdtd(x=0, y=0, z=0, x_span=42e-6, y_span=7e-6, z_span=4e-6)
sset("simulation time", 970e-15, "fdtd:")
sset("auto shutoff min", 0, "fdtd:")
sset("mesh accuracy", 2, "fdtd:")
sset("background material", "<Object defined dielectric>", "fdtd:")
sset("index", 1.4444, "fdtd:")

fdtd.addrect(name="si", x=0, y=0, z=0, x_span=31e-6, y_span=1.5e-6, z_span=220e-9)
sset("material", "<Object defined dielectric>", "si:")
if not sset("index", 3.4641, "si:"):
    sset("refractive index", 3.4641, "si:")

# force uniform 44.5 nm mesh everywhere (same as fdtdx CPL=10 in Si)
fdtd.addmesh(x=0, y=0, z=0, x_span=42e-6, y_span=7e-6, z_span=4e-6)
for ax in ("x", "y", "z"):
    sset(f"override {ax} mesh", 1, "mesh:")
    sset(f"d{ax}", 44.5e-9, "mesh:")

try:
    fdtd.addmode(x=-15e-6, y=0, z=0, y_span=2e-6, z_span=2e-6, injection_axis="x")
except TypeError:
    fdtd.addmode(x=-15e-6, y=0, z=0, y_span=2e-6, z_span=2e-6)
sset("direction", "Forward", "src:")
sset("mode selection", "fundamental TE", "src:")

for nm, xx in (("mon_in", -14.9e-6), ("mon_out", 15e-6)):
    fdtd.addpower(name=nm, monitor_type="2D X-normal", x=xx, y=0, z=0, y_span=2e-6, z_span=2e-6)

PROJ = r"${SCHOOL_WORKDIR}\fdtd-bench\bench2.fsp"
fdtd.save(PROJ)
print("SAVED", PROJ, flush=True)

t0 = time.perf_counter()
fdtd.run()
run_seconds = time.perf_counter() - t0
print(f"RUN_SECONDS {run_seconds:.3f}", flush=True)

for mon in ("mon_in", "mon_out"):
    try:
        res = fdtd.getresult(mon, "T")
        print("T", mon, float(res["T"][0]), flush=True)
    except Exception as e:  # noqa: BLE001
        print("TFAIL", mon, str(e)[:150], flush=True)

print("FILES", glob.glob("*.log"), flush=True)
fdtd.close()
print("DONE", flush=True)
