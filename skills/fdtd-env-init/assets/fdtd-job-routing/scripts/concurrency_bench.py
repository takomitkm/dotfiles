# -*- coding: utf-8 -*-
"""多人共用校机的并发实测：并发拉起 N 个独立 Lumerical 会话跑同一模型，报各自墙钟。

用法（在能起交互桌面会话的机器上，即校机；见 fdtd-job-routing §4 的 /IT 套路）：
    python concurrency_bench.py            # 2 个任务，默认进程数
    python concurrency_bench.py 2 12       # 2 个任务，每个 12 进程
    python concurrency_bench.py 1          # 单人基线

输出每行的 start / run_start / run_end / run_seconds，可直接对比：
    单人 24 进程        ~99 s
    两人各 24 进程       各 ~355 s（2× 超订，比串行还慢）
    两人各 12 进程       各 ~158 s

注意：processes 参数会写进用户级 resource 配置，测完请恢复
      setresource("FDTD", 1, "processes", "24")
"""
import os
import subprocess
import sys
import time

API = r"C:\Program Files\Lumerical\v241\api\python"
OUTDIR = r"${SCHOOL_WORKDIR}\fdtd-bench"


def child(tag: str, procs: str, cap: str) -> str:
    sys.path.insert(0, API)
    os.add_dll_directory(API)
    import lumapi  # noqa: E402

    t_start = time.time()
    f = lumapi.FDTD(hide=True)
    try:
        if procs:
            f.setresource("FDTD", 1, "processes", procs)
        if cap:
            f.setresource("FDTD", 1, "capacity", cap)
    except Exception as exc:  # noqa: BLE001
        print(f"{tag} RESOURCE_FAIL {str(exc)[:80]}", flush=True)

    f.switchtolayout()
    f.addfdtd(x=0, y=0, z=0, x_span=4e-6, y_span=4e-6, z_span=4e-6)
    f.set("mesh accuracy", 2)
    f.set("simulation time", 200e-15)
    f.set("background material", "<Object defined dielectric>")
    f.set("index", 1.4444)
    f.addrect(x=0, y=0, z=0, x_span=2e-6, y_span=1e-6, z_span=0.22e-6)
    f.set("material", "<Object defined dielectric>")
    f.set("index", 3.4641)
    f.adddipole(name="d1", x=0, y=0, z=0.5e-6)
    f.addpower(name="m1", monitor_type="2D Z-normal", x=0, y=0, z=1.5e-6, x_span=3e-6, y_span=3e-6)
    f.save(os.path.join(OUTDIR, f"conc_{tag}.fsp"))

    t_run0 = time.time()
    f.run()
    t_run1 = time.time()
    f.close()
    return (
        f"{tag} start={t_start:.1f} run_start={t_run0:.1f} run_end={t_run1:.1f} "
        f"end={time.time():.1f} run_seconds={t_run1 - t_run0:.2f} "
        f"total={time.time() - t_start:.2f}"
    )


def main() -> int:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 2
    procs = sys.argv[2] if len(sys.argv) > 2 else ""
    cap = sys.argv[3] if len(sys.argv) > 3 else ""

    # 没有参数时：本进程当 driver，拉 N 个子进程；有 --child 标记时自己当 worker
    if "--child" in sys.argv:
        idx = sys.argv.index("--child")
        tag = sys.argv[idx + 1]
        print(child(tag, procs, cap), flush=True)
        return 0

    t0 = time.time()
    children = []
    for i in range(n):
        tag = chr(ord("A") + i)
        cmd = [sys.executable, __file__, str(n), procs, cap, "--child", tag]
        children.append((tag, subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                               text=True, encoding="utf-8", errors="replace")))
    for tag, p in children:
        out, _ = p.communicate()
        print(f"--- {tag} ---")
        print(out.strip())
    print(f"DRIVER n={n} procs={procs or 'default'} cap={cap or 'default'} total_wall={time.time() - t0:.2f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
