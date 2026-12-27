#!/usr/bin/env bash
# Writes build/homebox.iso to a USB stick. ERASES the whole stick.
# Usage: sudo ./write-usb.sh /dev/sdX
set -euo pipefail
cd "$(dirname "$0")"
DEV=${1:-}
ISO=build/homebox.iso
[ -n "$DEV" ] && [ -b "$DEV" ] || { echo "Usage: sudo $0 /dev/sdX   (see: lsblk -o NAME,SIZE,TRAN,MODEL)"; exit 1; }
[ -f "$ISO" ] || { echo "Run ./build-usb.sh first."; exit 1; }
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

tran=$(lsblk -dno TRAN "$DEV"); rm=$(lsblk -dno RM "$DEV")
if [ "$tran" != usb ] || [ "$rm" != 1 ]; then
  echo "Refusing: $DEV is not a removable USB disk (TRAN=$tran RM=$rm)."; exit 1
fi
if lsblk -no MOUNTPOINTS "$DEV" | grep -qE '^/(boot|home)?$'; then
  echo "Refusing: $DEV holds a system mount."; exit 1
fi

lsblk -o NAME,SIZE,TRAN,MODEL,LABEL,FSTYPE "$DEV"
echo
echo "ALL DATA on $DEV ($(lsblk -dno MODEL,SIZE "$DEV" | xargs)) will be erased."
read -r -p "Type the device name ($DEV) to continue: " answer
[ "$answer" = "$DEV" ] || { echo "Cancelled."; exit 1; }

for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do umount "$p" 2>/dev/null || true; done
dd if="$ISO" of="$DEV" bs=4M conv=fsync oflag=direct status=progress
sync
echo "Done. Plug the stick into the laptop, boot from USB (F12/F2/Esc menu), and walk away."
