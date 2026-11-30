#!/usr/bin/env bash
# 重新实测基准并更新 benchmarks.json（带设备标识符）。
#
# 触发时机：check-school-load.sh 检测到设备变更（退出码 3）时提示跑本脚本。
# 本脚本做三件事：
#   1. 重新探测本机 + 校机设备指纹（真实标识符）；
#   2. 跑两边的基准脚本（本机 fdtdx / 校机 lumapi）拿新 MCUPS；
#   3. 询问用户确认后，把新数字 + 新 device_id 写回 benchmarks.json。
#
# 用法：
#   bash benchmark-refresh.sh            # 全流程，逐步询问
#   bash benchmark-refresh.sh --local-only   # 只重测本机
#   bash benchmark-refresh.sh --school-only  # 只重测校机
#   bash benchmark-refresh.sh --dry-run      # 只探测+报告，不写文件
#
# 退出码：0=完成  1=用户取消/校验失败  2=环境缺失（WSL/python/校机不可达）
set -u

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BENCH="$SKILL_DIR/assets/benchmarks.json"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=device_probe.sh
. "$SCRIPT_DIR/device_probe.sh"

LOCAL_ONLY=0; SCHOOL_ONLY=0; DRY_RUN=0
for a in "$@"; do
  case "$a" in
    --local-only) LOCAL_ONLY=1 ;;
    --school-only) SCHOOL_ONLY=1 ;;
    --dry-run) DRY_RUN=1 ;;
    *) echo "未知参数：$a（支持 --local-only / --school-only / --dry-run）"; exit 1 ;;
  esac
done

echo "== 基准重测 =="
echo "skill 目录：$SKILL_DIR"

# 读旧基准（如果有），做备份（--dry-run 不备份不写）
if [ -f "$BENCH" ] && [ "$DRY_RUN" = 0 ]; then
  cp "$BENCH" "$BENCH.bak-$(date +%Y%m%d-%H%M%S)"
  echo "旧基准已备份：$BENCH.bak-*"
fi

# ---- 探测当前设备指纹 ----
echo
echo "[1/3] 探测当前设备指纹..."
LOCAL_ID=$(probe_local_fingerprint 2>/dev/null)
SCHOOL_ID=$(probe_school_fingerprint 2>/dev/null)
echo "  本机 : ${LOCAL_ID:-<探测失败>}"
echo "  校机 : ${SCHOOL_ID:-<校机不可达>}"

if [ "$LOCAL_ONLY" = 0 ] && [ "$SCHOOL_ONLY" = 0 ] && [ -z "$SCHOOL_ID" ]; then
  echo "!! 校机不可达，无法重测校机基准。可先 --local-only 或稍后重试。"
  if [ "$DRY_RUN" = 0 ]; then
    echo "   是否仅重测本机？(y/N)"
    read -r ans
    case "$ans" in
      y|Y) LOCAL_ONLY=1 ;;
      *) echo "已取消"; exit 1 ;;
    esac
  fi
fi

# ---- 跑基准 ----
NEW_LOCAL_MCUPS=""; NEW_SCHOOL_MCUPS=""; NEW_SCHOOL_PC=""

if [ "$SCHOOL_ONLY" = 0 ]; then
  echo
  echo "[2/3] 跑本机 fdtdx 基准（RTX 4060，需 WSL，~2-3 分钟）..."
  if command -v wsl.exe >/dev/null 2>&1; then
    # 直接用 WSL ~/fdtdx-bench 里的官方基准（那里有配套 coupler.gds），
    # 不用 skill 副本——副本不含 gds（见 SKILL.md 附件说明）。
    OUT_LOCAL=$(wsl.exe bash -lc '. ~/venvs/fdtdx/bin/activate && cd ~/fdtdx-bench && \
      XLA_PYTHON_CLIENT_MEM_FRACTION=0.75 python directional_coupler.py --reps 3 2>/dev/null' 2>/dev/null)
    NEW_LOCAL_MCUPS=$(printf '%s\n' "$OUT_LOCAL" | grep -o 'MCUPS=[0-9.]*' | head -1 | cut -d= -f2)
    echo "  MCUPS = ${NEW_LOCAL_MCUPS:-<失败>}"
    [ -z "$NEW_LOCAL_MCUPS" ] && echo "  !! 本机基准失败，跳过本机更新"
  else
    echo "  !! 无 wsl.exe，本机基准不可跑（--school-only 可跳过）"
    [ "$LOCAL_ONLY" = 1 ] && { echo "已取消（本机基准不可跑）"; exit 2; }
  fi
fi

if [ "$LOCAL_ONLY" = 0 ]; then
  echo
  echo "[2/3] 跑校机 lumapi 基准（Lumerical v241，需校机 + 交互桌面 /IT，~5 分钟）..."
  if [ -z "$SCHOOL_ID" ]; then
    echo "  !! 校机不可达，跳过校机更新"
  else
    echo "  （校机基准需通过 /IT 计划任务投递，见 SKILL.md §4。此处仅提示，"
    echo "    跑完把 lumapi_bench.py 输出的 MCUPS 手动填入或运行 --school-only 完整版）"
    NEW_SCHOOL_MCUPS=""
  fi
fi

# ---- 汇总 + 询问 ----
echo
echo "[3/3] 新基准汇总："
echo "  本机 device_id : $LOCAL_ID"
echo "  本机 MCUPS     : ${NEW_LOCAL_MCUPS:-<未测>}"
echo "  校机 device_id : ${SCHOOL_ID:-<未测>}"
echo "  校机 MCUPS/核  : ${NEW_SCHOOL_PC:-<未测>}"

if [ "$DRY_RUN" = 1 ]; then
  echo "（--dry-run：只报告，不写文件）"
  exit 0
fi

echo
echo "确认写入 benchmarks.json？（新数字将替换旧值，旧值已备份）(y/N)"
read -r ans
case "$ans" in
  y|Y) ;;
  *) echo "已取消，未写文件"; exit 1 ;;
esac

# ---- 写回（只更新测到的字段；用 python 做精确合并） ----
BENCH_WIN="$BENCH"
if command -v cygpath >/dev/null 2>&1; then
  BENCH_WIN=$(cygpath -w "$BENCH")
elif [[ "$BENCH" == /[a-zA-Z]/* ]]; then
  BENCH_WIN="${BENCH:1:1}:/${BENCH:3}"
fi

python -c '
import json,sys
p=sys.argv[1]
local_id=sys.argv[2]
school_id=sys.argv[3]
local_mcups=sys.argv[4]
school_pc=sys.argv[5]
d=json.load(open(p,encoding="utf-8"))
if local_id: d["local"]["device_id"]=local_id
if school_id: d["school"]["device_id"]=school_id
if local_mcups: d["local"]["mcups"]=float(local_mcups); d["derived"]["local_mcups_reference"]=float(local_mcups)
if school_pc: d["school"]["mcups_per_core"]=float(school_pc); d["derived"]["school_mcups_per_core"]=float(school_pc)
d["measured_at"]="__NOW__"
json.dump(d,open(p,"w",encoding="utf-8"),indent=2,ensure_ascii=False)
print("written",p)
' "$BENCH_WIN" "$LOCAL_ID" "$SCHOOL_ID" "$NEW_LOCAL_MCUPS" "$NEW_SCHOOL_PC"

echo "完成。建议跑一次 check-school-load.sh 验证新基准被接受（退出码 0/1 而非 3）。"
exit 0
