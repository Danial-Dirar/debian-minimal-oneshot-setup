#!/bin/bash
# Write one Samba share per mounted USB drive and tell smbd to reload.
# Each drive is its own share because phones treat a share as read-only when its top folder is.
set -uo pipefail
. /opt/homebox/config.env
out=/run/homebox-shares.conf tmp=$(mktemp /run/homebox-shares.XXXXXX)
for f in /run/homebox-usb/*; do
  [ -f "$f" ] || continue
  { read -r target; read -r mode; } < "$f"
  name=$(basename "$target")   # usb-mount.sh allows only letters, digits, '.', '_', '-' and spaces
  case ${name,,} in homebox|files|global|homes|printers) name="$name-usb" ;; esac
  printf '[%s]\n   path = %s\n   valid users = %s\n   force user = %s\n   read only = %s\n   create mask = 0644\n   directory mask = 0755\n\n' \
    "$name" "$target" "$USERNAME" "$USERNAME" "$([ "$mode" = rw ] && echo no || echo yes)" >> "$tmp"
done
chmod 644 "$tmp"; mv -f "$tmp" "$out"
systemctl is-active --quiet smbd && smbcontrol smbd reload-config
exit 0
