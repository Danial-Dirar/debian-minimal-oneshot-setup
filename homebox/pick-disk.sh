#!/bin/sh
# Runs inside the Debian installer (busybox) before partitioning.
# Picks the install target: the largest disk that is not removable, not USB-attached,
# and not the stick the installer booted from. Sets partman-auto/disk to it.
# If nothing qualifies, it sets nothing and the installer asks instead of guessing.

boot_dev=$(awk '$2=="/cdrom"{print $1}' /proc/mounts | sed -e 's#^/dev/##' -e 's#p\{0,1\}[0-9]*$##')

best=""
best_size=0
for d in /sys/block/*; do
  n=${d##*/}
  case "$n" in loop*|ram*|sr*|zram*|md*|dm-*|fd*) continue ;; esac
  [ -n "$boot_dev" ] && [ "$n" = "$boot_dev" ] && continue
  [ "$(cat "$d/removable" 2>/dev/null)" = "1" ] && continue
  readlink -f "$d/device" 2>/dev/null | grep -q '/usb' && continue
  size=$(cat "$d/size" 2>/dev/null || echo 0)
  if [ "$size" -gt "$best_size" ]; then
    best=$n
    best_size=$size
  fi
done

if [ -n "$best" ]; then
  logger -t homebox "pick-disk: installing to /dev/$best ($((best_size / 2097152)) GiB), boot device: ${boot_dev:-unknown}"
  debconf-set partman-auto/disk "/dev/$best"
else
  logger -t homebox "pick-disk: no internal disk found, leaving the choice to the installer"
fi
