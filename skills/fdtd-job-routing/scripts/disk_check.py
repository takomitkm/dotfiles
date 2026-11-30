# -*- coding: utf-8 -*-
"""FDTD 磁盘检查 —— 双击即可运行。

无参数双击：先报告四处占用，然后可选清理。
命令行：  FDTD磁盘检查.py --prune            直接清理（不询问）
          FDTD磁盘检查.py --no-pause         跑完不等回车（脚本调用时用）

检查范围
    本机中转  S:\\tmp\\fdtdx-bench            上限 200 MB
    WSL       ~/fdtdx-bench                    上限 2 GB
    校机工作区 ${SCHOOL_WORKDIR}\fdtd-bench（经 SSH）    上限 5 GB
    校机归档  ${SCHOOL_WORKDIR}\fdtd-archive            不设限

清理动作（--prune）
    本机：删 14 天前的文件
    校机：只保留最近 10 个 .fsp（其余连同 _p0.log 移到归档区），删 30 天前的日志
"""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

LOCAL_ROOT = Path(r"${LOCAL_BENCH_ROOT}")
LOCAL_LIMIT_MB = 200

WSL_ROOT = "~/fdtdx-bench"
WSL_LIMIT_MB = 2 * 1024

SCHOOL_ROOT = "${SCHOOL_WORKDIR}/fdtd-bench"
SCHOOL_ARCHIVE = "${SCHOOL_WORKDIR}/fdtd-archive"
SCHOOL_LIMIT_MB = 5 * 1024

REMOTE_SH = "${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s"
SSH_KEY = "${SCHOOL_SSH_KEY}"

SCHOOL_PATHS = [
    ("本机直连", ["school-guest"]),
    ("102 中介", ["school-guest-pc2"]),
    ("校园网 102 中转", ["-J", "pc2-campus", "-p", "13401", "-i", SSH_KEY,
                        "-o", "IdentitiesOnly=yes", "<school-user>@127.0.0.1"]),
]


def run(cmd: list[str], stdin_text: str | None = None, timeout: int = 90) -> tuple[int, str]:
    try:
        p = subprocess.run(
            cmd,
            input=stdin_text,
            capture_output=True,
            timeout=timeout,
            encoding="utf-8",
            errors="replace",
        )
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except Exception as exc:  # noqa: BLE001
        return 1, f"[执行失败] {exc}"


def dir_size_mb(path: Path) -> float:
    total = 0
    if path.exists():
        for f in path.rglob("*"):
            if f.is_file():
                try:
                    total += f.stat().st_size
                except OSError:
                    pass
    return total / (1024 * 1024)


def school_ssh(script: str, prune: bool) -> tuple[str, str]:
    """返回 (通路名, 输出)。三条路自动回退。输出是 KEY:VALUE 行。"""
    header = (
        "ROOT=%s\nARCHIVE=%s\n" % (SCHOOL_ROOT, SCHOOL_ARCHIVE)
        + 'echo "WORK:$(du -sm $ROOT 2>/dev/null | awk \'{print $1}\')"\n'
        + 'echo "ARCH:$(du -sm $ARCHIVE 2>/dev/null | awk \'{print $1}\')"\n'
        + 'echo "FREE_MB:$(df -m /d 2>/dev/null | awk \'NR==2{print $4}\')"\n'
        + 'echo "FSP:$(ls -1 $ROOT/*.fsp 2>/dev/null | wc -l | tr -d \' \')"\n'
    )
    for label, args in SCHOOL_PATHS:
        rc, out = run(["ssh", *args, "-o", "ConnectTimeout=8", "-o", "BatchMode=yes",
                       "-T", REMOTE_SH], header + script + "\necho REMOTE_DONE\n")
        if rc == 0 and "REMOTE_DONE" in out:
            return label, out
    return "", ""


PRUNE_SCRIPT = """
mkdir -p $ARCHIVE
ls -1t $ROOT/*.fsp 2>/dev/null | tail -n +11 | while read -r f; do
  base=$(basename "$f" .fsp)
  mv -f "$f" $ARCHIVE/ 2>/dev/null
  mv -f $ROOT/${base}_p0.log $ARCHIVE/ 2>/dev/null
  echo "archived: $base"
done
find $ROOT -maxdepth 1 -type f \\( -name "*.log" -o -name "*-out.txt" \\) -mtime +30 -delete 2>/dev/null
"""


def bar(used_mb: float, limit_mb: float) -> str:
    pct = min(100.0, used_mb / limit_mb * 100) if limit_mb else 0.0
    filled = int(pct / 5)
    return f"[{'#' * filled}{'.' * (20 - filled)}] {pct:5.1f}%"


def main() -> int:
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("--prune", action="store_true", help="直接清理，不询问")
    ap.add_argument("--no-pause", action="store_true", help="结束不等回车")
    args = ap.parse_args()

    print("=" * 66)
    print(" FDTD 磁盘检查")
    print("=" * 66)

    # 本机
    local_mb = dir_size_mb(LOCAL_ROOT)
    print(f"\n[本机中转] {LOCAL_ROOT}")
    print(f"  占用 {local_mb:8.1f} MB / 上限 {LOCAL_LIMIT_MB} MB  {bar(local_mb, LOCAL_LIMIT_MB)}")

    # WSL
    rc, out = run(["wsl.exe", "bash", "-lc",
                   f"echo WSL:$(du -sm {WSL_ROOT} 2>/dev/null | cut -f1); "
                   f"echo RUNS:$(ls -1 {WSL_ROOT}/results 2>/dev/null | wc -l | tr -d ' ')"], timeout=60)
    kv = {}
    for line in out.splitlines():
        if ":" in line:
            k, v = line.strip().split(":", 1)
            if k in {"WSL", "RUNS"}:
                kv[k] = v.strip()
    wsl_mb = float(kv.get("WSL") or 0)
    print(f"\n[WSL] {WSL_ROOT}")
    print(f"  占用 {wsl_mb:8.1f} MB / 上限 {WSL_LIMIT_MB} MB  {bar(wsl_mb, WSL_LIMIT_MB)}   runs: {kv.get('RUNS', '?')}")

    # 校机
    print(f"\n[校机] {SCHOOL_ROOT}（经 SSH，三条路自动回退）")
    use_prune = args.prune
    if not args.prune and not args.no_pause and sys.stdin.isatty():
        try:
            ans = input("  先看报告；要清理请输入 p（否则直接回车）：").strip().lower()
        except EOFError:
            ans = ""
        use_prune = ans == "p"

    label, out = school_ssh(PRUNE_SCRIPT if use_prune else "", use_prune)
    if not label:
        print("  !! 三条通路都不通 -> 校机部分跳过（先修隧道或用 school-ssh.bat 重连）")
        school_ok = False
    else:
        school_ok = True
        print(f"  通路：{label}")
        vals = {}
        for line in out.splitlines():
            line = line.strip()
            if ":" in line and line.split(":", 1)[0] in {"WORK", "ARCH", "FREE_MB", "FSP"}:
                k, v = line.split(":", 1)
                vals[k] = v.strip()
            elif line.startswith("archived:"):
                print(f"  {line}")
        work_mb = float(vals.get("WORK") or 0)
        arch_mb = float(vals.get("ARCH") or 0)
        free_gb = float(vals.get("FREE_MB") or 0) / 1024
        print(f"  工作区 {work_mb:8.1f} MB / 上限 {SCHOOL_LIMIT_MB} MB  {bar(work_mb, SCHOOL_LIMIT_MB)}")
        print(f"  归档区 {arch_mb:8.1f} MB（不设限）   D 盘剩余 {free_gb:.1f} GB   fsp 数 {vals.get('FSP', '?')}")

    if use_prune:
        if school_ok:
            print("\n[已执行校机清理]")
        if LOCAL_ROOT.exists():
            removed = 0
            for f in LOCAL_ROOT.rglob("*"):
                if f.is_file() and f.stat().st_mtime < __import__("time").time() - 14 * 86400:
                    f.unlink(missing_ok=True)
                    removed += 1
            print(f"[已执行本机清理] 删除 14 天前文件 {removed} 个")

    print("\n提示：监视器数据是体积大头，建模时优先只输出需要的场分量/降采样。")
    if not args.no_pause and sys.stdin.isatty():
        try:
            input("\n按回车退出…")
        except EOFError:
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
