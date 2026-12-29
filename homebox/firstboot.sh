#!/bin/bash
# First boot of the installed system: needs the network. Output goes to tty1 (the laptop screen).
# Safe to re-run: if it fails, it runs again on the next boot until it finishes.
set -euo pipefail
. /opt/homebox/config.env
export DEBIAN_FRONTEND=noninteractive
DONE=/var/lib/homebox/firstboot.done
mkdir -p /var/lib/homebox

say() { printf '\n\033[1;36m[homebox]\033[0m %s\n' "$*"; }

clear || true
say "First-boot setup started $(date '+%F %T'). Do not turn the laptop off."

say "Waiting for the internet..."
for _ in $(seq 120); do curl -fsI -m 5 https://deb.debian.org >/dev/null 2>&1 && break; sleep 5; done
curl -fsI -m 5 https://deb.debian.org >/dev/null || { say "No internet after 10 minutes. Plug in Ethernet and reboot."; exit 1; }

# Some ISPs hand out IPv6 addresses but the IPv6 path stalls (TLS handshakes time out, e.g. Docker Hub).
# If there is an IPv6 default route but IPv6 HTTPS fails while IPv4 works, use IPv4 only.
if ip -6 route show default | grep -q . && ! curl -6 -fsI -m 10 https://deb.debian.org >/dev/null 2>&1; then
  say "IPv6 is broken on this network; switching to IPv4 only."
  printf '# Homebox: IPv6 path was broken at install time. Loopback keeps ::1.\nnet.ipv6.conf.all.disable_ipv6 = 1\nnet.ipv6.conf.default.disable_ipv6 = 1\nnet.ipv6.conf.lo.disable_ipv6 = 0\n' \
    > /etc/sysctl.d/90-homebox-no-ipv6.conf
  sysctl -p /etc/sysctl.d/90-homebox-no-ipv6.conf >/dev/null
fi

say "Updating packages..."
apt-get update
apt-get -y full-upgrade

say "Compressed RAM swap (zram)..."
printf 'ALGO=zstd\nPERCENT=50\nPRIORITY=100\n' > /etc/default/zramswap
systemctl restart zramswap || true

say "Docker..."
apt-get install -y docker.io docker-compose
# The login user is NOT added to the docker group (that would equal passwordless root). Use: sudo docker ...
systemctl enable --now docker
apt-get install -y iptables
systemctl enable --now homebox-docker-guard.service
if docker compose version >/dev/null 2>&1; then DC=(docker compose); else DC=(docker-compose); fi

say "Tailscale..."
if ! command -v tailscale >/dev/null; then
  curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg -o /usr/share/keyrings/tailscale-archive-keyring.gpg
  curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.tailscale-keyring.list -o /etc/apt/sources.list.d/tailscale.list
  apt-get update
  apt-get install -y tailscale
fi
printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\n' > /etc/sysctl.d/99-tailscale.conf
sysctl -p /etc/sysctl.d/99-tailscale.conf >/dev/null
systemctl enable --now tailscaled

say "Helpers (Wake-on-LAN relay, battery limit, wake-desktop command)..."
ln -sf /opt/homebox/wake-desktop.sh /usr/local/bin/wake-desktop
systemctl daemon-reload
systemctl enable --now homebox-wol-arp.service homebox-battery.service

say "Log this box into Tailscale: scan the QR code with your phone (or open the link)."
say "It will advertise ${LAN_SUBNET} so the sleeping desktop can be woken from anywhere."
tailscale up --ssh --accept-dns=false --advertise-routes="${LAN_SUBNET:-}" --hostname="${HOSTNAME}" --qr

say "Immich (photo cloud)..."
mkdir -p /opt/immich /srv/immich/library /srv/immich/postgres
cd /opt/immich
if [ ! -f docker-compose.yml ]; then
  curl -fsSL -o docker-compose.yml https://github.com/immich-app/immich/releases/latest/download/docker-compose.yml
  curl -fsSL -o .env https://github.com/immich-app/immich/releases/latest/download/example.env
  sed -i \
    -e 's#^UPLOAD_LOCATION=.*#UPLOAD_LOCATION=/srv/immich/library#' \
    -e 's#^DB_DATA_LOCATION=.*#DB_DATA_LOCATION=/srv/immich/postgres#' \
    -e "s#^DB_PASSWORD=.*#DB_PASSWORD=$(openssl rand -hex 16)#" \
    -e "s|^# *TZ=.*|TZ=${TIMEZONE}|" .env
  chmod 600 .env
  # 4 GB RAM: machine learning (faces, smart search) is off by default.
  # Start it with: docker compose --profile ml up -d   (or point Immich at an ML server on another PC)
  printf 'services:\n  immich-machine-learning:\n    profiles: ["ml"]\n' > docker-compose.override.yml
fi
# Publish Immich on loopback only; the tailnet reaches it through tailscale serve. The LAN cannot.
grep -qE "^ *- '?2283:2283'?" docker-compose.yml && sed -i -E "s/^( *- )'?2283:2283'?/\1'127.0.0.1:2283:2283'/" docker-compose.yml
grep -q "127.0.0.1:2283:2283" docker-compose.yml || { say "Could not restrict the Immich port. Stopping (fail closed)."; exit 1; }
for i in $(seq 6); do
  "${DC[@]}" pull && break
  [ "$i" = 6 ] && { say "Could not download the Immich images. Reboot to retry."; exit 1; }
  say "Image download failed (try $i/6), retrying in 15 s..."; sleep 15
done
"${DC[@]}" up -d
# Fail closed if the guard is not active (Docker < 28 would let LAN hosts reach the container).
systemctl is-active --quiet homebox-docker-guard.service || { say "Docker firewall guard not active. Stopping Immich."; "${DC[@]}" down; exit 1; }
tailscale serve --bg --tcp=2283 tcp://127.0.0.1:2283
say "Immich is reachable only over Tailscale. Create the admin account now: http://$(tailscale ip -4 | head -1):2283"

say "AdGuard Home (ad-blocking DNS)..."
/opt/homebox/adguard.sh

say "Files (web UI, SMB, USB drives)..."
/opt/homebox/files.sh

say "Control room and dashboard..."
/opt/homebox/control.sh

touch "$DONE"
systemctl disable homebox-firstboot.service
IP=$(tailscale ip -4 2>/dev/null | head -1)
say "Done. Immich: http://${IP:-<tailscale-ip>}:2283  (create the admin account there first)."
say "Approve the subnet route in the Tailscale admin console (Machines > ${HOSTNAME} > Edit route settings)."
say "The status dashboard starts in 60 seconds. Log in on tty2 (Ctrl+Alt+F2) or over SSH."
sleep 60
# --no-block: the dashboard is ordered after this unit, so waiting here would deadlock.
systemctl enable --now --no-block homebox-dashboard.service
