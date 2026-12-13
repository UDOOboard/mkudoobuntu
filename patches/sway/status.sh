#!/bin/sh
# Minimal low-overhead status line for swaybar on UDOO Neo
while true; do
  IP=$(hostname -I 2>/dev/null | awk '{print $1}')
  [ -z "$IP" ] && IP="offline"
  MEM=$(free -m | awk '/Mem:/ {printf "%d/%dM", $3, $2}')
  TEMP=""
  if [ -r /sys/class/thermal/thermal_zone0/temp ]; then
    T=$(cat /sys/class/thermal/thermal_zone0/temp)
    TEMP=" | $((T / 1000))C"
  fi
  DATE=$(date '+%Y-%m-%d %H:%M')
  echo "UDOO Neo | IP: ${IP} | RAM: ${MEM}${TEMP} | ${DATE}"
  sleep 5
done
