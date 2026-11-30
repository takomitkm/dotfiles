#!/usr/bin/env bash
# 校机负载探测 + 分流判决。判定任务该跑校机后，开跑前一律先执行本脚本，
# 不要等用户说"校机有人在用"。
#
# 三条到校机的通路都会自动尝试（顺序：本机直连 → 102 中介 → 校园网 102 中转）：
#   1 本机直连      school-guest        本机 127.0.0.1:13401（校机反向隧道挂到本机，路由器 18022）
#   2 102 中介      school-guest-pc2    ProxyJump deb-h61 = <lan-proxy-ip>（家庭局域网，路由器 18222）
#   3 校园网中转    -J pc2-campus       <campus-ip>:18322 上的 102，再跳 127.0.0.1:13401
#
# 用法： bash check-school-load.sh
# 退出码：0=校机可用  1=校机被占（转本机）  2=三条路都不通（转本机）  3=基准失效/设备变更（先重测）
set -u

REMOTE_SH='${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s'
KEY='${SCHOOL_SSH_KEY}'

# ---- 定位基准文件（assets/ 下，判据数字带设备标识符） ----
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BENCH="$SKILL_DIR/assets/benchmarks.json"

# ---- 找 python（解析 benchmarks.json） ----
PYTHON_BIN="${PYTHON_BIN:-}"
if [ -z "$PYTHON_BIN" ]; then
  for p in python python3 py; do
    if command -v "$p" >/dev/null 2>&1; then PYTHON_BIN="$p"; break; fi
  done
fi

if [ ! -f "$BENCH" ]; then
  echo "!! benchmarks.json 缺失（$BENCH）——判据数字无从读取"
  echo "VERDICT: benchmark-missing -> 先跑 benchmark-refresh.sh 生成，或恢复基准文件"
  exit 3
fi
if [ -z "$PYTHON_BIN" ]; then
  echo "!! 找不到 python（需要解析 benchmarks.json）"
  echo "VERDICT: benchmark-missing -> 设置 PYTHON_BIN 或装 python"
  exit 3
fi

# ---- 从基准读判据数字（点路径） ----
# python 不认 MSYS 路径（/c/...），转成 Windows 形式
BENCH_WIN="$BENCH"
if command -v cygpath >/dev/null 2>&1; then
  BENCH_WIN=$(cygpath -w "$BENCH")
elif [[ "$BENCH" == /[a-zA-Z]/* ]]; then
  BENCH_WIN="${BENCH:1:1}:/${BENCH:3}"
fi

read_bench() {
  "$PYTHON_BIN" -c '
import json,sys
d=json.load(open(sys.argv[1],encoding="utf-8"))
cur=d
for part in sys.argv[2].split("."):
    cur=cur[part]
print(cur)
' "$BENCH_WIN" "$1" 2>/dev/null
}

CORES=$(read_bench "school.cores")
LOCAL_MCUPS=$(read_bench "local.mcups")
SCHOOL_MCUPS_PER_CORE=$(read_bench "school.mcups_per_core")
[ -z "$CORES" ] && CORES=24                      # 回退：校机 vCPU 数（Hyper-V 虚机实配）
[ -z "$LOCAL_MCUPS" ] && LOCAL_MCUPS=762         # 回退：本机 4060 + fdtdx 实测
[ -z "$SCHOOL_MCUPS_PER_CORE" ] && SCHOOL_MCUPS_PER_CORE=51  # 回退：校机 Lumerical 实测 1220/24

# ---- 设备指纹校验：本机 + 校机都要与基准里的 device_id 匹配 ----
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=device_probe.sh
. "$SCRIPT_DIR/device_probe.sh"

EXPECT_LOCAL=$(read_bench "local.device_id")
EXPECT_SCHOOL=$(read_bench "school.device_id")
LOCAL_NOW=$(probe_local_fingerprint 2>/dev/null)
SCHOOL_NOW=$(probe_school_fingerprint 2>/dev/null)

DEVICE_MISMATCH=""
if [ -n "$EXPECT_LOCAL" ] && [ -n "$LOCAL_NOW" ]; then
  if ! diff <(printf '%s\n' "$EXPECT_LOCAL" | tr '|' '\n' | sort) \
            <(printf '%s\n' "$LOCAL_NOW" | tr '|' '\n' | sort) >/dev/null 2>&1; then
    DEVICE_MISMATCH="本机"
  fi
fi
if [ -n "$EXPECT_SCHOOL" ] && [ -n "$SCHOOL_NOW" ]; then
  if ! diff <(printf '%s\n' "$EXPECT_SCHOOL" | tr '|' '\n' | sort) \
            <(printf '%s\n' "$SCHOOL_NOW" | tr '|' '\n' | sort) >/dev/null 2>&1; then
    DEVICE_MISMATCH="${DEVICE_MISMATCH:+$DEVICE_MISMATCH+}校机"
  fi
fi

if [ -n "$DEVICE_MISMATCH" ]; then
  echo "!! 设备变更：${DEVICE_MISMATCH} 与基准记录不符（benchmarks.json）"
  echo "   基准本机 : $EXPECT_LOCAL"
  echo "   当前本机 : $LOCAL_NOW"
  echo "   基准校机 : $EXPECT_SCHOOL"
  echo "   当前校机 : ${SCHOOL_NOW:-<校机当前不可达，校机指纹暂无法核对>}"
  echo "   → 换设备/换版本后判据数字（CORES/MCUPS/盈亏线）已失效，需重新实测"
  echo "VERDICT: device-changed -> 跑 benchmark-refresh.sh 重测并更新基准"
  exit 3
fi

probe() {  # 参数 = ssh 目标及额外参数；成功则打印 "<load>\n---\n<pids>"
  ssh "$@" -o ConnectTimeout=8 -o BatchMode=yes -T "$REMOTE_SH" 2>/dev/null <<'REMOTE'
powershell -NoProfile -Command 'Get-CimInstance Win32_Processor | Select-Object -ExpandProperty LoadPercentage'
echo ---
powershell -NoProfile -Command 'Get-Process | Where-Object { $_.ProcessName -match "fdtd|engine|mpiexec" } | Select-Object -ExpandProperty Id' | tr '\n' ' '
REMOTE
}

OUT=""; USED=""; TRIED=""

for spec in "本机直连|school-guest" "102中介|school-guest-pc2"; do
  label=${spec%%|*}; host=${spec##*|}
  TRIED="${TRIED}${label} "
  if OUT=$(probe "$host"); then
    USED=$label; break
  fi
  OUT=""
done

if [ -z "$USED" ]; then
  TRIED="${TRIED}校园网102中转 "
  if OUT=$(probe -J pc2-campus -p 13401 -i "$KEY" -o IdentitiesOnly=yes <school-user>@127.0.0.1); then
    USED="校园网102中转(经 pc2-campus)"
  fi
fi

if [ -z "$USED" ] || [ -z "$OUT" ]; then
  echo "连接：三条通路都不通（试过：${TRIED}）"
  echo "VERDICT: probe-failed -> 转本机（介质类 fdtdx / 金属色散 Meep），或先修隧道"
  exit 2
fi

LOAD=$(printf '%s\n' "$OUT" | head -1 | tr -dc '0-9')
PIDS=$(printf '%s\n' "$OUT" | sed -n '/^---$/,$p' | tail -n +2 | tr -s ' ')

if [ -z "${LOAD:-}" ]; then
  echo "连接：$USED（但拿不到 LoadPercentage）"
  echo "VERDICT: probe-failed -> 转本机"
  exit 2
fi

FREE=$(awk -v c="$CORES" -v l="$LOAD" 'BEGIN{printf "%.0f", c*(100-l)/100}')
EST=$(awk -v f="$FREE" -v s="$SCHOOL_MCUPS_PER_CORE" 'BEGIN{printf "%.0f", f*s}')
RATIO=$(awk -v e="$EST" -v m="$LOCAL_MCUPS" 'BEGIN{printf "%.2f", e/m}')

echo "通路：${USED}"
echo "校机负载: ${LOAD}%  |  空闲核 ≈ ${FREE}/${CORES}  |  预估 ${EST} MCUPS  |  vs 本机 ${LOCAL_MCUPS} → ${RATIO}x"
echo "校机上的 fdtd/engine 进程 PID: ${PIDS:-无}"

if [ "$FREE" -ge 18 ]; then
  echo "VERDICT: school-ok   （校机明显更快，常态跑）"; exit 0
elif [ "$FREE" -ge 15 ]; then
  echo "VERDICT: school-ok   （够用；大算例建议设 Processes=12 让路）"; exit 0
elif [ "$FREE" -ge 12 ]; then
  echo "VERDICT: tie         （打平；按便利性选，倾向校机避免搬运）"; exit 0
else
  echo "VERDICT: use-local   （校机被占，等效算力已低于本机）"; exit 1
fi
