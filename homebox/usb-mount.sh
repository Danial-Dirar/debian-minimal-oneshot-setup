#!/bin/bash
# Mount or unmount one USB filesystem under /srv/files/Drives/<label>.
# Called by homebox-usb@<partition>.service, which udev starts when a drive is plugged in and
# systemd stops when it is unplugged. Never formats, repairs or clears anything on a drive.
# With USB_HEALTH_GUARD=yes, a drive that reports unreadable sectors or a failing SMART attribute
# is write-protected.
set -uo pipefail
. /opt/homebox/config.env
action=${1:?} part=${2:?} dev=/dev/$2
root=/srv/files/Drives state=/run/homebox-usb
mkdir -p "$state"

if [ "$action" = remove ]; then
  target=$(sed -n 1p "$state/$part" 2>/dev/null) || exit 0
  [ -n "$target" ] || exit 0
  umount "$target" 2>/dev/null || umount -l "$target" 2>/dev/null
  # rmdir only removes an empty mount point; it can never delete files.
  mountpoint -q "$target" || rmdir "${target:?}" 2>/dev/null
  rm -f "${state:?}/${part:?}"
  /opt/homebox/smb-shares.sh
  echo "usb: $part removed"
  exit 0
fi

[ -b "$dev" ] || exit 0
findmnt -rno TARGET -S "$dev" >/dev/null && { echo "usb: $dev is already mounted"; exit 0; }
fs=$(blkid -s TYPE -o value "$dev"); uuid=$(blkid -s UUID -o value "$dev")
disk=$(lsblk -ndo PKNAME "$dev" | head -1); disk=/dev/${disk:-$part}

label=$(blkid -s LABEL -o value "$dev" | tr -c 'A-Za-z0-9._ \n-' '_' | sed 's/^[. ]*//; s/ *$//')
[ -n "$label" ] || label="USB-${uuid:0:8}"
mountpoint -q "$root/$label" && label="$label-${uuid:0:4}"
target=$root/$label

mode=rw health=ok
[ "${USB_HEALTH_GUARD:-yes}" = yes ] || health=unchecked
# SMART: attributes 197/198 count sectors that cannot be read. Sticks without SMART are left as ok.
guard=${USB_HEALTH_GUARD:-yes}
smart=; [ "$guard" = yes ] && smart=$(timeout 25 smartctl -H -A "$disk" 2>/dev/null)
if grep -qE 'FAILING_NOW|result: FAILED' <<<"$smart" ||
   awk '($1==197||$1==198) && $10+0>0 {bad=1} END{exit !bad}' <<<"$smart"; then
  mode=ro health=failing
  blockdev --setro "$disk"; blockdev --setro "$dev"
elif [ "$guard" != yes ]; then
  blockdev --setrw "$disk"; blockdev --setrw "$dev"   # undo a write-protect set while the guard was on
fi
# Let the platters stop after 20 idle minutes; the next access spins them up again.
timeout 10 smartctl -s standby,240 "$disk" >/dev/null 2>&1

uid=$(id -u "$USERNAME") gid=$(id -g "$USERNAME")
base=nosuid,nodev,noexec,noatime
own=uid=$uid,gid=$gid,umask=0077
try() {
  case $fs in
    ntfs)  local extra=windows_names; [ "$1" = ro ] && extra=norecover
           mount -t ntfs-3g -o "$1,$base,$own,$extra" "$dev" "$target" ;;
    exfat) mount -t exfat -o "$1,$base,$own" "$dev" "$target" ;;
    vfat)  mount -t vfat -o "$1,$base,$own,utf8" "$dev" "$target" ;;
    ext4|ext3|ext2|btrfs|xfs) mount -t "$fs" -o "$1,$base" "$dev" "$target" ;;
    *) echo "usb: $dev has unsupported filesystem '$fs', left alone"; return 1 ;;
  esac
}
mkdir -p "$target"
if ! try "$mode"; then
  if [ "$mode" = rw ] && try ro; then :; else rmdir "${target:?}" 2>/dev/null; exit 0; fi
fi
findmnt -rno OPTIONS "$target" | grep -qE '(^|,)ro(,|$)' && mode=ro
printf '%s\n%s\n%s\n' "$target" "$mode" "$health" > "$state/$part"
chmod 644 "$state/$part"
/opt/homebox/smb-shares.sh
echo "usb: $dev ($fs) mounted $mode at $target, health $health"
