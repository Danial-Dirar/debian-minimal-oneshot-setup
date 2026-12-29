#!/bin/bash
# Install the homebox daemon, the control room and the dashboard. Idempotent: safe to re-run.
set -euo pipefail
. /opt/homebox/config.env
say() { printf '\n\033[1;36m[homebox]\033[0m %s\n' "$*"; }
id homebox-ctl >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin homebox-ctl
chown root:homebox-dash /opt/homebox/config.env; chmod 640 /opt/homebox/config.env
install -m 644 -t /etc/systemd/system /opt/homebox/units/homeboxd.service /opt/homebox/units/homebox-control.service \
  /opt/homebox/units/homebox-dashboard.service /opt/homebox/units/homebox-usb@.service
home=/var/lib/homebox-dash
install -d -o homebox-dash -g homebox-dash "$home/.config" "$home/.config/btop"
install -m 644 -o homebox-dash -g homebox-dash /opt/homebox/btop.conf "$home/.config/btop/btop.conf"
install -m 644 -o homebox-dash -g homebox-dash /opt/homebox/dash.tmux.conf "$home/.tmux.conf"
systemctl daemon-reload
systemctl enable homeboxd.service homebox-control.service >/dev/null 2>&1
systemctl restart homeboxd.service homebox-control.service
for _ in $(seq 20); do [ -s /run/homebox/state.json ] && ss -Hltn 'sport = :9090' | grep -q . && break; sleep 1; done
[ -s /run/homebox/state.json ] || { say "homeboxd did not start. See: journalctl -u homeboxd"; exit 1; }
# HTTP mode (not a plain TCP forward), so Tailscale adds the visitor's login to each request.
tailscale serve --bg --http=80 http://127.0.0.1:9090 >/dev/null
say "Control room: http://$(hostname) (tailnet only)"
