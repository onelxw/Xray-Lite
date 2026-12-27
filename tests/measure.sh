#!/usr/bin/env bash
# 仅读取当前运行实例的指标，不修改节点和计数器。
set -euo pipefail
pid=$(systemctl show xray -p MainPID --value)
[[ $pid =~ ^[1-9][0-9]*$ ]]
cpu=$(systemctl show xray -p CPUUsageNSec --value)
sleep 5
delta=$(($(systemctl show xray -p CPUUsageNSec --value)-cpu))
[[ $pid == "$(systemctl show xray -p MainPID --value)" ]]
printf 'PID %s, RSS KiB %s, cgroup bytes %s, CPU ns/5s %s\n' \
 "$pid" "$(awk '/VmRSS/{print $2}' "/proc/$pid/status")" "$(systemctl show xray -p MemoryCurrent --value)" "$delta"
