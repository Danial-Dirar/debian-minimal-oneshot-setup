#!/bin/bash
# Safely detach every USB drive (or only the one named): flush, unmount, power down the port.
# Usage: sudo /opt/homebox/usb-eject.sh [label]
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
found=0
for f in /run/homebox-usb/*; do
  [ -f "$f" ] || continue
  target=$(sed -n 1p "$f"); part=$(basename "$f"); name=$(basename "$target")
  [ -n "${1:-}" ] && [ "$name" != "$1" ] && continue
  found=1
  disk=$(lsblk -ndo PKNAME "/dev/$part" | head -1); disk=${disk:-$part}
  sync -f "$target"
  if ! umount "$target"; then echo "$name: still in use, not ejected. Try again when copies finish."; continue; fi
  systemctl stop "homebox-usb@$part.service"
  if lsblk -nro MOUNTPOINTS "/dev/$disk" | grep -q .; then
    echo "$name: unmounted (another partition is still in use)"
  else
    echo 1 > "/sys/block/$disk/device/delete"; echo "$name: safe to unplug"
  fi
done
[ "$found" = 1 ] || echo "No matching USB drive is mounted."
