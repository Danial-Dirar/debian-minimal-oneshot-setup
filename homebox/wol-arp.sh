#!/bin/bash
# Keeps a permanent ARP entry for the desktop so packets routed to it over the Tailscale
# subnet route (e.g. Moonlight's Wake-on-LAN magic packets) still reach its network card
# while it is powered off. Re-applied every 5 minutes in case the link went down.
. /opt/homebox/config.env
[ -n "${DESKTOP_IP:-}" ] && [ -n "${DESKTOP_MAC:-}" ] || { echo "wol-arp: no desktop configured, nothing to do"; exit 0; }
while true; do
  dev=$(ip -4 route get "$DESKTOP_IP" 2>/dev/null | awk '{for (i=1;i<NF;i++) if ($i=="dev") print $(i+1)}')
  if [ -n "$dev" ]; then
    ip neigh replace "$DESKTOP_IP" lladdr "$DESKTOP_MAC" dev "$dev" nud permanent
  fi
  sleep 300
done
