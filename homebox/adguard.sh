#!/bin/bash
# AdGuard Home: network-wide ad/tracker blocking DNS.
# - DNS on port 53 for the LAN and the tailnet (host networking, so the docker guard doesn't block it).
# - Admin UI on 127.0.0.1:3000 only, reached over the tailnet with `tailscale serve`.
# - The setup wizard never listens on the LAN: it is bound to loopback and completed by this script
#   with a random admin password (saved to /root/adguard-admin.txt).
# Idempotent: safe to re-run.
set -euo pipefail
. /opt/homebox/config.env
[ "${ENABLE_ADGUARD:-yes}" = yes ] || { echo "adguard: disabled in config.env"; exit 0; }
if docker compose version >/dev/null 2>&1; then DC=(docker compose); else DC=(docker-compose); fi
say() { printf '\n\033[1;36m[homebox]\033[0m %s\n' "$*"; }

mkdir -p /opt/adguard/work /opt/adguard/conf
cd /opt/adguard

if ss -Hlunp 'sport = :53' | grep -vq AdGuardHome; then
  say "Port 53 is already in use; not starting AdGuard Home:"; ss -Hlunp 'sport = :53'; exit 1
fi

cat > docker-compose.yml <<'EOF'
services:
  adguardhome:
    image: adguard/adguardhome:latest
    container_name: adguardhome
    network_mode: host
    restart: always
    volumes:
      - ./work:/opt/adguardhome/work
      - ./conf:/opt/adguardhome/conf
    command: ["--no-check-update", "-c", "/opt/adguardhome/conf/AdGuardHome.yaml",
              "-w", "/opt/adguardhome/work", "--web-addr", "127.0.0.1:3000"]
EOF

for i in $(seq 6); do
  "${DC[@]}" pull && break
  [ "$i" = 6 ] && { say "Could not download AdGuard Home."; exit 1; }
  sleep 15
done
"${DC[@]}" up -d

# First run: finish the setup wizard from here (it only listens on loopback).
if [ ! -s conf/AdGuardHome.yaml ]; then
  for _ in $(seq 30); do curl -fs -m 2 http://127.0.0.1:3000/control/install/get_addresses >/dev/null && break; sleep 2; done
  pass=$(openssl rand -base64 18 | tr -d '/+=' | cut -c1-20)
  curl -fsS -m 20 -X POST http://127.0.0.1:3000/control/install/configure \
    -H 'Content-Type: application/json' \
    -d "{\"web\":{\"ip\":\"127.0.0.1\",\"port\":3000},\"dns\":{\"ip\":\"0.0.0.0\",\"port\":53},\"username\":\"admin\",\"password\":\"${pass}\"}" >/dev/null
  umask 077
  printf 'AdGuard Home admin\nuser: admin\npassword: %s\n' "$pass" > /root/adguard-admin.txt
  say "AdGuard Home admin user: admin  (password in /root/adguard-admin.txt; change it in the UI)"
fi

tailscale serve --bg --tcp=3000 tcp://127.0.0.1:3000 >/dev/null
for _ in $(seq 15); do ss -Hlun 'sport = :53' | grep -q . && break; sleep 2; done
ss -Hltn 'sport = :3000' | grep -q '127.0.0.1:3000' || { say "WARNING: AdGuard UI is not bound to loopback only."; exit 1; }
say "AdGuard Home: DNS on port 53, UI at http://$(tailscale ip -4 | head -1):3000 (tailnet only)."
