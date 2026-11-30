# -*- coding: utf-8 -*-
"""Probe Lumerical v241 defaults that matter for cross-solver comparison."""
import os
import sys

API = r"C:\Program Files\Lumerical\v241\api\python"
sys.path.insert(0, API)
try:
    os.add_dll_directory(API)
except AttributeError:
    pass

import lumapi  # noqa: E402

f = lumapi.FDTD(hide=True)
print("VERSION", f.version(), flush=True)
f.switchtolayout()
f.addfdtd()

props = [
    "use single precision",
    "mesh accuracy",
    "mesh type",
    "simulation time",
    "auto shutoff min",
    "use early shutoff",
    "background material",
    "x min bc", "y min bc", "z min bc",
    "pml layers",
    "use divergence checking",
    "max coefficients",
    "tolerance",
]
for p in props:
    try:
        print(f"PROP {p!r} = {f.get(p)!r}", flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"PROPFAIL {p!r}: {str(e)[:120]}", flush=True)

# global settings that may exist
for expr, tag in (("use_single_precision", "global use_single_precision"),
                  ("courant", "global courant")):
    try:
        print(f"VAR {tag} =", f.eval(f"?{expr};"), flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"VARFAIL {tag}: {str(e)[:120]}", flush=True)

f.close()
print("DONE", flush=True)
