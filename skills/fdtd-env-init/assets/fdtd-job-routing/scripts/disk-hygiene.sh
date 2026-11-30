#!/usr/bin/env bash
# 三处仿真落盘的占用报告 + 可选清理。
#
#   校机 D:  ${SCHOOL_WORKDIR}/fdtd-bench    工作区（2026-11-10 迁移；上限 5 GB）
#   校机 D:  ${SCHOOL_WORKDIR}/fdtd-archive  归档区（D 盘空 1.5 TB，不设限）
#   WSL      ~/fdtdx-bench        上限 2 GB
#   本机     /s/tmp/fdtdx-bench   中转副本，上限 200 MB
#
# 用法：
#   bash disk-hygiene.sh          只报告
#   bash disk-hygiene.sh --prune  保留最近 10 次运行，其余归档；删 30 天前日志
set -u

PRUNE=0
[ "${1:-}" = "--prune" ] && PRUNE=1

fmt() { du -sh "$1" 2>/dev/null | awk '{print $1}'; }

echo "=== 本机中转 /s/tmp/fdtdx-bench（上限 200 MB）==="
echo "占用: $(fmt /s/tmp/fdtdx-bench)"
[ "$PRUNE" = 1 ] && find /s/tmp/fdtdx-bench -type f -mtime +14 -delete 2>/dev/null

echo
echo "=== WSL ~/fdtdx-bench（上限 2 GB）==="
wsl.exe bash -lc 'du -sh ~/fdtdx-bench 2>/dev/null; ls -1 ~/fdtdx-bench/results 2>/dev/null | wc -l | sed "s/^/runs: /"' 2>/dev/null | grep -v -i "wsl:"

echo
echo "=== 校机 ${SCHOOL_WORKDIR}\fdtd-bench（上限 5 GB）+ 磁盘余量 ==="
ssh -o ConnectTimeout=10 -T "${SCHOOL_HOST:-school-guest}" '${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s' <<REMOTE 2>/dev/null
du -sh ${SCHOOL_WORKDIR}/fdtd-bench 2>/dev/null
du -sh ${SCHOOL_WORKDIR}/fdtd-archive 2>/dev/null | sed 's/^/archive: /'
df -h /d | tail -1
ls -1t ${SCHOOL_WORKDIR}/fdtd-bench/*.fsp 2>/dev/null | wc -l | sed 's/^/fsp count: /'
if [ "$PRUNE" = 1 ]; then
  mkdir -p ${SCHOOL_WORKDIR}/fdtd-archive
  ls -1t ${SCHOOL_WORKDIR}/fdtd-bench/*.fsp 2>/dev/null | tail -n +11 | while read -r f; do
    base=\$(basename "\$f" .fsp)
    mv -f "\$f" ${SCHOOL_WORKDIR}/fdtd-archive/ 2>/dev/null
    mv -f ${SCHOOL_WORKDIR}/fdtd-bench/\${base}_p0.log ${SCHOOL_WORKDIR}/fdtd-archive/ 2>/dev/null
    echo "archived: \$base"
  done
  find ${SCHOOL_WORKDIR}/fdtd-bench -maxdepth 1 -type f \( -name "*.log" -o -name "*-out.txt" \) -mtime +30 -delete 2>/dev/null
  echo "archived_total: \$(du -sh ${SCHOOL_WORKDIR}/fdtd-archive 2>/dev/null | awk '{print \$1}')"
fi
REMOTE

echo
echo "策略：工作区只留「正在跑 / 最近 10 次」；长期结果移 ${SCHOOL_WORKDIR}\fdtd-archive；"
echo "      监视器数据是体积大头，建模时优先用「输出字段 / 降采样」而不是全场保存。"
