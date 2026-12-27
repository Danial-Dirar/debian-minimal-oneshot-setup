#!/bin/bash
# Portrait status panel (top half of the dashboard). Refreshes every 10 seconds.
. /opt/homebox/config.env
G=$'\033[1;32m'; R=$'\033[1;31m'; C=$'\033[1;36m'; D=$'\033[2m'; N=$'\033[0m'
ok()  { printf '  %-14s %s%s%s\n' "$1" "$G" "${2:-up}" "$N"; }
bad() { printf '  %-14s %s%s%s\n' "$1" "$R" "${2:-down}" "$N"; }

while true; do
  out=$(
    printf '%s%s%s  %s\n\n' "$C" "$(hostname)" "$N" "$(date '+%a %d %b  %H:%M')"

    printf '%sMachines%s\n' "$C" "$N"
    if [ -z "${DESKTOP_IP:-}" ]; then :
    elif ping -c1 -W1 "$DESKTOP_IP" >/dev/null 2>&1; then ok "$DESKTOP_NAME" on; else bad "$DESKTOP_NAME" "off (wake-desktop)"; fi
    if command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then ok tailscale "$(tailscale ip -4 2>/dev/null | head -1)"; else bad tailscale; fi
    echo

    printf '%sServices%s\n' "$C" "$N"
    if curl -fs -m 3 http://127.0.0.1:2283/api/server/ping >/dev/null; then ok immich; else bad immich; fi
    if [ "${ENABLE_ADGUARD:-yes}" = yes ]; then
      if ss -Hlun 'sport = :53' | grep -q .; then ok adguard-dns; else bad adguard-dns; fi
    fi
    for u in $WATCH_URLS; do
      name=${u#*://}; name=${name%%/*}
      if curl -fsI -m 5 "$u" >/dev/null 2>&1 || curl -fs -m 5 -o /dev/null "$u"; then ok "${name:0:14}"; else bad "${name:0:14}"; fi
    done
    echo

    printf '%sThis box%s\n' "$C" "$N"
    printf '  %-14s %s\n' load "$(cut -d' ' -f1-3 /proc/loadavg)"
    printf '  %-14s %s\n' memory "$(free -h | awk '/^Mem/{print $3" / "$2}')"
    printf '  %-14s %s\n' photos "$(df -h /srv 2>/dev/null | awk 'NR==2{print $3" used, "$4" free"}')"
    for b in /sys/class/power_supply/BAT*; do
      [ -r "$b/capacity" ] && printf '  %-14s %s%% (%s)\n' battery "$(cat "$b/capacity")" "$(cat "$b/status")"
    done
    t=$(sensors 2>/dev/null | awk '/^(Package id 0|Tctl|CPU):/{print $NF; exit}')
    [ -n "$t" ] && printf '  %-14s %s\n' cpu-temp "$t"
    printf '\n%supdated %s%s\n' "$D" "$(date +%T)" "$N"
  )
  clear
  printf '%s\n' "$out"
  sleep 10
done
