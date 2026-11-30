#!/usr/bin/env bash
# 校验「活的 fdtd-job-routing」和「fdtd-env-init 里的内置副本」是否一致。
#
# 两份是同源拷贝：改完活的那份必须同步到 assets，否则别的机器跑初始化会装到旧版。
#
# 用法：
#   bash sync_check.sh          只校验，不一致时列出差异并返回 1
#   bash sync_check.sh --sync   不一致就同步（先删后拷，避开 cp -r 嵌套坑）
#
# 可用环境变量覆盖路径（装到非默认位置时）：
#   LIVE=... BUNDLE=... bash sync_check.sh
set -u

LIVE="${LIVE:-$HOME/.zcode/skills/fdtd-job-routing}"
BUNDLE="${BUNDLE:-$HOME/.zcode/skills/fdtd-env-init/assets/fdtd-job-routing}"

if [ ! -d "$LIVE" ]; then
  echo "!! 活的 skill 不存在：$LIVE"
  exit 2
fi
if [ ! -d "$BUNDLE" ]; then
  echo "!! 内置副本不存在：$BUNDLE（难道 fdtd-env-init 没装？）"
  exit 2
fi

sync_now() {
  rm -rf "$BUNDLE"
  cp -r "$LIVE" "$BUNDLE"
  rm -rf "$BUNDLE/scripts/__pycache__" "$BUNDLE/references/__pycache__"
  echo "已同步：$LIVE -> $BUNDLE"
}

# 忽略 __pycache__ 之类的临时产物
DIFF=$(diff -r -x '__pycache__' -x '*.pyc' "$LIVE" "$BUNDLE" 2>&1)
if [ -z "$DIFF" ]; then
  echo "OK  两份一致（$(find "$LIVE" -type f ! -path '*/__pycache__/*' | wc -l) 个文件）"
  exit 0
fi

echo "!! 不一致："
printf '%s\n' "$DIFF" | sed 's/^/   /' | head -20

if [ "${1:-}" = "--sync" ]; then
  sync_now
  if [ -z "$(diff -r -x '__pycache__' -x '*.pyc' "$LIVE" "$BUNDLE" 2>&1)" ]; then
    echo "同步后复检：OK"
    exit 0
  fi
  echo "同步后仍不一致，请手查"
  exit 1
fi

echo
echo "修：bash $(basename "$0") --sync   （或在本 skill 里改完后重拷 assets）"
exit 1
