#!/usr/bin/env bash
# Builds build/homebox.iso: the official Debian netinst ISO plus the preseed and the
# homebox setup, with an "AUTO install" boot entry as default. Writes nothing to any disk.
# Usage: ./build-usb.sh            (needs: curl, gpg, xorriso, openssl)
set -euo pipefail
cd "$(dirname "$0")"

[ -f config.env ] || { echo "Missing config.env. Run: cp config.env.example config.env  and edit it."; exit 1; }
# shellcheck disable=SC1091
. ./config.env
for t in curl gpg xorriso openssl; do command -v "$t" >/dev/null || { echo "Missing tool: $t"; exit 1; }; done

CACHE=${ISO_CACHE:-$HOME/.cache/debian-oneshot}
BASE=https://cdimage.debian.org/debian-cd/current/amd64/iso-cd
DEBIAN_KEY=DF9B9C49EAA9298432589D76DA87E80D6294BE9B   # Debian CD signing key
mkdir -p "$CACHE"

echo "== Fetching and verifying the official Debian netinst ISO"
curl -fsSL -o "$CACHE/SHA512SUMS" "$BASE/SHA512SUMS"
curl -fsSL -o "$CACHE/SHA512SUMS.sign" "$BASE/SHA512SUMS.sign"
gpg --list-keys "$DEBIAN_KEY" >/dev/null 2>&1 || gpg --keyserver keyring.debian.org --recv-keys "$DEBIAN_KEY"
gpg --verify "$CACHE/SHA512SUMS.sign" "$CACHE/SHA512SUMS" 2>&1 | grep -q 'Good signature' \
  || { echo "SHA512SUMS signature check FAILED"; exit 1; }
ISO_NAME=$(awk '/debian-[0-9.]+-amd64-netinst\.iso$/{print $2}' "$CACHE/SHA512SUMS")
[ -f "$CACHE/$ISO_NAME" ] || curl -fL -o "$CACHE/$ISO_NAME" "$BASE/$ISO_NAME"
(cd "$CACHE" && sha512sum -c --ignore-missing SHA512SUMS | grep -q "^$ISO_NAME: OK") \
  || { echo "ISO checksum FAILED"; exit 1; }
SRC="$CACHE/$ISO_NAME"
echo "   $ISO_NAME: signature and checksum OK"

echo "== Unpacking"
rm -rf build && mkdir -p build/iso
xorriso -osirrox on -indev "$SRC" -extract / build/iso >/dev/null 2>&1
chmod -R u+w build/iso

echo "== Adding preseed and homebox setup"
PASSHASH=$(openssl passwd -6 "$TEMP_PASSWORD")
WIFI_BLOCK=""
if [ -n "${WIFI_SSID:-}" ]; then
  WIFI_BLOCK="d-i netcfg/wireless_essid string ${WIFI_SSID}
d-i netcfg/wireless_essid_again string ${WIFI_SSID}
d-i netcfg/wireless_security_type select wpa
d-i netcfg/wireless_wpa string ${WIFI_PASSWORD}"
fi
export HOSTNAME USERNAME TIMEZONE
python3 - "$PASSHASH" "$WIFI_BLOCK" <<'PY'
import os, re, sys
passhash, wifi = sys.argv[1], sys.argv[2]
s = open("preseed.cfg.in").read()
for k in ("HOSTNAME", "USERNAME", "TIMEZONE"):
    s = s.replace(f"@{k}@", os.environ[k])
s = s.replace("@PASSHASH@", passhash).replace("@WIFI_BLOCK@", wifi)
assert not re.search(r"@[A-Z_]+@", s.split("\n", 1)[1]), "unfilled placeholder"
open("build/iso/preseed.cfg", "w").write(s)
PY
cp -r homebox build/iso/homebox
cp config.env build/iso/homebox/config.env

KARGS="auto=true priority=critical preseed/file=/cdrom/preseed.cfg"
echo "== Boot menus: AUTO install is the default after 10 s"
# UEFI (GRUB): insert our entry before the first stock entry.
python3 - "$KARGS" <<'PY'
import sys
kargs = sys.argv[1]
p = "build/iso/boot/grub/grub.cfg"
s = open(p).read()
entry = f"""set timeout=10
set default=0
menuentry 'Homebox AUTO install  (ERASES the internal disk)' {{
    set background_color=black
    linux    /install.amd/vmlinuz {kargs} vga=788 --- quiet
    initrd   /install.amd/initrd.gz
}}
"""
i = s.index("menuentry ")
open(p, "w").write(s[:i] + entry + s[i:])
PY
# BIOS (isolinux): our entry first and default, 10 s timeout.
sed -i 's/^timeout 0/timeout 100/' build/iso/isolinux/isolinux.cfg
sed -i '/menu default/d' build/iso/isolinux/*.cfg
printf 'label homebox\n\tmenu label ^Homebox AUTO install (ERASES the internal disk)\n\tmenu default\n\tkernel /install.amd/vmlinuz\n\tappend %s vga=788 initrd=/install.amd/initrd.gz --- quiet\n' "$KARGS" \
  | cat - build/iso/isolinux/txt.cfg > build/txt.cfg && mv build/txt.cfg build/iso/isolinux/txt.cfg

echo "== Refreshing md5sum.txt"
(cd build/iso && find . -type f ! -name md5sum.txt ! -path './isolinux/*' -print0 | xargs -0 md5sum > md5sum.txt)

echo "== Repacking (same boot setup as the official ISO: BIOS + UEFI, USB-bootable)"
xorriso -indev "$SRC" -outdev build/homebox.iso -map build/iso / -boot_image any replay >/dev/null 2>&1
ls -lh build/homebox.iso
echo "Done. Write it with:  sudo ./write-usb.sh /dev/sdX"
