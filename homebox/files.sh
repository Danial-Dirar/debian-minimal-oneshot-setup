#!/bin/bash
# File access for the box's own disk and any USB drive that is plugged in.
# - FileBrowser Quantum (web UI) on 127.0.0.1:8080, Samba on 127.0.0.1:445.
# - Both are reached over the tailnet only, with `tailscale serve`; nothing listens on the LAN.
# - One random password for both, saved to /root/files-login.txt.
# Idempotent: safe to re-run.
set -euo pipefail
. /opt/homebox/config.env
[ "${ENABLE_FILES:-yes}" = yes ] || { echo "files: disabled in config.env"; exit 0; }
if docker compose version >/dev/null 2>&1; then DC=(docker compose); else DC=(docker-compose); fi
say() { printf '\n\033[1;36m[homebox]\033[0m %s\n' "$*"; }
uid=$(id -u "$USERNAME") gid=$(id -g "$USERNAME")

# Drives/ stays root-owned, so nothing can be written there while a drive is unplugged.
install -d -m 755 /srv/files /srv/files/Drives
install -d -m 750 -o "$uid" -g "$gid" /srv/files/Homebox

# Samba's package starts smbd with a LAN-facing default config, so keep it masked until configured.
dpkg -s samba >/dev/null 2>&1 || systemctl mask smbd nmbd samba-ad-dc >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends samba smartmontools ntfs-3g >/dev/null
cat > /etc/samba/smb.conf <<CONF
# Written by /opt/homebox/files.sh
[global]
   server role = standalone server
   interfaces = 127.0.0.1
   bind interfaces only = yes
   smb ports = 445
   disable netbios = yes
   server min protocol = SMB3
   map to guest = never
   load printers = no
   printing = bsd
   printcap name = /dev/null
   disable spoolss = yes
   logging = systemd

[Homebox]
   path = /srv/files/Homebox
   valid users = $USERNAME
   force user = $USERNAME
   read only = no
   create mask = 0644
   directory mask = 0755

# Everything in one share, for computers. Hidden from the list: its top folder is read-only.
[files]
   path = /srv/files
   browseable = no
   valid users = $USERNAME
   force user = $USERNAME
   read only = no
   create mask = 0644
   directory mask = 0755

# One share per mounted USB drive, written by smb-shares.sh.
include = /run/homebox-shares.conf
CONF
/opt/homebox/smb-shares.sh
testparm -s /etc/samba/smb.conf >/dev/null 2>&1

umask 077
if [ ! -s /root/files-login.txt ]; then
  pass=$(openssl rand -base64 18 | tr -d '/+=' | cut -c1-20)
  printf '%s\n%s\n' "$pass" "$pass" | smbpasswd -s -a "$USERNAME" >/dev/null
  printf 'Files (web UI and SMB)\nweb user: admin\nSMB user: %s\npassword: %s\n' "$USERNAME" "$pass" > /root/files-login.txt
fi
pass=$(sed -n 's/^password: //p' /root/files-login.txt)
[ -n "$pass" ] || { say "No password in /root/files-login.txt. Delete that file and run this again."; exit 1; }
systemctl unmask smbd >/dev/null 2>&1
systemctl enable smbd >/dev/null 2>&1; systemctl restart smbd

mkdir -p /opt/files/data; cd /opt/files
cat > data/config.yaml <<'CONF'
server:
  numImageProcessors: 1
  cacheDir: /home/filebrowser/data/cache
  cacheDirMaxSizeMB: 1024
  database:
    path: /home/filebrowser/data/database.sqlite
  sources:
    - path: /files/Homebox
      name: Homebox
      config:
        defaultEnabled: true
    # Browsable but not indexed: no background scan of plugged-in drives.
    - path: /files/Drives
      name: Drives
      config:
        defaultEnabled: true
        rules:
          - folderPath: "/"
            viewable: true
auth:
  tokenExpirationHours: 720   # stay signed in for 30 days; the default is 2 hours
frontend:
  name: Homebox Files
userDefaults:
  preview:
    video: false
    folder: false
    motionVideoPreview: false
CONF
chown -R "$uid:$gid" data
chmod 755 /opt/files
cat > docker-compose.yml <<CONF
services:
  filebrowser:
    image: gtstef/filebrowser:2-stable
    container_name: filebrowser
    user: "$uid:$gid"
    restart: always
    mem_limit: 512m
    security_opt: ["no-new-privileges:true"]
    cap_drop: [ALL]
    environment:
      TZ: "$TIMEZONE"
      GOMEMLIMIT: 400MiB
      FILEBROWSER_ADMIN_PASSWORD: "\${FB_ADMIN_PASSWORD:-}"
    ports: ["127.0.0.1:8080:80"]
    volumes:
      - ./data:/home/filebrowser/data
      # rslave: drives mounted on the host later also appear inside the container.
      - type: bind
        source: /srv/files
        target: /files
        bind: { propagation: rslave }
CONF
for i in $(seq 6); do
  "${DC[@]}" pull -q && break
  [ "$i" = 6 ] && { say "Could not download FileBrowser Quantum."; exit 1; }
  sleep 15
done
wait_up() { for _ in $(seq 30); do curl -fs -m 2 http://127.0.0.1:8080/health >/dev/null && return 0; sleep 1; done; say "FileBrowser did not start."; return 1; }
# The password is given only until the first successful start: it would otherwise undo changes made
# in the UI. The marker is written last, so an interrupted first run repeats this step instead of
# starting with FileBrowser's default admin/admin.
marker=/opt/files/.admin-initialized
if [ ! -e "$marker" ]; then
  FB_ADMIN_PASSWORD=$pass "${DC[@]}" up -d --force-recreate; wait_up
  touch "$marker"
fi
"${DC[@]}" up -d; wait_up
# Fail closed: never expose the web UI while the default login works.
code=$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST -H 'X-Password: admin' 'http://127.0.0.1:8080/api/auth/login?username=admin' || true)
[ "$code" = 401 ] || { say "Default-login check returned $code, expected 401. Stopping FileBrowser."; "${DC[@]}" down; exit 1; }

# USB drives mount themselves when plugged in, at boot or later.
cat > /etc/udev/rules.d/99-homebox-usb.rules <<'CONF'
ACTION=="add", SUBSYSTEM=="block", SUBSYSTEMS=="usb", ENV{ID_FS_USAGE}=="filesystem", TAG+="systemd", ENV{SYSTEMD_WANTS}+="homebox-usb@%k.service"
CONF
chmod 644 /etc/udev/rules.d/99-homebox-usb.rules /etc/samba/smb.conf
install -m 644 /opt/homebox/units/homebox-usb@.service /etc/systemd/system/
systemctl daemon-reload; udevadm control --reload

if ss -Hltn '( sport = :445 or sport = :8080 )' | awk '{print $4}' | grep -vE '^127\.0\.0\.1:|%tailscale0:' | grep -q .; then
  say "WARNING: a file service is not bound to loopback only."; exit 1
fi
tailscale serve --bg --tcp=8080 tcp://127.0.0.1:8080 >/dev/null
tailscale serve --bg --tcp=445 tcp://127.0.0.1:445 >/dev/null
ip=$(tailscale ip -4 | head -1)
say "Files: http://$ip:8080 and smb://$ip (tailnet only). Login in /root/files-login.txt"
