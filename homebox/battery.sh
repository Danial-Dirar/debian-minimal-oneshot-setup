#!/bin/bash
# Sets a charge limit so the battery isn't held at 100 % while on AC 24/7.
# Only works if the laptop firmware exposes charge_control_end_threshold.
. /opt/homebox/config.env
limit=${BATTERY_CHARGE_LIMIT:-80}
found=0
for f in /sys/class/power_supply/BAT*/charge_control_end_threshold; do
  [ -w "$f" ] || continue
  echo "$limit" > "$f" && found=1 && echo "battery: $f = $limit"
done
[ "$found" = 1 ] || echo "battery: this laptop does not expose a charge limit; set it in the BIOS if it has one"
