#!/usr/bin/env bash
# 设备指纹探测（本地 + 校机），供 check-school-load.sh 与 benchmark-refresh.sh 共用。
#
# 用法（source 后调用）：
#   . device_probe.sh
#   probe_local_fingerprint          # 打印本机 device_id 字符串
#   probe_school_fingerprint         # 打印校机 device_id 字符串（不可达时打印空）
#   fingerprint_of_local / fingerprint_of_school   # 同上，别名
#
# device_id 约定：key=value|key=value|... ，所有 key 稳定（gpu/cpu/cores/driver/mem_gb/lum）。
# 任一 key 变化即视为设备变更。字符串小写化后比对。
set -u

# 本机指纹（WSL 里的 GPU/CPU；Windows 侧无 JAX 意义）
probe_local_fingerprint() {
  local gpu cpu cores driver
  gpu=$(wsl.exe bash -lc 'nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null' 2>/dev/null | tr -d '\r' | head -1 | sed 's/ *$//')
  cpu=$(wsl.exe bash -lc 'grep -m1 "model name" /proc/cpuinfo 2>/dev/null | cut -d: -f2' 2>/dev/null | tr -d '\r' | sed 's/^ *//;s/ *$//')
  cores=$(wsl.exe bash -lc 'nproc' 2>/dev/null | tr -d '\r' | head -1)
  driver=$(wsl.exe bash -lc 'nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null' 2>/dev/null | tr -d '\r' | head -1 | sed 's/ *$//')
  [ -z "$gpu" ] && gpu="unknown"
  [ -z "$cpu" ] && cpu="unknown"
  [ -z "$cores" ] && cores="unknown"
  [ -z "$driver" ] && driver="unknown"
  echo "gpu=${gpu}|cpu=${cpu}|cores=${cores}|driver=${driver}"
}

# 校机指纹（三条通路自动回退，与 check-school-load.sh 同序）
probe_school_fingerprint() {
  local REMOTE_SH='${SCHOOL_WORKDIR}/MSYS2/usr/bin/bash.exe --login -s'
  local KEY='${SCHOOL_SSH_KEY}'
  local OUT="" USED="" spec label host
  local cpu cores mem gpu lum

  for spec in "school-guest" "school-guest-pc2"; do
    host=$spec
    OUT=$(ssh -T "$host" -o ConnectTimeout=6 -o BatchMode=yes "$REMOTE_SH" 2>/dev/null <<'REMOTE'
powershell -NoProfile -Command '(Get-CimInstance Win32_Processor).Name'
powershell -NoProfile -Command '[Environment]::ProcessorCount'
powershell -NoProfile -Command '"$([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB))"'
powershell -NoProfile -Command '(Get-CimInstance Win32_VideoController | Where-Object {$_.Name -ne "Microsoft Basic Display Adapter"}).Name'
powershell -NoProfile -Command 'if (Test-Path "C:\Program Files\Lumerical\v241\bin\fdtd-solutions.exe") {(Get-Item "C:\Program Files\Lumerical\v241\bin\fdtd-solutions.exe").VersionInfo.ProductVersion}'
REMOTE
    )
    if [ -n "$OUT" ]; then USED=$host; break; fi
  done

  if [ -z "$USED" ]; then
    OUT=$(ssh -T -J pc2-campus -p 13401 -i "$KEY" -o IdentitiesOnly=yes -o ConnectTimeout=6 -o BatchMode=yes <school-user>@127.0.0.1 "$REMOTE_SH" 2>/dev/null <<'REMOTE'
powershell -NoProfile -Command '(Get-CimInstance Win32_Processor).Name'
powershell -NoProfile -Command '[Environment]::ProcessorCount'
powershell -NoProfile -Command '"$([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB))"'
powershell -NoProfile -Command '(Get-CimInstance Win32_VideoController | Where-Object {$_.Name -ne "Microsoft Basic Display Adapter"}).Name'
powershell -NoProfile -Command 'if (Test-Path "C:\Program Files\Lumerical\v241\bin\fdtd-solutions.exe") {(Get-Item "C:\Program Files\Lumerical\v241\bin\fdtd-solutions.exe").VersionInfo.ProductVersion}'
REMOTE
    )
    [ -n "$OUT" ] && USED="campus"
  fi

  if [ -z "$USED" ]; then
    echo ""
    return 1
  fi

  cpu=$(printf '%s\n' "$OUT" | sed -n '1p' | sed 's/^ *//;s/ *$//')
  cores=$(printf '%s\n' "$OUT" | sed -n '2p' | tr -dc '0-9')
  mem=$(printf '%s\n' "$OUT" | sed -n '3p' | tr -dc '0-9')
  gpu=$(printf '%s\n' "$OUT" | sed -n '4p' | sed 's/^ *//;s/ *$//')
  lum=$(printf '%s\n' "$OUT" | sed -n '5p' | sed 's/^ *//;s/ *$//')

  [ -z "$cpu" ] && cpu="unknown"
  [ -z "$cores" ] && cores="unknown"
  [ -z "$mem" ] && mem="unknown"
  [ -z "$gpu" ] && gpu="none"
  [ -z "$lum" ] && lum="unknown"

  echo "cpu=${cpu}|cores=${cores}|mem_gb=${mem}|gpu=${gpu}|lum=${lum}"
}

# 兼容别名
fingerprint_of_local() { probe_local_fingerprint; }
fingerprint_of_school() { probe_school_fingerprint; }
